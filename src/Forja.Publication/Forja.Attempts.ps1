function Test-ForjaPublicationStore {
    param($Request, [string]$Directory)
    if (-not [System.IO.Path]::IsPathFullyQualified($Directory) -or -not (Test-Path -LiteralPath $Directory -PathType Container)) { return $false }
    try {
        $directoryPath = [System.IO.Path]::GetFullPath($Directory)
        $comparison = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
        $registrations = Get-ForjaWorktreeRegistrations -RepositoryPath $Request.RepositoryRoot
        if ($registrations.Outcome -cne 'SUCCEEDED_VERIFIED' -or $registrations.Repository.RepositoryRoot -cne $Request.RepositoryRoot -or
            $registrations.Repository.GitCommonDirectory -cne $Request.GitCommonDirectory) { return $false }
        $roots = @($Request.RepositoryRoot, $Request.GitCommonDirectory, $Request.WorktreePath)
        foreach ($record in $registrations.Records) {
            if ($record.Bare -or $record.Prunable -or $record.UnknownFields.Count -gt 0 -or -not [System.IO.Path]::IsPathFullyQualified($record.Path)) { return $false }
            $identity = Get-ForjaRepositoryIdentity -RepositoryPath $record.Path
            if ($identity.Outcome -ne 'SUCCEEDED_VERIFIED' -or $identity.GitCommonDirectory -cne $Request.GitCommonDirectory) { return $false }
            $roots += $record.Path
        }
        foreach ($root in $roots) {
            $resolvedRoot = [System.IO.Path]::GetFullPath($root).TrimEnd('\','/')
            if ($directoryPath.Equals($resolvedRoot, $comparison) -or $directoryPath.StartsWith($resolvedRoot + [System.IO.Path]::DirectorySeparatorChar, $comparison)) { return $false }
        }
        $cursor = [System.IO.DirectoryInfo]::new($directoryPath)
        while ($null -ne $cursor) {
            if (($cursor.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
            $cursor = $cursor.Parent
        }
        return $true
    }
    catch { return $false }
}

function Get-ForjaPublicationEventValue {
    param($Value, [string]$Name)
    if ($null -eq $Value) { return $null }
    if ($Value -is [System.Collections.IDictionary]) { if ($Value.Contains($Name)) { return $Value[$Name] }; return $null }
    if ($null -ne $Value.PSObject.Properties[$Name]) { return $Value.$Name }
    return $null
}

function Save-ForjaPublicationEvent {
    param($Context, [string]$Stage, [string]$Transmission, [string]$Outcome = '', $Result = $null, $Observation = $null)
    if ($null -eq $Context -or -not (Test-ForjaPublicationStore -Request $Context.Request -Directory $Context.Directory)) { return $false }
    $Context.Sequence++
    $event = [ordered]@{
        type = 'ForjaPublicationAttemptEvent/v1'; attemptId = $Context.AttemptId; sequence = $Context.Sequence
        authorizationId = $Context.AuthorizationId; planDigest = $Context.Plan.TargetDigest; requestDigest = $Context.RequestDigest
        subject = [ordered]@{
            repositoryRoot = $Context.Request.RepositoryRoot; providerId = $Context.Request.ProviderId
            providerNameWithOwner = $Context.Request.ProviderNameWithOwner; taskId = $Context.Request.TaskId
            scopeRevision = $Context.Request.ScopeRevision; branchRef = $Context.Request.BranchRef
            baseRef = $Context.Request.BaseRef; baseCommit = $Context.Request.BaseCommit
            candidateCommit = $Context.Request.CandidateCommit; candidateTree = $Context.Request.CandidateTree
        }
        mode = $Context.Plan.Mode; expectedPreviousCommit = $Context.Request.PreviousCommit
        candidateCommit = $Context.Request.CandidateCommit; intendedEffects = @($Context.Plan.Effects)
        stage = $Stage; transmission = $Transmission; outcome = $Outcome
        responseStatus = Get-ForjaPublicationEventValue $Result 'Status'
        pushStatus = Get-ForjaPublicationEventValue (Get-ForjaPublicationEventValue $Result 'Invocation') 'Status'
        cleanupStatus = Get-ForjaPublicationEventValue $Result 'CleanupStatus'
        residualContext = Get-ForjaPublicationEventValue $Result 'ResidualContext'
        cleanupDiagnostic = Get-ForjaPublicationEventValue (Get-ForjaPublicationEventValue $Result 'Invocation') 'CleanupDiagnostic'
        responseId = Get-ForjaPublicationEventValue $Result 'ResponseId'
        requestId = Get-ForjaPublicationEventValue $Result 'RequestId'
        actualBranchCommit = Get-ForjaPublicationEventValue $Observation 'BranchCommit'
        actualPrId = if ($null -eq $Observation -or $null -eq $Observation.PullRequests -or $Observation.PullRequests.Count -ne 1) { $null } else { Get-ForjaPublicationEventValue $Observation.PullRequests[0] 'Id' }
        actualPrHead = if ($null -eq $Observation -or $null -eq $Observation.PullRequests -or $Observation.PullRequests.Count -ne 1) { $null } else { Get-ForjaPublicationEventValue $Observation.PullRequests[0] 'HeadCommit' }
        observedAtUtc = [datetimeoffset]::UtcNow.ToString('o')
    }
    $name = $Context.AttemptId + '.' + $Context.Sequence.ToString('D4') + '.json'
    $path = Join-Path $Context.Directory $name
    try {
        $json = ConvertTo-Json -InputObject $event -Depth 12 -Compress
        $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($json)
        $stream = [System.IO.FileStream]::new($path, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        $read = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -ErrorAction Stop
        return ($read.type -ceq 'ForjaPublicationAttemptEvent/v1' -and $read.attemptId -ceq $Context.AttemptId -and $read.sequence -eq $Context.Sequence -and $read.planDigest -ceq $Context.Plan.TargetDigest)
    }
    catch { return $false }
}

function Get-ForjaPublicationStoredAttempts {
    param($Request, [string]$Directory)
    if (-not (Test-ForjaPublicationStore -Request $Request -Directory $Directory)) { throw 'AttemptStoreUnavailable' }
    $groups = @{}
    foreach ($file in @(Get-ChildItem -LiteralPath $Directory -Filter '*.json' -File -Force -ErrorAction Stop)) {
        if ($file.Name -cnotmatch '\A([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.([0-9]{4})\.json\z') { throw 'UnexpectedAttemptFile' }
        $id = $Matches[1]
        try { $event = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -ErrorAction Stop }
        catch { throw 'MalformedAttemptFile' }
        if ($event.type -cne 'ForjaPublicationAttemptEvent/v1' -or $event.attemptId -cne $id -or $event.sequence -ne [int]$Matches[2]) { throw 'MalformedAttemptFile' }
        if (-not $groups.ContainsKey($id)) { $groups[$id] = [System.Collections.Generic.List[object]]::new() }
        $groups[$id].Add($event)
    }
    foreach ($id in $groups.Keys) {
        $events = @($groups[$id] | Sort-Object sequence)
        for ($i = 0; $i -lt $events.Count; $i++) {
            if ($events[$i].sequence -ne ($i + 1) -or $events[$i].planDigest -cne $events[0].planDigest -or $events[$i].requestDigest -cne $events[0].requestDigest) { throw 'IncompleteAttemptHistory' }
        }
        [pscustomobject]@{ AttemptId = $id; Events = $events; Last = $events[-1] }
    }
}

function Enter-ForjaPublicationStore {
    param($Request, [string]$Directory)
    if (-not (Test-ForjaPublicationStore -Request $Request -Directory $Directory)) { return $null }
    try {
        $path = Join-Path $Directory '.forja-publication.lock'
        if (Test-Path -LiteralPath $path) {
            $item = Get-Item -LiteralPath $path -ErrorAction Stop
            if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $null }
        }
        return [System.IO.FileStream]::new($path, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    }
    catch { return $null }
}
