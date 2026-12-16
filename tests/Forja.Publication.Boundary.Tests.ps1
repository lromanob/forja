BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\Forja.Publication\Forja.Publication.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot '..\src\Forja.GitIdentity\Forja.GitIdentity.psm1') -Force
    function Get-DevelopmentPublicationMode {
        param($Request,$Observation)
        InModuleScope Forja.Publication -Parameters @{ request = $Request; observation = $Observation } {
            param($request,$observation)
            Get-ForjaPublicationModeCore -Request $request -Observation $observation
        }
    }
    function New-BoundaryRequest {
        @{
            RepositoryRoot = 'C:\fixture\repo'; GitCommonDirectory = 'C:\fixture\repo\.git'; WorktreePath = 'C:\fixture\task'; AttemptDirectory = 'C:\fixture\attempts'
            RemoteName = 'origin'; Owner = 'owner'; ProviderId = '123'; ProviderNameWithOwner = 'owner/repo'; ProviderIsFork = $false
            BranchRef = 'refs/heads/task'; BaseRef = 'refs/heads/main'; CandidateCommit = 'b' * 40
            CandidateTree = 'c' * 40; BaseCommit = 'a' * 40; PreviousCommit = $null
            TaskId = 'FORJA-006'; ScopeRevision = '1'; DisclosureScope = 'Public draft review'
            Title = 'Review task'; Body = 'Bounded description'; Draft = $true
        }
    }
    function New-BoundaryObservation { param($Request)
        @{
            Source = 'ProviderAuthoritative'; ObservedAtUtc = [datetimeoffset]::UtcNow.ToString('o')
            ProviderId = $Request.ProviderId; ProviderNameWithOwner = $Request.ProviderNameWithOwner; ProviderIsFork = $false
            BaseRef = $Request.BaseRef; BaseCommit = $Request.BaseCommit; BranchRef = $Request.BranchRef
            BranchCommit = $null; PrQueryComplete = $true; PendingRequestState = 'None'; PullRequests = @()
        }
    }
    function New-BoundaryPr { param($Request)
        @{
            Id = '42'; RepositoryId = $Request.ProviderId; HeadRepositoryId = $Request.ProviderId
            HeadRef = $Request.BranchRef; HeadCommit = $Request.CandidateCommit
            BaseRepositoryId = $Request.ProviderId; BaseRef = $Request.BaseRef; BaseCommit = $Request.BaseCommit
            State = 'OPEN'; Draft = $true; Title = $Request.Title; Body = $Request.Body
        }
    }
    function New-BoundaryGrant { param($Request,$Observation)
        $plan = (Get-DevelopmentPublicationMode -Request $Request -Observation $Observation).Plan
        @{
            Id = [guid]::NewGuid().ToString('D'); Authority = $Request.Owner; Verified = $true; Consumed = $false
            GrantedAtUtc = [datetimeoffset]::UtcNow.AddMinutes(-1).ToString('o')
            ExpiresAtUtc = [datetimeoffset]::UtcNow.AddMinutes(10).ToString('o')
            TargetDigest = $plan.TargetDigest; Mode = $plan.Mode; Effects = @($plan.Effects); Revoked = $false
        }
    }
    function New-BoundarySubject { param($Request)
        @{ candidate = @{ commit = $Request.CandidateCommit; tree = $Request.CandidateTree }
           repository = @{ repositoryRoot = $Request.RepositoryRoot }
           worktree = @{ path = $Request.WorktreePath; branchRef = $Request.BranchRef }
           task = @{ id = $Request.TaskId; scopeRevision = $Request.ScopeRevision } }
    }
    function Save-BoundaryAttempt { param($Request,$Store,$AuthorizationId,[string]$Outcome = '')
        $plan = (Get-DevelopmentPublicationMode -Request $Request -Observation (New-BoundaryObservation $Request)).Plan
        & (Get-Module Forja.Publication) {
            param($request,$directory,$id,$plan,$outcome)
            $context = [pscustomobject]@{
                Request = $request; Directory = $directory; AttemptId = [guid]::NewGuid().ToString('D')
                AuthorizationId = $id; Plan = $plan; RequestDigest = (Get-ForjaObjectIdentity -InputObject $request); Sequence = 0
            }
            if (-not (Save-ForjaPublicationEvent -Context $context -Stage 'Prepared' -Transmission 'NotStarted')) { throw 'Fixture attempt could not be saved' }
            if ($outcome -and -not (Save-ForjaPublicationEvent -Context $context -Stage 'Completed' -Transmission 'Finished' -Outcome $outcome)) { throw 'Fixture completion could not be saved' }
        } $Request $Store $AuthorizationId $plan $Outcome
    }
    function Invoke-RestartedBoundaryMutation { param($Request,$Store,$Grant,$TestRoot)
        $inputPath = Join-Path $TestRoot ([guid]::NewGuid().ToString('N') + '.json')
        $scriptPath = Join-Path $TestRoot ([guid]::NewGuid().ToString('N') + '.ps1')
        $markerPath = Join-Path $TestRoot ([guid]::NewGuid().ToString('N') + '.write')
        [System.IO.File]::WriteAllText($inputPath, (ConvertTo-Json -InputObject @{ Request = $Request; Grant = $Grant } -Depth 15))
        @'
param($ModulePath,$InputPath,$Store,$Marker)
Import-Module $ModulePath -Force
$payload = Get-Content -LiteralPath $InputPath -Raw | ConvertFrom-Json -AsHashtable -DateKind String
$request = $payload.Request
$global:writeMarker = $Marker
$global:restartObservation = @{
    Source = 'ProviderAuthoritative'; ObservedAtUtc = [datetimeoffset]::UtcNow.ToString('o')
    ProviderId = $request.ProviderId; ProviderNameWithOwner = $request.ProviderNameWithOwner; ProviderIsFork = $false
    BaseRef = $request.BaseRef; BaseCommit = $request.BaseCommit; BranchRef = $request.BranchRef
    BranchCommit = $null; PrQueryComplete = $true; PendingRequestState = 'None'; PullRequests = @()
}
& (Get-Module Forja.Publication) {
    Set-Item Function:\Test-ForjaPublicationStore -Value { $true }
    Set-Item Function:\Test-ForjaPublicationLocal -Value { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED' } }
    Set-Item Function:\Test-ForjaEvidenceApplicability -Value { [pscustomobject]@{ Applicable = $true } }
    Set-Item Function:\New-ForjaProductionPublicationAdapter -Value {
        @{
            Observe = { param($r) $global:restartObservation }
            CreateRef = { [System.IO.File]::WriteAllText($global:writeMarker,'CreateRef'); [pscustomobject]@{ Status = 'Succeeded' } }
            CreatePr = { [System.IO.File]::WriteAllText($global:writeMarker,'CreatePr'); [pscustomobject]@{ Status = 'Succeeded' } }
        }
    }
}
$subject = @{ candidate = @{ commit = $request.CandidateCommit; tree = $request.CandidateTree }; repository = @{ repositoryRoot = $request.RepositoryRoot }; worktree = @{ path = $request.WorktreePath; branchRef = $request.BranchRef }; task = @{ id = $request.TaskId; scopeRevision = $request.ScopeRevision } }
$evidence = @{ aggregate = @{ verification = 'PASS'; operationOutcome = 'SUCCEEDED_VERIFIED' } }
$result = Forja.Publication\Invoke-ForjaPublication -Request $request -Evidence $evidence -CurrentValidationSubject $subject -CurrentEnvironment @{} -Authorization $payload.Grant -AttemptDirectory $Store
@{ Outcome = $result.Outcome; Reason = $result.Reason } | ConvertTo-Json -Compress
'@ | Set-Content -LiteralPath $scriptPath
        $pwsh = @(Get-Command pwsh -CommandType Application -All | Where-Object { $_.Source -notlike '*WindowsApps\pwsh.exe' })[0].Source
        $modulePath = Join-Path $PSScriptRoot '..\src\Forja.Publication\Forja.Publication.psm1'
        $output = & $pwsh -NoLogo -NoProfile -File $scriptPath $modulePath $inputPath $Store $markerPath
        $LASTEXITCODE | Should -Be 0
        [pscustomobject]@{ Result = ($output | Select-Object -Last 1 | ConvertFrom-Json); WriteCount = [int](Test-Path -LiteralPath $markerPath) }
    }
}

Describe 'FORJA-006 public mutation and persistent attempt boundary' {
    BeforeEach {
        $script:request = New-BoundaryRequest
        $script:store = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:store | Out-Null
        $script:request.AttemptDirectory = [System.IO.Path]::GetFullPath($script:store)
        $script:state = New-BoundaryObservation $script:request
        $script:grant = New-BoundaryGrant $script:request $script:state
        $script:subject = New-BoundarySubject $script:request
        $script:evidence = @{ aggregate = @{ verification = 'PASS'; operationOutcome = 'SUCCEEDED_VERIFIED' } }
        $script:writes = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName Forja.Publication Test-ForjaPublicationStore { $true }
        Mock -ModuleName Forja.Publication Test-ForjaPublicationLocal { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED' } }
        Mock -ModuleName Forja.Publication Test-ForjaEvidenceApplicability { [pscustomobject]@{ Applicable = $true } }
    }
    It 'does not expose a caller controlled adapter on the public mutation command' {
        $adapter = @{ Observe = { $script:state }; CreateRef = { $script:writes.Add('CreateRef') } }
        { Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $script:store -Adapter $adapter } | Should -Throw
        $script:writes.Count | Should -Be 0
    }
    It 'does not accept fabricated authoritative observations on the public mode command' {
        { Forja.Publication\Get-ForjaPublicationMode -Request $script:request -AttemptDirectory $script:store -Observation $script:state } | Should -Throw
        $script:writes.Count | Should -Be 0
    }
    It 'blocks a concurrent process holding the attempt store lock before provider access' {
        $lockPath = Join-Path $script:store '.forja-publication.lock'
        $lock = [System.IO.FileStream]::new($lockPath,[System.IO.FileMode]::OpenOrCreate,[System.IO.FileAccess]::ReadWrite,[System.IO.FileShare]::None)
        try {
            $result = Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $script:store
            $result.Reason | Should -Be 'AttemptStoreBusyOrUnsafe'
            $script:writes.Count | Should -Be 0
        }
        finally { $lock.Dispose() }
    }
    It 'refuses a different store directory before provider access' {
        $other = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $other | Out-Null
        $result = Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $other
        $result.Reason | Should -Be 'AttemptStoreSubjectMismatch'
        $script:writes.Count | Should -Be 0
    }
    It 'records intent before effects and consumes one grant for one verified attempt' {
        Mock -ModuleName Forja.Publication New-ForjaProductionPublicationAdapter {
            @{
                Observe = { param($r) $script:state }
                CreateRef = { param($r,$p) $script:writes.Add('CreateRef'); $script:state.BranchCommit = $r.CandidateCommit; [pscustomobject]@{ Status = 'Succeeded' } }
                CreatePr = { param($r,$p) $script:writes.Add('CreatePr'); $script:state.PullRequests = @(New-BoundaryPr $r); [pscustomobject]@{ Status = 'Succeeded'; ResponseId = '42'; RequestId = 'test-request' } }
            }
        }
        $result = Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $script:store
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $script:writes.ToArray() | Should -Be @('CreateRef','CreatePr')
        $events = @(Get-ChildItem -LiteralPath $script:store -Filter '*.json' | Sort-Object Name | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json })
        $events.stage | Should -Be @('Prepared','BeforeCreateRef','AfterCreateRef','BeforeCreatePr','AfterCreatePr','Completed')
        $events[1].transmission | Should -Be 'MayTransmit'
        $events[4].requestId | Should -Be 'test-request'
        $events[-1].actualPrHead | Should -Be $script:request.CandidateCommit
        (Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $script:store).Reason | Should -Be 'AuthorizationAlreadyUsed'
        $script:writes.Count | Should -Be 2
    }
    It 'records failed temporary cleanup after a successful ref push without creating a PR' {
        $script:residual = Join-Path $TestDrive 'sensitive-residual-context'
        Mock -ModuleName Forja.Publication New-ForjaProductionPublicationAdapter {
            @{
                Observe = { param($r) $script:state }
                CreateRef = { param($r,$p) $script:writes.Add('CreateRef'); $script:state.BranchCommit = $r.CandidateCommit; [pscustomobject]@{
                    Status = 'Succeeded'; Outcome = 'PARTIAL'; CleanupStatus = 'Failed'; ResidualContext = $script:residual
                    Invocation = [pscustomobject]@{ Status = 'Succeeded'; CleanupDiagnostic = 'injected deletion failure' }
                } }
                CreatePr = { $script:writes.Add('CreatePr') }
            }
        }
        $result = Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $script:store
        $result.Outcome | Should -Be 'PARTIAL'
        $script:state.BranchCommit | Should -Be $script:request.CandidateCommit
        $script:writes.ToArray() | Should -Be @('CreateRef')
        $events = @(Get-ChildItem -LiteralPath $script:store -Filter '*.json' | Sort-Object Name | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json })
        $events.stage | Should -Be @('Prepared','BeforeCreateRef','AfterCreateRef','Completed')
        $events[2].pushStatus | Should -Be 'Succeeded'
        $events[2].cleanupStatus | Should -Be 'Failed'
        $events[2].residualContext | Should -Be $script:residual
        $events[-1].outcome | Should -Be 'PARTIAL'
    }
    It 'blocks a hidden unresolved attempt after process restart' -Skip:(-not $IsWindows) {
        Save-BoundaryAttempt -Request $script:request -Store $script:store -AuthorizationId ([guid]::NewGuid().ToString('D'))
        Get-ChildItem -LiteralPath $script:store -Filter '*.json' -File | ForEach-Object { $_.Attributes = $_.Attributes -bor [System.IO.FileAttributes]::Hidden }
        $restarted = Invoke-RestartedBoundaryMutation -Request $script:request -Store $script:store -Grant $script:grant -TestRoot $TestDrive
        $restarted.Result.Reason | Should -Be 'PriorPublicationAttemptUnresolved'
        $restarted.WriteCount | Should -Be 0
    }
    It 'blocks reuse of a consumed grant hidden after process restart' -Skip:(-not $IsWindows) {
        Save-BoundaryAttempt -Request $script:request -Store $script:store -AuthorizationId $script:grant.Id -Outcome 'SUCCEEDED_VERIFIED'
        Get-ChildItem -LiteralPath $script:store -Filter '*.json' -File | ForEach-Object { $_.Attributes = $_.Attributes -bor [System.IO.FileAttributes]::Hidden }
        $restarted = Invoke-RestartedBoundaryMutation -Request $script:request -Store $script:store -Grant $script:grant -TestRoot $TestDrive
        $restarted.Result.Reason | Should -Be 'AuthorizationAlreadyUsed'
        $restarted.WriteCount | Should -Be 0
    }
    It 'fails before transmitting when the pre-effect record cannot be saved' {
        $script:saves = 0
        Mock -ModuleName Forja.Publication Save-ForjaPublicationEvent { $script:saves++; $script:saves -ne 2 }
        Mock -ModuleName Forja.Publication New-ForjaProductionPublicationAdapter {
            @{ Observe = { param($r) $script:state }; CreateRef = { $script:writes.Add('CreateRef') }; CreatePr = { $script:writes.Add('CreatePr') } }
        }
        $result = Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $script:store
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'PreEffectPersistenceFailed'
        $script:writes.Count | Should -Be 0
    }
    It 'preserves uncertainty if interrupted after intent but before ref transmission' {
        Mock -ModuleName Forja.Publication New-ForjaProductionPublicationAdapter {
            @{ Observe = { param($r) $script:state }; CreateRef = { throw 'interrupted before native start' }; CreatePr = { $script:writes.Add('CreatePr') } }
        }
        $result = Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $script:store
        $result.Outcome | Should -Be 'UNKNOWN'
        $script:writes.Count | Should -Be 0
        $events = @(Get-ChildItem -LiteralPath $script:store -Filter '*.json' | Sort-Object Name | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json })
        $events.stage | Should -Be @('Prepared','BeforeCreateRef','AfterCreateRef','Completed')
        $events[1].transmission | Should -Be 'MayTransmit'
        (Forja.Publication\Get-ForjaPublicationMode -Request $script:request -AttemptDirectory $script:store).Reason | Should -Be 'PriorPublicationAttemptUnresolved'
    }
    It 'keeps an uncertain PR request blocked after an empty read and a new call' {
        Mock -ModuleName Forja.Publication New-ForjaProductionPublicationAdapter {
            @{
                Observe = { param($r) $script:state }
                CreateRef = { param($r,$p) $script:writes.Add('CreateRef'); $script:state.BranchCommit = $r.CandidateCommit; [pscustomobject]@{ Status = 'Succeeded' } }
                CreatePr = { param($r,$p) $script:writes.Add('CreatePr'); throw 'lost response' }
            }
        }
        $first = Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $script:grant -AttemptDirectory $script:store
        $first.Outcome | Should -Be 'UNKNOWN'
        (Forja.Publication\Get-ForjaPublicationMode -Request $script:request -AttemptDirectory $script:store).Reason | Should -Be 'PriorPublicationAttemptUnresolved'
        $requestPath = Join-Path $TestDrive 'restart-request.json'
        $readerPath = Join-Path $TestDrive 'restart-reader.ps1'
        [System.IO.File]::WriteAllText($requestPath, (ConvertTo-Json -InputObject $script:request -Depth 8))
        @'
param($ModulePath,$RequestPath,$Directory)
Import-Module $ModulePath -Force
$request = Get-Content -LiteralPath $RequestPath -Raw | ConvertFrom-Json -AsHashtable
& (Get-Module Forja.Publication) {
    param($request,$directory)
    Set-Item -Path Function:\Test-ForjaPublicationStore -Value { $true }
    $attempts = @(Get-ForjaPublicationStoredAttempts -Request $request -Directory $directory)
    $attempts[0].Last.outcome
} $request $Directory
'@ | Set-Content -LiteralPath $readerPath
        $pwsh = @(Get-Command pwsh -CommandType Application -All | Where-Object { $_.Source -notlike '*WindowsApps\pwsh.exe' })[0].Source
        $modulePath = Join-Path $PSScriptRoot '..\src\Forja.Publication\Forja.Publication.psm1'
        (& $pwsh -NoLogo -NoProfile -File $readerPath $modulePath $requestPath $script:store).Trim() | Should -Be 'UNKNOWN'
        $LASTEXITCODE | Should -Be 0
        $attemptId = (Get-ChildItem -LiteralPath $script:store -Filter '*.json' | Select-Object -First 1).Name.Split('.')[0]
        $reconciled = Forja.Publication\Resolve-ForjaPublicationAttempt -Request $script:request -AttemptDirectory $script:store -AttemptId $attemptId
        $reconciled.Outcome | Should -Be 'UNKNOWN'
        $newGrant = New-BoundaryGrant $script:request (New-BoundaryObservation $script:request)
        (Forja.Publication\Invoke-ForjaPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment @{} -Authorization $newGrant -AttemptDirectory $script:store).Reason | Should -Be 'PriorPublicationAttemptUnresolved'
        $script:writes.Count | Should -Be 2
    }
}

Describe 'FORJA-006 GitHub observer with mocked transport' {
    BeforeEach {
        $script:request = New-BoundaryRequest
        $script:store = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:store | Out-Null
        $script:request.AttemptDirectory = [System.IO.Path]::GetFullPath($script:store)
        Mock -ModuleName Forja.Publication Test-ForjaPublicationStore { $true }
        Mock -ModuleName Forja.Publication Get-ForjaGitRemoteIdentity { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; NameWithOwner = 'owner/repo'; Host = 'github.com' } }
        Mock -ModuleName Forja.Publication Get-ForjaGitHubProviderIdentity { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; ProviderId = '123'; ProviderNameWithOwner = 'owner/repo'; IsFork = $false } }
        Mock -ModuleName Forja.Publication Get-ForjaRemoteBaseObservation { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Commit = 'a' * 40 } }
        Mock -ModuleName Forja.Publication Invoke-ForjaPublicationGitHubApi {
            param($WorkingDirectory,$Method,$Endpoint)
            if ($Endpoint -like '*/git/ref/*') { return @{ Complete = $true; StatusCode = 404; Body = $null } }
            return @{ Complete = $true; StatusCode = 200; Body = @() }
        }
    }
    It 'establishes authoritative absence only from complete ref and PR reads' {
        $observation = InModuleScope Forja.Publication -Parameters @{ request = $script:request } { param($request) Get-ForjaGitHubPublicationObservation -Request $request }
        $observation.BranchCommit | Should -BeNullOrEmpty
        $observation.PrQueryComplete | Should -BeTrue
        $observation.PullRequests.Count | Should -Be 0
    }
    It 'rejects a wrong repository and fork before reading PR pages' {
        Mock -ModuleName Forja.Publication Get-ForjaGitHubProviderIdentity { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; ProviderId = '999'; ProviderNameWithOwner = 'other/repo'; IsFork = $true } }
        { InModuleScope Forja.Publication -Parameters @{ request = $script:request } { param($request) Get-ForjaGitHubPublicationObservation -Request $request } } | Should -Throw
        (Forja.Publication\Get-ForjaPublicationMode -Request $script:request -AttemptDirectory $script:store).Outcome | Should -Be 'REFUSED'
        Should -Invoke -ModuleName Forja.Publication Invoke-ForjaPublicationGitHubApi -Exactly 0
    }
    It 'refuses an unavailable later page instead of treating the lookup as complete' {
        $script:pages = 0
        Mock -ModuleName Forja.Publication Invoke-ForjaPublicationGitHubApi {
            param($WorkingDirectory,$Method,$Endpoint)
            if ($Endpoint -like '*/git/ref/*') { return @{ Complete = $true; StatusCode = 404; Body = $null } }
            $script:pages++
            if ($script:pages -eq 1) { return @{ Complete = $true; StatusCode = 200; Body = @((1..100 | ForEach-Object { [pscustomobject]@{ head = [pscustomobject]@{ ref = 'other' } } })) } }
            return @{ Complete = $false }
        }
        { InModuleScope Forja.Publication -Parameters @{ request = $script:request } { param($request) Get-ForjaGitHubPublicationObservation -Request $request } } | Should -Throw
        $script:pages | Should -Be 2
        (Forja.Publication\Get-ForjaPublicationMode -Request $script:request -AttemptDirectory $script:store).Outcome | Should -Be 'BLOCKED'
    }
    It 'reads every page before accepting one exact pull request' {
        $script:pages = 0
        $script:pr = [pscustomobject]@{
            id = [long]42; head = [pscustomobject]@{ ref = 'task'; sha = $script:request.CandidateCommit; repo = [pscustomobject]@{ id = [long]123 } }
            base = [pscustomobject]@{ ref = 'main'; sha = $script:request.BaseCommit; repo = [pscustomobject]@{ id = [long]123 } }
            state = 'open'; draft = $true; title = $script:request.Title; body = $script:request.Body
        }
        Mock -ModuleName Forja.Publication Invoke-ForjaPublicationGitHubApi {
            param($WorkingDirectory,$Method,$Endpoint)
            if ($Endpoint -like '*/git/ref/*') { return @{ Complete = $true; StatusCode = 200; Body = [pscustomobject]@{ ref = $script:request.BranchRef; object = [pscustomobject]@{ type = 'commit'; sha = $script:request.CandidateCommit } } } }
            $script:pages++
            if ($script:pages -eq 1) { return @{ Complete = $true; StatusCode = 200; Body = @((1..100 | ForEach-Object { [pscustomobject]@{ head = [pscustomobject]@{ ref = 'other' } } })) } }
            return @{ Complete = $true; StatusCode = 200; Body = @($script:pr) }
        }
        $result = Forja.Publication\Get-ForjaPublicationMode -Request $script:request -AttemptDirectory $script:store
        $result.Mode | Should -Be 'AlreadyPublished'
        $script:pages | Should -Be 2
    }
    It 'rejects two matching PRs as ambiguous after a complete lookup' {
        $script:pr = [pscustomobject]@{
            id = [long]42; head = [pscustomobject]@{ ref = 'task'; sha = $script:request.CandidateCommit; repo = [pscustomobject]@{ id = [long]123 } }
            base = [pscustomobject]@{ ref = 'main'; sha = $script:request.BaseCommit; repo = [pscustomobject]@{ id = [long]123 } }
            state = 'open'; draft = $true; title = $script:request.Title; body = $script:request.Body
        }
        Mock -ModuleName Forja.Publication Invoke-ForjaPublicationGitHubApi {
            param($WorkingDirectory,$Method,$Endpoint)
            if ($Endpoint -like '*/git/ref/*') { return @{ Complete = $true; StatusCode = 200; Body = [pscustomobject]@{ ref = $script:request.BranchRef; object = [pscustomobject]@{ type = 'commit'; sha = $script:request.CandidateCommit } } } }
            return @{ Complete = $true; StatusCode = 200; Body = @($script:pr,$script:pr) }
        }
        (Forja.Publication\Get-ForjaPublicationMode -Request $script:request -AttemptDirectory $script:store).Reason | Should -Be 'AmbiguousPullRequests'
    }
}
