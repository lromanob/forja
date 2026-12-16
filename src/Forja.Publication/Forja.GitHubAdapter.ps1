function Invoke-ForjaPublicationGitHubApi {
    param([string]$WorkingDirectory, [string]$Method, [string]$Endpoint, $BodyObject = $null)
    # Endpoints and fields are assembled only by the bounded calls below.
    $gh = @(Get-Command gh -CommandType Application -All -ErrorAction SilentlyContinue)
    if ($gh.Count -eq 0) { return @{ Complete = $false; Reason = 'GhUnavailable' } }
    $args = @('api', '--include', '--hostname', 'github.com', '--method', $Method, $Endpoint)
    if ($null -ne $BodyObject) { $args += @('--input', '-') }
    try {
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $gh[0].Source
        $start.WorkingDirectory = $WorkingDirectory
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.RedirectStandardInput = $null -ne $BodyObject
        $start.CreateNoWindow = $true
        foreach ($arg in $args) { [void]$start.ArgumentList.Add($arg) }
        foreach ($key in @('GH_REPO','GH_HOST','GIT_DIR','GIT_WORK_TREE','GIT_COMMON_DIR','GIT_NAMESPACE','GIT_CONFIG_COUNT','GIT_CONFIG_PARAMETERS')) {
            [void]$start.Environment.Remove($key)
        }
        $process = [System.Diagnostics.Process]::new()
        try {
            $process.StartInfo = $start
            if (-not $process.Start()) { return @{ Complete = $false; Reason = 'GhStartFailed' } }
            if ($null -ne $BodyObject) {
                $process.StandardInput.Write((ConvertTo-Json -InputObject $BodyObject -Depth 4 -Compress))
                $process.StandardInput.Close()
            }
            $stdoutTask = $process.StandardOutput.ReadToEndAsync()
            $stderrTask = $process.StandardError.ReadToEndAsync()
            $process.WaitForExit()
            $output = $stdoutTask.GetAwaiter().GetResult()
            [void]$stderrTask.GetAwaiter().GetResult()
            $match = [regex]::Match($output, '\AHTTP/[^\r\n]+?\s(?<status>[0-9]{3})[^\r\n]*\r?\n(?<headers>.*?)\r?\n\r?\n(?<body>.*)\z', 'Singleline')
            if (-not $match.Success) { return @{ Complete = $false; Reason = 'GhResponseFramingUnavailable' } }
            $status = [int]$match.Groups['status'].Value
            if (($status -ge 200 -and $status -lt 300) -ne ($process.ExitCode -eq 0)) { return @{ Complete = $false; Reason = 'GhStatusDisagreesWithExit' } }
            $requestId = $null
            $idMatch = [regex]::Match($match.Groups['headers'].Value, '(?im)^x-github-request-id:\s*([^\r\n]+)')
            if ($idMatch.Success) { $requestId = $idMatch.Groups[1].Value.Trim() }
            $body = $null
            if (-not [string]::IsNullOrWhiteSpace($match.Groups['body'].Value)) {
                try { $body = ConvertFrom-Json -InputObject $match.Groups['body'].Value -NoEnumerate -ErrorAction Stop }
                catch { return @{ Complete = $false; Reason = 'GhJsonUnavailable'; RequestId = $requestId } }
            }
            return @{ Complete = $true; StatusCode = $status; Body = $body; RequestId = $requestId }
        }
        finally { $process.Dispose() }
    }
    catch { return @{ Complete = $false; Reason = 'GhTransportUnavailable' } }
}

function Get-ForjaGitHubPublicationObservation {
    param($Request)
    $remote = Get-ForjaGitRemoteIdentity -RepositoryPath $Request.RepositoryRoot -RemoteName $Request.RemoteName
    if ($remote.Outcome -ne 'SUCCEEDED_VERIFIED') { throw 'BLOCKED:EffectiveRemoteIdentityUnavailable' }
    if ($remote.NameWithOwner -cne $Request.ProviderNameWithOwner) { throw 'REFUSED:EffectiveRemoteIdentityMismatch' }
    $provider = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -ExpectedProviderId $Request.ProviderId -WorkingDirectory $Request.RepositoryRoot
    if ($provider.Outcome -ne 'SUCCEEDED_VERIFIED') { throw $(if ($provider.Outcome -eq 'REFUSED') { 'REFUSED:ProviderIdentityMismatch' } else { 'BLOCKED:ProviderIdentityUnavailable' }) }
    if ($provider.IsFork -or $provider.ProviderNameWithOwner -cne $Request.ProviderNameWithOwner -or $provider.ProviderId -cne $Request.ProviderId) { throw 'REFUSED:ProviderIdentityMismatchOrFork' }
    $base = Get-ForjaRemoteBaseObservation -RepositoryPath $Request.RepositoryRoot -RemoteName $Request.RemoteName -ExpectedProviderId $Request.ProviderId -FullReference $Request.BaseRef
    if ($base.Outcome -ne 'SUCCEEDED_VERIFIED') { throw $(if ($base.Outcome -eq 'REFUSED') { 'REFUSED:RemoteBaseIdentityMismatch' } else { 'BLOCKED:RemoteBaseUnavailable' }) }
    if ($base.Commit -cne $Request.BaseCommit) { throw 'REFUSED:RemoteBaseChanged' }
    $branchName = $Request.BranchRef.Substring('refs/heads/'.Length)
    $refEndpoint = 'repos/' + $Request.ProviderNameWithOwner + '/git/ref/heads/' + $branchName
    $branch = Invoke-ForjaPublicationGitHubApi -WorkingDirectory $Request.RepositoryRoot -Method GET -Endpoint $refEndpoint
    if (-not $branch.Complete) { throw 'BLOCKED:RemoteTaskReferenceUnavailable' }
    $branchCommit = $null
    if ($branch.StatusCode -eq 200) {
        if ($branch.Body -isnot [pscustomobject] -or $branch.Body.ref -cne $Request.BranchRef -or
            $branch.Body.object.type -cne 'commit' -or $branch.Body.object.sha -cnotmatch '\A[0-9a-fA-F]{40}\z') { throw 'BLOCKED:MalformedRemoteTaskReference' }
        $branchCommit = $branch.Body.object.sha.ToLowerInvariant()
    }
    elseif ($branch.StatusCode -ne 404) { throw 'BLOCKED:RemoteTaskReferenceUnavailable' }
    $pulls = [System.Collections.Generic.List[object]]::new()
    $complete = $false
    for ($page = 1; $page -le 100; $page++) {
        $endpoint = 'repos/' + $Request.ProviderNameWithOwner + '/pulls?state=all&per_page=100&page=' + $page
        $response = Invoke-ForjaPublicationGitHubApi -WorkingDirectory $Request.RepositoryRoot -Method GET -Endpoint $endpoint
        if (-not $response.Complete -or $response.StatusCode -ne 200 -or $response.Body -isnot [array]) { throw 'BLOCKED:PullRequestPageUnavailable' }
        foreach ($item in $response.Body) {
            if ($item -isnot [pscustomobject] -or $item.head -isnot [pscustomobject] -or $item.head.ref -isnot [string]) { throw 'BLOCKED:MalformedPullRequestPage' }
            if ($item.head.ref -cne $branchName) { continue }
            if ($item.id -isnot [long] -and $item.id -isnot [int]) { throw 'BLOCKED:MalformedPullRequestId' }
            if ($item.head.repo -isnot [pscustomobject] -or $item.base -isnot [pscustomobject] -or $item.base.repo -isnot [pscustomobject] -or
                ($item.head.repo.id -isnot [long] -and $item.head.repo.id -isnot [int]) -or
                ($item.base.repo.id -isnot [long] -and $item.base.repo.id -isnot [int]) -or $item.base.ref -isnot [string] -or
                $item.head.sha -cnotmatch '\A[0-9a-fA-F]{40}\z' -or $item.base.sha -cnotmatch '\A[0-9a-fA-F]{40}\z' -or
                $item.draft -isnot [bool] -or $item.title -isnot [string] -or $item.state -isnot [string] -or
                ($null -ne $item.body -and $item.body -isnot [string])) { throw 'BLOCKED:MalformedPullRequestIdentity' }
            $pulls.Add(@{
                Id = [string]$item.id; RepositoryId = $Request.ProviderId
                HeadRepositoryId = [string]$item.head.repo.id; HeadRef = 'refs/heads/' + $item.head.ref
                HeadCommit = $item.head.sha.ToLowerInvariant(); BaseRepositoryId = [string]$item.base.repo.id
                BaseRef = 'refs/heads/' + $item.base.ref; BaseCommit = $item.base.sha.ToLowerInvariant()
                State = $item.state.ToUpperInvariant(); Draft = $item.draft; Title = $item.title
                Body = if ($null -eq $item.body) { '' } else { [string]$item.body }
            })
        }
        if ($response.Body.Count -lt 100) { $complete = $true; break }
    }
    if (-not $complete) { throw 'BLOCKED:PullRequestPaginationIncomplete' }
    @{
        Source = 'ProviderAuthoritative'; ObservedAtUtc = [datetimeoffset]::UtcNow.ToString('o')
        ProviderId = $provider.ProviderId; ProviderNameWithOwner = $provider.ProviderNameWithOwner; ProviderIsFork = $provider.IsFork
        BaseRef = $Request.BaseRef; BaseCommit = $base.Commit; BranchRef = $Request.BranchRef; BranchCommit = $branchCommit
        PrQueryComplete = $true; PendingRequestState = 'None'; PullRequests = $pulls.ToArray()
    }
}

function New-ForjaProductionPublicationAdapter {
    @{
        Observe = { param($request) Get-ForjaGitHubPublicationObservation -Request $request }
        CreateRef = { param($request, $plan)
            & (Get-Module Forja.GitIdentity) {
                param($r) Invoke-ForjaConditionalPublicationRef -RepositoryPath $r.RepositoryRoot -RemoteName $r.RemoteName -ProviderNameWithOwner $r.ProviderNameWithOwner -FullReference $r.BranchRef -CandidateCommit $r.CandidateCommit -ExpectedPreviousCommit ''
            } $request
        }
        UpdateRef = { param($request, $plan)
            & (Get-Module Forja.GitIdentity) {
                param($r) Invoke-ForjaConditionalPublicationRef -RepositoryPath $r.RepositoryRoot -RemoteName $r.RemoteName -ProviderNameWithOwner $r.ProviderNameWithOwner -FullReference $r.BranchRef -CandidateCommit $r.CandidateCommit -ExpectedPreviousCommit $r.PreviousCommit
            } $request
        }
        CreatePr = { param($request, $plan)
            $head = $request.BranchRef.Substring('refs/heads/'.Length)
            $base = $request.BaseRef.Substring('refs/heads/'.Length)
            $endpoint = 'repos/' + $request.ProviderNameWithOwner + '/pulls'
            $response = Invoke-ForjaPublicationGitHubApi -WorkingDirectory $request.RepositoryRoot -Method POST -Endpoint $endpoint -BodyObject @{
                title = $request.Title; body = $request.Body; head = $head; base = $base; draft = $true
            }
            if ($response.Complete -and $response.StatusCode -eq 201 -and $response.Body.id) { return [pscustomobject]@{ Status = 'Succeeded'; RequestId = $response.RequestId; ResponseId = [string]$response.Body.id } }
            [pscustomobject]@{ Status = 'Unknown'; RequestId = $response.RequestId }
        }
    }
}
