Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\Forja.GitIdentity\Forja.GitIdentity.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.Validation\Forja.Evidence.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.Configuration\Forja.Identity.psm1')
. (Join-Path $PSScriptRoot 'Forja.GitHubAdapter.ps1')
. (Join-Path $PSScriptRoot 'Forja.Attempts.ps1')

function New-ForjaPublicationResult {
    param([string]$Outcome, [string]$Reason, [string]$Mode = '', $Plan = $null, [object[]]$History = @(), [string]$AttemptId = '')
    [pscustomobject]@{ Outcome = $Outcome; Reason = $Reason; Mode = $Mode; Plan = $Plan; History = @($History); AttemptId = $AttemptId; ObservedAtUtc = [datetimeoffset]::UtcNow }
}

function New-ForjaProviderObservationFailure {
    param($ErrorRecord, [string]$Mode = '', $Plan = $null, [object[]]$History = @())
    $message = $ErrorRecord.Exception.Message
    if ($message -cmatch '\A(REFUSED|BLOCKED):([A-Za-z]+)\z') {
        return New-ForjaPublicationResult $Matches[1] $Matches[2] $Mode $Plan $History
    }
    New-ForjaPublicationResult 'BLOCKED' 'ProviderObservationFailed' $Mode $Plan $History
}

function Test-ForjaPublicationShape {
    param($Request)
    if ($Request -isnot [System.Collections.IDictionary]) { return $false }
    $strings = @('RepositoryRoot','GitCommonDirectory','WorktreePath','AttemptDirectory','RemoteName','ProviderNameWithOwner','BranchRef','BaseRef','CandidateCommit','CandidateTree','BaseCommit','TaskId','ScopeRevision','Owner','DisclosureScope','Title','Body')
    foreach ($key in $strings) {
        if (-not $Request.Contains($key) -or $Request[$key] -isnot [string] -or [string]::IsNullOrWhiteSpace($Request[$key]) -or $Request[$key].Contains([char]0)) { return $false }
    }
    if ($Request.ProviderId -isnot [string] -or $Request.ProviderId -cnotmatch '\A[1-9][0-9]*\z') { return $false }
    if (-not [System.IO.Path]::IsPathFullyQualified($Request.AttemptDirectory)) { return $false }
    if ($Request.RemoteName -cnotmatch '\A[A-Za-z0-9._-]+\z' -or $Request.RemoteName.StartsWith('-')) { return $false }
    if ($Request.ProviderIsFork -isnot [bool] -or $Request.ProviderIsFork) { return $false }
    if ($Request.ProviderNameWithOwner -cnotmatch '\A[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z') { return $false }
    if ($Request.BranchRef -cnotmatch '\Arefs/heads/[A-Za-z0-9._/-]+\z' -or $Request.BaseRef -cnotmatch '\Arefs/heads/[A-Za-z0-9._/-]+\z' -or $Request.BranchRef -ceq $Request.BaseRef) { return $false }
    foreach ($key in @('CandidateCommit','CandidateTree','BaseCommit')) { if ($Request[$key] -cnotmatch '\A[0-9a-f]{40}\z') { return $false } }
    if ($Request.Title.Length -gt 256 -or $Request.Body.Length -gt 65536 -or $Request.Draft -isnot [bool] -or -not $Request.Draft) { return $false }
    if (-not $Request.Contains('PreviousCommit') -or ($null -ne $Request.PreviousCommit -and ($Request.PreviousCommit -isnot [string] -or $Request.PreviousCommit -cnotmatch '\A[0-9a-f]{40}\z'))) { return $false }
    return $true
}

function Test-ForjaPublicationStoreSubject {
    param($Request, [string]$Directory)
    try {
        if (-not [System.IO.Path]::IsPathFullyQualified($Directory)) { return $false }
        $comparison = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
        return [string]::Equals([System.IO.Path]::GetFullPath($Directory), [System.IO.Path]::GetFullPath($Request.AttemptDirectory), $comparison)
    }
    catch { return $false }
}

function Test-ForjaPublicationLocal {
    param($Request)
    $repo = Get-ForjaRepositoryIdentity -RepositoryPath $Request.RepositoryRoot
    if ($repo.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult 'BLOCKED' 'RepositoryUnavailable' }
    if ($repo.RepositoryRoot -cne $Request.RepositoryRoot -or $repo.GitCommonDirectory -cne $Request.GitCommonDirectory) { return New-ForjaPublicationResult 'REFUSED' 'RepositoryMismatch' }
    $baseRef = Test-ForjaGitReferenceName -RepositoryPath $Request.RepositoryRoot -Name $Request.BaseRef -Kind FullRef -Namespace Heads
    if (-not $baseRef.IsValid) { return New-ForjaPublicationResult $baseRef.Outcome 'BaseRefInvalid' }
    $worktree = Get-ForjaWorktreeIdentity -RepositoryPath $Request.RepositoryRoot -ExpectedPath $Request.WorktreePath -ExpectedBranch $Request.BranchRef -ExpectedCommit $Request.CandidateCommit -ExpectedGitCommonDirectory $Request.GitCommonDirectory
    if ($worktree.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $worktree.Outcome 'WorktreeIdentityMismatchOrUnavailable' }
    if ($worktree.FileSafety -cne 'CleanIncludingIgnored') { return New-ForjaPublicationResult 'BLOCKED' 'WorktreeNotClean' }
    $commit = Get-ForjaGitCommitObservation -RepositoryPath $Request.RepositoryRoot -Commit $Request.CandidateCommit
    if ($commit.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $commit.Outcome 'CandidateUnavailable' }
    if ($commit.Tree -cne $Request.CandidateTree) { return New-ForjaPublicationResult 'REFUSED' 'CandidateTreeMismatch' }
    $base = Get-ForjaGitCommitObservation -RepositoryPath $Request.RepositoryRoot -Commit $Request.BaseCommit
    if ($base.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $base.Outcome 'BaseCommitUnavailable' }
    return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'LocalIdentityVerified'
}

function Get-ForjaPublicationModeCore {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Request, [Parameter(Mandatory)]$Observation, [datetimeoffset]$NowUtc = [datetimeoffset]::UtcNow, [timespan]$MaximumAge = ([timespan]::FromSeconds(30)))
    if (-not (Test-ForjaPublicationShape $Request)) { return New-ForjaPublicationResult 'REFUSED' 'MalformedPublicationRequest' }
    if ($Observation -isnot [System.Collections.IDictionary]) { return New-ForjaPublicationResult 'BLOCKED' 'ProviderObservationUnavailable' }
    foreach ($key in @('Source','ObservedAtUtc','ProviderId','ProviderNameWithOwner','ProviderIsFork','BaseRef','BaseCommit','BranchRef','BranchCommit','PrQueryComplete','PendingRequestState','PullRequests')) {
        if (-not $Observation.Contains($key)) { return New-ForjaPublicationResult 'BLOCKED' 'IncompleteProviderObservation' }
    }
    $time = [datetimeoffset]::MinValue
    if (-not [datetimeoffset]::TryParse([string]$Observation.ObservedAtUtc, [ref]$time) -or $time -gt $NowUtc -or ($NowUtc - $time) -gt $MaximumAge -or $Observation.Source -cne 'ProviderAuthoritative') { return New-ForjaPublicationResult 'BLOCKED' 'StaleOrUnsupportedProviderObservation' }
    if ($Observation.ProviderId -cne $Request.ProviderId -or $Observation.ProviderNameWithOwner -cne $Request.ProviderNameWithOwner -or $Observation.ProviderIsFork -isnot [bool] -or $Observation.ProviderIsFork -or $Observation.BaseRef -cne $Request.BaseRef -or $Observation.BaseCommit -cne $Request.BaseCommit -or $Observation.BranchRef -cne $Request.BranchRef) { return New-ForjaPublicationResult 'REFUSED' 'ProviderIdentityOrBaseMismatch' }
    if ($Observation.PrQueryComplete -isnot [bool] -or -not $Observation.PrQueryComplete -or $Observation.PullRequests -isnot [array] -or $Observation.PendingRequestState -notin @('None','Pending','Unknown')) { return New-ForjaPublicationResult 'BLOCKED' 'PrOrPendingObservationIncomplete' }
    if ($Observation.PullRequests.Count -gt 1) { return New-ForjaPublicationResult 'REFUSED' 'AmbiguousPullRequests' }
    $pr = if ($Observation.PullRequests.Count -eq 1) { $Observation.PullRequests[0] } else { $null }
    if ($null -ne $pr) {
        if ($pr -isnot [System.Collections.IDictionary]) { return New-ForjaPublicationResult 'BLOCKED' 'MalformedPullRequest' }
        foreach ($key in @('Id','RepositoryId','HeadRepositoryId','HeadRef','HeadCommit','BaseRepositoryId','BaseRef','BaseCommit','State','Draft','Title','Body')) { if (-not $pr.Contains($key)) { return New-ForjaPublicationResult 'BLOCKED' 'IncompletePullRequest' } }
        if ($pr.RepositoryId -cne $Request.ProviderId -or $pr.HeadRepositoryId -cne $Request.ProviderId -or $pr.BaseRepositoryId -cne $Request.ProviderId -or $pr.HeadRef -cne $Request.BranchRef -or $pr.BaseRef -cne $Request.BaseRef -or $pr.BaseCommit -cne $Request.BaseCommit -or $pr.State -cne 'OPEN' -or $pr.Draft -isnot [bool] -or -not $pr.Draft -or $pr.Title -cne $Request.Title -or $pr.Body -cne $Request.Body) { return New-ForjaPublicationResult 'REFUSED' 'PullRequestIdentityOrContentMismatch' }
        if ($pr.Id -isnot [string] -or [string]::IsNullOrWhiteSpace($pr.Id)) { return New-ForjaPublicationResult 'BLOCKED' 'PullRequestIdUnavailable' }
    }
    if ($null -ne $Observation.BranchCommit -and ($Observation.BranchCommit -isnot [string] -or $Observation.BranchCommit -cnotmatch '\A[0-9a-f]{40}\z')) { return New-ForjaPublicationResult 'BLOCKED' 'MalformedRemoteHead' }
    if ($null -eq $Observation.BranchCommit) {
        if ($null -ne $pr) { return New-ForjaPublicationResult 'REFUSED' 'PullRequestWithoutBranch' }
        if ($null -ne $Request.PreviousCommit) { return New-ForjaPublicationResult 'REFUSED' 'ExpectedPreviousCandidateMissing' }
        $mode = 'Initial'
    }
    elseif ($Observation.BranchCommit -ceq $Request.CandidateCommit) {
        if ($null -ne $Request.PreviousCommit) { return New-ForjaPublicationResult 'REFUSED' 'PreviousCandidateUnexpected' }
        $mode = if ($null -eq $pr) { 'PrOnly' } else { 'AlreadyPublished' }
    }
    elseif ($null -ne $Request.PreviousCommit -and $Observation.BranchCommit -ceq $Request.PreviousCommit) {
        if ($null -eq $pr -or $pr.HeadCommit -cne $Request.PreviousCommit) { return New-ForjaPublicationResult 'REFUSED' 'PreviousPullRequestHeadMismatch' }
        $mode = 'Update'
    }
    else { return New-ForjaPublicationResult 'REFUSED' 'UnexpectedRemoteHead' }
    if ($null -ne $pr -and $mode -ne 'Update' -and $pr.HeadCommit -cne $Request.CandidateCommit) { return New-ForjaPublicationResult 'REFUSED' 'PullRequestHeadMismatch' }
    if ($Observation.PendingRequestState -cne 'None') { return New-ForjaPublicationResult 'BLOCKED' 'PendingRequestUnresolved' }
    $effects = switch ($mode) { 'Initial' { @('CreateRef','CreatePr') } 'PrOnly' { @('CreatePr') } 'Update' { @('UpdateRef') } default { @() } }
    $prior = [ordered]@{ branchCommit = $Observation.BranchCommit; prId = if ($null -eq $pr) { $null } else { $pr.Id }; prHead = if ($null -eq $pr) { $null } else { $pr.HeadCommit } }
    $target = [ordered]@{ repositoryRoot = $Request.RepositoryRoot; gitCommonDirectory = $Request.GitCommonDirectory; worktreePath = $Request.WorktreePath; attemptDirectory = $Request.AttemptDirectory; remoteName = $Request.RemoteName; providerId = $Request.ProviderId; providerNameWithOwner = $Request.ProviderNameWithOwner; taskId = $Request.TaskId; owner = $Request.Owner; scopeRevision = $Request.ScopeRevision; branchRef = $Request.BranchRef; candidateCommit = $Request.CandidateCommit; candidateTree = $Request.CandidateTree; baseRef = $Request.BaseRef; baseCommit = $Request.BaseCommit; mode = $mode; prior = $prior; disclosureScope = $Request.DisclosureScope; title = $Request.Title; body = $Request.Body; draft = $Request.Draft; effects = $effects }
    $plan = [pscustomobject]@{ Mode = $mode; Effects = $effects; Prior = $prior; TargetDigest = (Get-ForjaObjectIdentity -InputObject $target); Target = $target }
    return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'PublicationModeSelected' $mode $plan
}

function Get-ForjaPublicationMode {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Request, [Parameter(Mandatory)][string]$AttemptDirectory)
    if (-not (Test-ForjaPublicationShape $Request)) { return New-ForjaPublicationResult 'REFUSED' 'MalformedPublicationRequest' }
    if (-not (Test-ForjaPublicationStoreSubject -Request $Request -Directory $AttemptDirectory)) { return New-ForjaPublicationResult 'REFUSED' 'AttemptStoreSubjectMismatch' }
    $storeLock = Enter-ForjaPublicationStore -Request $Request -Directory $AttemptDirectory
    if ($null -eq $storeLock) { return New-ForjaPublicationResult 'BLOCKED' 'AttemptStoreBusyOrUnsafe' }
    try {
    try { $attempts = @(Get-ForjaPublicationStoredAttempts -Request $Request -Directory $AttemptDirectory) }
    catch { return New-ForjaPublicationResult 'BLOCKED' 'AttemptStoreUnavailableOrCorrupt' }
    foreach ($attempt in $attempts) {
        if ($attempt.Events[0].subject.repositoryRoot -cne $Request.RepositoryRoot -or $attempt.Events[0].subject.branchRef -cne $Request.BranchRef) { continue }
        if ($attempt.Last.outcome -ceq 'SUCCEEDED_VERIFIED' -or $attempt.Last.outcome -ceq 'FAILED' -or
            ($attempt.Last.stage -ceq 'Reconciled' -and $attempt.Last.outcome -ceq 'PARTIAL' -and $attempt.Last.transmission -ceq 'NoPendingPr')) { continue }
        return New-ForjaPublicationResult 'BLOCKED' 'PriorPublicationAttemptUnresolved'
    }
    $adapter = New-ForjaProductionPublicationAdapter
    try { $observation = & $adapter.Observe $Request }
    catch { return New-ForjaProviderObservationFailure $_ }
    Get-ForjaPublicationModeCore -Request $Request -Observation $observation
    }
    finally { $storeLock.Dispose() }
}

function Test-ForjaPublicationAuthorization {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Authorization, [Parameter(Mandatory)]$Plan, [datetimeoffset]$NowUtc = [datetimeoffset]::UtcNow)
    if ($Authorization -isnot [System.Collections.IDictionary]) { return New-ForjaPublicationResult 'BLOCKED' 'AuthorizationMissing' }
    if ($Authorization.Contains('Denied') -and $Authorization.Denied -eq $true) { return New-ForjaPublicationResult 'REFUSED' 'AuthorizationDenied' }
    foreach ($key in @('Authority','Verified','GrantedAtUtc','ExpiresAtUtc','TargetDigest','Mode','Effects','Revoked')) { if (-not $Authorization.Contains($key)) { return New-ForjaPublicationResult 'BLOCKED' 'AuthorizationIncomplete' } }
    if ($Authorization.Revoked -eq $true) { return New-ForjaPublicationResult 'REFUSED' 'AuthorizationRevoked' }
    if ($Authorization.Contains('Consumed') -and $Authorization.Consumed -eq $true) { return New-ForjaPublicationResult 'BLOCKED' 'AuthorizationConsumed' }
    if ($Authorization.Authority -isnot [string] -or [string]::IsNullOrWhiteSpace($Authorization.Authority) -or $Authorization.Verified -isnot [bool] -or -not $Authorization.Verified) { return New-ForjaPublicationResult 'BLOCKED' 'HumanAuthorityUnverified' }
    $granted = [datetimeoffset]::MinValue; $expires = [datetimeoffset]::MinValue
    if (-not [datetimeoffset]::TryParse([string]$Authorization.GrantedAtUtc,[ref]$granted) -or -not [datetimeoffset]::TryParse([string]$Authorization.ExpiresAtUtc,[ref]$expires) -or $granted -gt $NowUtc -or $expires -le $NowUtc) { return New-ForjaPublicationResult 'BLOCKED' 'AuthorizationExpiredOrInvalid' }
    if ($Authorization.TargetDigest -cne $Plan.TargetDigest -or $Authorization.Mode -cne $Plan.Mode -or $Authorization.Effects -isnot [array] -or (@($Authorization.Effects) -join ',') -cne (@($Plan.Effects) -join ',')) { return New-ForjaPublicationResult 'REFUSED' 'AuthorizationTargetMismatch' }
    return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'AuthorizationCurrent' $Plan.Mode $Plan
}

function Invoke-ForjaPublicationCore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Request,
        [Parameter(Mandatory)]$Evidence,
        [Parameter(Mandatory)]$CurrentValidationSubject,
        [Parameter(Mandatory)][System.Collections.IDictionary]$CurrentEnvironment,
        [Parameter(Mandatory)]$Authorization,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Adapter,
        [timespan]$MaximumEvidenceAge = ([timespan]::FromHours(24)),
        $AttemptContext = $null
    )
    $history = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-ForjaPublicationShape $Request)) { return New-ForjaPublicationResult 'REFUSED' 'MalformedPublicationRequest' }
    if (-not $Adapter.Contains('Observe') -or $Adapter.Observe -isnot [scriptblock]) { return New-ForjaPublicationResult 'BLOCKED' 'ProviderObserverUnavailable' }
    try {
        $validationMatches = $CurrentValidationSubject -is [System.Collections.IDictionary] -and $CurrentValidationSubject.candidate.commit -ceq $Request.CandidateCommit -and $CurrentValidationSubject.candidate.tree -ceq $Request.CandidateTree -and $CurrentValidationSubject.repository.repositoryRoot -ceq $Request.RepositoryRoot -and $CurrentValidationSubject.worktree.path -ceq $Request.WorktreePath -and $CurrentValidationSubject.worktree.branchRef -ceq $Request.BranchRef -and $CurrentValidationSubject.task.id -ceq $Request.TaskId -and $CurrentValidationSubject.task.scopeRevision -ceq $Request.ScopeRevision
    }
    catch { $validationMatches = $false }
    if (-not $validationMatches) { return New-ForjaPublicationResult 'REFUSED' 'ValidationSubjectMismatch' }
    $applicability = Test-ForjaEvidenceApplicability -Evidence $Evidence -CurrentSubject $CurrentValidationSubject -CurrentEnvironment $CurrentEnvironment -MaximumAge $MaximumEvidenceAge
    if (-not $applicability.Applicable -or $Evidence.aggregate.verification -cne 'PASS' -or $Evidence.aggregate.operationOutcome -cne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult 'BLOCKED' 'CurrentPassEvidenceRequired' }
    $local = Test-ForjaPublicationLocal -Request $Request
    if ($local.Outcome -ne 'SUCCEEDED_VERIFIED') { return $local }
    try { $observation = & $Adapter.Observe $Request }
    catch { return New-ForjaProviderObservationFailure $_ }
    $decision = Get-ForjaPublicationModeCore -Request $Request -Observation $observation
    if ($decision.Outcome -ne 'SUCCEEDED_VERIFIED') { return $decision }
    $plan = $decision.Plan
    if ($null -ne $AttemptContext -and $AttemptContext.Plan.TargetDigest -cne $plan.TargetDigest) { return New-ForjaPublicationResult 'BLOCKED' 'AttemptPlanChanged' $plan.Mode $plan $history.ToArray() }
    $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $plan
    if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return $authority }
    $history.Add([pscustomobject]@{ Stage = 'Preflight'; Observation = $observation; Plan = $plan })
    if ($plan.Mode -ceq 'AlreadyPublished') {
        try { $matching = & $Adapter.Observe $Request } catch { return New-ForjaPublicationResult 'BLOCKED' 'PublicationReobservationFailed' $plan.Mode $plan $history.ToArray() }
        $verified = Get-ForjaPublicationModeCore -Request $Request -Observation $matching
        if ($verified.Outcome -ne 'SUCCEEDED_VERIFIED' -or $verified.Mode -cne 'AlreadyPublished' -or $verified.Plan.TargetDigest -cne $plan.TargetDigest) { return New-ForjaPublicationResult 'BLOCKED' 'PublicationChangedDuringVerification' $plan.Mode $plan $history.ToArray() }
        $local = Test-ForjaPublicationLocal -Request $Request
        if ($local.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $local.Outcome 'LocalIdentityChangedDuringVerification' $plan.Mode $plan $history.ToArray() }
        try { $applicability = Test-ForjaEvidenceApplicability -Evidence $Evidence -CurrentSubject $CurrentValidationSubject -CurrentEnvironment $CurrentEnvironment -MaximumAge $MaximumEvidenceAge }
        catch { return New-ForjaPublicationResult 'BLOCKED' 'EvidenceRecheckUnavailable' $plan.Mode $plan $history.ToArray() }
        if (-not $applicability.Applicable) { return New-ForjaPublicationResult 'BLOCKED' 'EvidenceBecameStale' $plan.Mode $plan $history.ToArray() }
        $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $plan
        if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return $authority }
        $history.Add([pscustomobject]@{ Stage = 'VerifiedExisting'; Observation = $matching })
        return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'AlreadyPublishedVerified' $plan.Mode $plan $history.ToArray()
    }
    foreach ($effect in @($plan.Effects)) {
        if (-not $Adapter.Contains($effect) -or $Adapter[$effect] -isnot [scriptblock]) { return New-ForjaPublicationResult 'BLOCKED' 'ProviderMutationCapabilityUnavailable' $plan.Mode $plan $history.ToArray() }
    }
    # Re-observe the exact prior state immediately before the first effect.
    $local = Test-ForjaPublicationLocal -Request $Request
    if ($local.Outcome -ne 'SUCCEEDED_VERIFIED') { return $local }
    $applicability = Test-ForjaEvidenceApplicability -Evidence $Evidence -CurrentSubject $CurrentValidationSubject -CurrentEnvironment $CurrentEnvironment -MaximumAge $MaximumEvidenceAge
    if (-not $applicability.Applicable) { return New-ForjaPublicationResult 'BLOCKED' 'EvidenceBecameStale' $plan.Mode $plan $history.ToArray() }
    $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $plan
    if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return $authority }
    try { $fresh = & $Adapter.Observe $Request }
    catch { return New-ForjaProviderObservationFailure $_ $plan.Mode $plan $history.ToArray() }
    $freshDecision = Get-ForjaPublicationModeCore -Request $Request -Observation $fresh
    if ($freshDecision.Outcome -ne 'SUCCEEDED_VERIFIED' -or $freshDecision.Plan.TargetDigest -cne $plan.TargetDigest) { return New-ForjaPublicationResult $(if ($freshDecision.Outcome -eq 'REFUSED') { 'REFUSED' } else { 'BLOCKED' }) 'ProviderStateChangedBeforeEffect' $plan.Mode $plan $history.ToArray() }
    $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $plan
    if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return $authority }
    $local = Test-ForjaPublicationLocal -Request $Request
    if ($local.Outcome -ne 'SUCCEEDED_VERIFIED') { return $local }
    $applicability = Test-ForjaEvidenceApplicability -Evidence $Evidence -CurrentSubject $CurrentValidationSubject -CurrentEnvironment $CurrentEnvironment -MaximumAge $MaximumEvidenceAge
    if (-not $applicability.Applicable) { return New-ForjaPublicationResult 'BLOCKED' 'EvidenceBecameStale' $plan.Mode $plan $history.ToArray() }
    $history.Add([pscustomobject]@{ Stage = 'BeforeFirstEffect'; Observation = $fresh })
    if ($plan.Mode -ceq 'Update') {
        if ($null -ne $AttemptContext -and -not (Save-ForjaPublicationEvent -Context $AttemptContext -Stage 'BeforeUpdateRef' -Transmission 'MayTransmit')) { return New-ForjaPublicationResult 'BLOCKED' 'PreEffectPersistenceFailed' $plan.Mode $plan $history.ToArray() }
        try { $updateResult = & $Adapter.UpdateRef $Request $plan } catch { $updateResult = [pscustomobject]@{ Status = 'Unknown' } }
        $history.Add([pscustomobject]@{ Stage = 'UpdateRef'; Result = $updateResult })
        if ($null -ne $AttemptContext -and -not (Save-ForjaPublicationEvent -Context $AttemptContext -Stage 'AfterUpdateRef' -Transmission 'Transmitted' -Result $updateResult)) { return New-ForjaPublicationResult 'UNKNOWN' 'EffectEvidencePersistenceFailed' $plan.Mode $plan $history.ToArray() }
        if ((Get-ForjaPublicationEventValue $updateResult 'CleanupStatus') -eq 'Failed') { return New-ForjaPublicationResult $updateResult.Outcome 'TemporaryPushContextCleanupFailed' $plan.Mode $plan $history.ToArray() }
        if ($null -eq $updateResult -or $updateResult.Status -cne 'Succeeded') { return New-ForjaPublicationResult 'UNKNOWN' 'RefUpdateUnverified' $plan.Mode $plan $history.ToArray() }
        try { $afterUpdate = & $Adapter.Observe $Request } catch { return New-ForjaPublicationResult 'UNKNOWN' 'UpdatePostconditionUnavailable' $plan.Mode $plan $history.ToArray() }
        $history.Add([pscustomobject]@{ Stage = 'AfterUpdate'; Observation = $afterUpdate })
        $postRequest = @{}
        foreach ($key in $Request.Keys) { $postRequest[$key] = $Request[$key] }
        $postRequest.PreviousCommit = $null
        $postUpdate = Get-ForjaPublicationModeCore -Request $postRequest -Observation $afterUpdate
        if ($postUpdate.Outcome -ne 'SUCCEEDED_VERIFIED' -or $postUpdate.Mode -cne 'AlreadyPublished') { return New-ForjaPublicationResult 'UNKNOWN' 'UpdatePostconditionUnexpected' $plan.Mode $plan $history.ToArray() }
        return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'UpdateVerified' $plan.Mode $plan $history.ToArray()
    }
    if ($plan.Mode -ceq 'Initial') {
        if ($null -ne $AttemptContext -and -not (Save-ForjaPublicationEvent -Context $AttemptContext -Stage 'BeforeCreateRef' -Transmission 'MayTransmit')) { return New-ForjaPublicationResult 'BLOCKED' 'PreEffectPersistenceFailed' $plan.Mode $plan $history.ToArray() }
        try { $refResult = & $Adapter.CreateRef $Request $plan }
        catch { $refResult = [pscustomobject]@{ Status = 'Unknown' } }
        $history.Add([pscustomobject]@{ Stage = 'CreateRef'; Result = $refResult })
        if ($null -ne $AttemptContext -and -not (Save-ForjaPublicationEvent -Context $AttemptContext -Stage 'AfterCreateRef' -Transmission 'Transmitted' -Result $refResult)) { return New-ForjaPublicationResult 'UNKNOWN' 'EffectEvidencePersistenceFailed' $plan.Mode $plan $history.ToArray() }
        if ((Get-ForjaPublicationEventValue $refResult 'CleanupStatus') -eq 'Failed') { return New-ForjaPublicationResult $refResult.Outcome 'TemporaryPushContextCleanupFailed' $plan.Mode $plan $history.ToArray() }
        if ($null -eq $refResult -or $refResult.Status -cne 'Succeeded') {
            if ($null -ne $refResult -and $refResult.Status -ceq 'FailedWithoutEffect') {
                $reconciled = Resolve-ForjaPublicationAttemptCore -Request $Request -PriorHistory $history.ToArray() -Adapter $Adapter
                if ($reconciled.Outcome -ceq 'FAILED') { return New-ForjaPublicationResult 'FAILED' 'RefCreationFailedWithoutEffect' $plan.Mode $plan $reconciled.History }
                if ($reconciled.Outcome -ceq 'PARTIAL') { return New-ForjaPublicationResult 'PARTIAL' 'RefEffectObservedAfterFailure' $plan.Mode $plan $reconciled.History }
            }
            return New-ForjaPublicationResult 'UNKNOWN' 'RefCreationUnverified' $plan.Mode $plan $history.ToArray()
        }
        try { $afterRef = & $Adapter.Observe $Request }
        catch { return New-ForjaPublicationResult 'UNKNOWN' 'RefPostconditionUnavailable' $plan.Mode $plan $history.ToArray() }
        $history.Add([pscustomobject]@{ Stage = 'AfterRef'; Observation = $afterRef })
        $afterRefDecision = Get-ForjaPublicationModeCore -Request $Request -Observation $afterRef
        if ($afterRefDecision.Outcome -ne 'SUCCEEDED_VERIFIED' -or $afterRefDecision.Mode -cne 'PrOnly') { return New-ForjaPublicationResult 'UNKNOWN' 'RefPostconditionUnexpected' $plan.Mode $plan $history.ToArray() }
    }
    # A PR-only continuation also arrives here. The exact branch and authoritative
    # PR absence are re-observed, including pending-request state, before creation.
    $local = Test-ForjaPublicationLocal -Request $Request
    if ($local.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { $local.Outcome }) 'LocalIdentityChangedBeforePr' $plan.Mode $plan $history.ToArray() }
    $applicability = Test-ForjaEvidenceApplicability -Evidence $Evidence -CurrentSubject $CurrentValidationSubject -CurrentEnvironment $CurrentEnvironment -MaximumAge $MaximumEvidenceAge
    if (-not $applicability.Applicable) { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { 'BLOCKED' }) 'EvidenceBecameStale' $plan.Mode $plan $history.ToArray() }
    $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $plan
    if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { $authority.Outcome }) 'AuthorizationChangedBeforePr' $plan.Mode $plan $history.ToArray() }
    try { $beforePr = & $Adapter.Observe $Request }
    catch { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'UNKNOWN' } else { 'BLOCKED' }) 'PrPreconditionUnavailable' $plan.Mode $plan $history.ToArray() }
    $beforePrDecision = Get-ForjaPublicationModeCore -Request $Request -Observation $beforePr
    if ($beforePrDecision.Outcome -ne 'SUCCEEDED_VERIFIED' -or $beforePrDecision.Mode -cne 'PrOnly') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { 'REFUSED' }) 'PrPreconditionChanged' $plan.Mode $plan $history.ToArray() }
    $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $plan
    if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { $authority.Outcome }) 'AuthorizationChangedBeforePr' $plan.Mode $plan $history.ToArray() }
    $local = Test-ForjaPublicationLocal -Request $Request
    if ($local.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { $local.Outcome }) 'LocalIdentityChangedBeforePr' $plan.Mode $plan $history.ToArray() }
    $applicability = Test-ForjaEvidenceApplicability -Evidence $Evidence -CurrentSubject $CurrentValidationSubject -CurrentEnvironment $CurrentEnvironment -MaximumAge $MaximumEvidenceAge
    if (-not $applicability.Applicable) { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { 'BLOCKED' }) 'EvidenceBecameStale' $plan.Mode $plan $history.ToArray() }
    $history.Add([pscustomobject]@{ Stage = 'BeforePr'; Observation = $beforePr })
    if ($null -ne $AttemptContext -and -not (Save-ForjaPublicationEvent -Context $AttemptContext -Stage 'BeforeCreatePr' -Transmission 'MayTransmit')) { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { 'BLOCKED' }) 'PreEffectPersistenceFailed' $plan.Mode $plan $history.ToArray() }
    try { $prResult = & $Adapter.CreatePr $Request $plan }
    catch { $prResult = [pscustomobject]@{ Status = 'Unknown' } }
    $history.Add([pscustomobject]@{ Stage = 'CreatePr'; Result = $prResult })
    if ($null -ne $AttemptContext -and -not (Save-ForjaPublicationEvent -Context $AttemptContext -Stage 'AfterCreatePr' -Transmission 'Transmitted' -Result $prResult)) { return New-ForjaPublicationResult 'UNKNOWN' 'EffectEvidencePersistenceFailed' $plan.Mode $plan $history.ToArray() }
    if ($null -eq $prResult -or $prResult.Status -cne 'Succeeded') {
        if ($null -ne $prResult -and $prResult.Status -ceq 'FailedWithoutEffect') {
            $reconciled = Resolve-ForjaPublicationAttemptCore -Request $Request -PriorHistory $history.ToArray() -Adapter $Adapter
            if ($reconciled.Outcome -ceq 'PARTIAL') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { 'FAILED' }) 'PrCreationFailedWithoutEffect' $plan.Mode $plan $reconciled.History }
            if ($reconciled.Outcome -ceq 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'MatchingPublicationReconciled' $plan.Mode $plan $reconciled.History }
        }
        return New-ForjaPublicationResult 'UNKNOWN' 'PrCreationUnverified' $plan.Mode $plan $history.ToArray()
    }
    try { $afterPr = & $Adapter.Observe $Request }
    catch { return New-ForjaPublicationResult 'UNKNOWN' 'PrPostconditionUnavailable' $plan.Mode $plan $history.ToArray() }
    $history.Add([pscustomobject]@{ Stage = 'AfterPr'; Observation = $afterPr })
    $post = Get-ForjaPublicationModeCore -Request $Request -Observation $afterPr
    if ($post.Outcome -ne 'SUCCEEDED_VERIFIED' -or $post.Mode -cne 'AlreadyPublished') { return New-ForjaPublicationResult 'UNKNOWN' 'PublicationPostconditionUnexpected' $plan.Mode $plan $history.ToArray() }
    return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'PublicationVerified' $plan.Mode $plan $history.ToArray()
}

function Resolve-ForjaPublicationAttemptCore {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Request, [Parameter(Mandatory)][object[]]$PriorHistory, [Parameter(Mandatory)][System.Collections.IDictionary]$Adapter)
    if ($PriorHistory.Count -eq 0) { return New-ForjaPublicationResult 'BLOCKED' 'PriorAttemptEvidenceRequired' }
    if (-not $Adapter.Contains('Observe') -or $Adapter.Observe -isnot [scriptblock]) { return New-ForjaPublicationResult 'BLOCKED' 'ProviderObserverUnavailable' '' $null $PriorHistory }
    try { $observation = & $Adapter.Observe $Request }
    catch { return New-ForjaPublicationResult 'UNKNOWN' 'ReconciliationObservationUnavailable' '' $null $PriorHistory }
    $history = @($PriorHistory) + @([pscustomobject]@{ Stage = 'Reconciliation'; Observation = $observation })
    $inspectionRequest = @{}
    foreach ($key in $Request.Keys) { $inspectionRequest[$key] = $Request[$key] }
    $inspectionRequest.PreviousCommit = $null
    $mode = Get-ForjaPublicationModeCore -Request $inspectionRequest -Observation $observation
    if ($mode.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult 'UNKNOWN' 'ReconciliationInconclusive' '' $null $history }
    switch ($mode.Mode) {
        'AlreadyPublished' { return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'MatchingPublicationReconciled' $mode.Mode $mode.Plan $history }
        'PrOnly' { return New-ForjaPublicationResult 'PARTIAL' 'RemoteCandidateWithoutPr' $mode.Mode $mode.Plan $history }
        'Initial' { return New-ForjaPublicationResult 'FAILED' 'NoPublicationEffectObserved' $mode.Mode $mode.Plan $history }
        default { return New-ForjaPublicationResult 'UNKNOWN' 'UnexpectedReconciliationMode' $mode.Mode $mode.Plan $history }
    }
}

function Invoke-ForjaPublication {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Request,
        [Parameter(Mandatory)]$Evidence,
        [Parameter(Mandatory)]$CurrentValidationSubject,
        [Parameter(Mandatory)][System.Collections.IDictionary]$CurrentEnvironment,
        [Parameter(Mandatory)]$Authorization,
        [Parameter(Mandatory)][string]$AttemptDirectory,
        [timespan]$MaximumEvidenceAge = ([timespan]::FromHours(24))
    )
    if (-not (Test-ForjaPublicationShape $Request)) { return New-ForjaPublicationResult 'REFUSED' 'MalformedPublicationRequest' }
    if (-not (Test-ForjaPublicationStoreSubject -Request $Request -Directory $AttemptDirectory)) { return New-ForjaPublicationResult 'REFUSED' 'AttemptStoreSubjectMismatch' }
    if ($Authorization -isnot [System.Collections.IDictionary] -or -not $Authorization.Contains('Id') -or
        $Authorization.Id -isnot [string] -or $Authorization.Id -cnotmatch '\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z' -or
        $Authorization.Authority -cne $Request.Owner -or -not $Authorization.Contains('Consumed') -or $Authorization.Consumed -isnot [bool]) {
        return New-ForjaPublicationResult 'BLOCKED' 'KnownUnconsumedHumanGrantRequired'
    }
    $storeLock = Enter-ForjaPublicationStore -Request $Request -Directory $AttemptDirectory
    if ($null -eq $storeLock) { return New-ForjaPublicationResult 'BLOCKED' 'AttemptStoreBusyOrUnsafe' }
    try {
    try { $attempts = @(Get-ForjaPublicationStoredAttempts -Request $Request -Directory $AttemptDirectory) }
    catch { return New-ForjaPublicationResult 'BLOCKED' 'AttemptStoreUnavailableOrCorrupt' }
    foreach ($attempt in $attempts) {
        if ($attempt.Events[0].authorizationId -ceq $Authorization.Id) { return New-ForjaPublicationResult 'BLOCKED' 'AuthorizationAlreadyUsed' }
        if ($attempt.Events[0].subject.repositoryRoot -cne $Request.RepositoryRoot -or $attempt.Events[0].subject.branchRef -cne $Request.BranchRef) { continue }
        if ($attempt.Last.outcome -ceq 'SUCCEEDED_VERIFIED' -or $attempt.Last.outcome -ceq 'FAILED' -or
            ($attempt.Last.stage -ceq 'Reconciled' -and $attempt.Last.outcome -ceq 'PARTIAL' -and $attempt.Last.transmission -ceq 'NoPendingPr')) { continue }
        return New-ForjaPublicationResult 'BLOCKED' 'PriorPublicationAttemptUnresolved'
    }
    $adapter = New-ForjaProductionPublicationAdapter
    try { $observation = & $adapter.Observe $Request }
    catch { return New-ForjaProviderObservationFailure $_ }
    $decision = Get-ForjaPublicationModeCore -Request $Request -Observation $observation
    if ($decision.Outcome -ne 'SUCCEEDED_VERIFIED') { return $decision }
    $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $decision.Plan
    if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return $authority }
    $context = [pscustomobject]@{
        Request = $Request; Directory = $AttemptDirectory; AttemptId = [guid]::NewGuid().ToString('D')
        AuthorizationId = $Authorization.Id; Plan = $decision.Plan; RequestDigest = (Get-ForjaObjectIdentity -InputObject $Request); Sequence = 0
    }
    if (-not (Save-ForjaPublicationEvent -Context $context -Stage 'Prepared' -Transmission 'NotStarted')) { return New-ForjaPublicationResult 'BLOCKED' 'AttemptPersistenceFailed' }
    $result = Invoke-ForjaPublicationCore -Request $Request -Evidence $Evidence -CurrentValidationSubject $CurrentValidationSubject -CurrentEnvironment $CurrentEnvironment -Authorization $Authorization -Adapter $adapter -MaximumEvidenceAge $MaximumEvidenceAge -AttemptContext $context
    $postObservation = if ($result.History.Count -gt 0) { @($result.History | Where-Object { $_.PSObject.Properties.Name -contains 'Observation' -and $null -ne $_.Observation } | Select-Object -Last 1) } else { @() }
    $post = if ($postObservation.Count -gt 0) { $postObservation[0].Observation } else { $null }
    if (-not (Save-ForjaPublicationEvent -Context $context -Stage 'Completed' -Transmission 'Finished' -Outcome $result.Outcome -Observation $post)) {
        return New-ForjaPublicationResult 'UNKNOWN' 'FinalAttemptPersistenceFailed' $result.Mode $result.Plan $result.History $context.AttemptId
    }
    $result.AttemptId = $context.AttemptId
    return $result
    }
    finally { $storeLock.Dispose() }
}

function Resolve-ForjaPublicationAttempt {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Request, [Parameter(Mandatory)][string]$AttemptDirectory, [Parameter(Mandatory)][string]$AttemptId)
    if (-not (Test-ForjaPublicationShape $Request) -or $AttemptId -cnotmatch '\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z') { return New-ForjaPublicationResult 'REFUSED' 'MalformedReconciliationRequest' }
    if (-not (Test-ForjaPublicationStoreSubject -Request $Request -Directory $AttemptDirectory)) { return New-ForjaPublicationResult 'REFUSED' 'AttemptStoreSubjectMismatch' }
    $storeLock = Enter-ForjaPublicationStore -Request $Request -Directory $AttemptDirectory
    if ($null -eq $storeLock) { return New-ForjaPublicationResult 'BLOCKED' 'AttemptStoreBusyOrUnsafe' }
    try {
    try { $attempts = @(Get-ForjaPublicationStoredAttempts -Request $Request -Directory $AttemptDirectory) }
    catch { return New-ForjaPublicationResult 'BLOCKED' 'AttemptStoreUnavailableOrCorrupt' }
    $selected = @($attempts | Where-Object { $_.AttemptId -ceq $AttemptId })
    if ($selected.Count -ne 1) { return New-ForjaPublicationResult 'BLOCKED' 'AttemptNotFound' }
    $events = $selected[0].Events
    if ($events[0].subject.repositoryRoot -cne $Request.RepositoryRoot -or $events[0].subject.branchRef -cne $Request.BranchRef -or
        $events[0].subject.candidateCommit -cne $Request.CandidateCommit -or $events[0].subject.providerId -cne $Request.ProviderId -or
        $events[0].requestDigest -cne (Get-ForjaObjectIdentity -InputObject $Request)) { return New-ForjaPublicationResult 'REFUSED' 'AttemptSubjectMismatch' }
    $adapter = New-ForjaProductionPublicationAdapter
    try { $observation = & $adapter.Observe $Request } catch { return New-ForjaPublicationResult 'UNKNOWN' 'ReconciliationObservationUnavailable' }
    $inspectionRequest = @{}
    foreach ($key in $Request.Keys) { $inspectionRequest[$key] = $Request[$key] }
    $inspectionRequest.PreviousCommit = $null
    $mode = Get-ForjaPublicationModeCore -Request $inspectionRequest -Observation $observation
    $prMayHaveBeenSent = @($events | Where-Object { $_.stage -ceq 'BeforeCreatePr' -or $_.stage -ceq 'AfterCreatePr' }).Count -gt 0
    $refMayHaveBeenSent = @($events | Where-Object { $_.stage -in @('BeforeCreateRef','AfterCreateRef','BeforeUpdateRef','AfterUpdateRef') }).Count -gt 0
    $outcome = 'UNKNOWN'; $reason = 'ReconciliationInconclusive'; $transmission = 'Unknown'
    if ($mode.Outcome -eq 'SUCCEEDED_VERIFIED' -and $mode.Mode -ceq 'AlreadyPublished') { $outcome = 'SUCCEEDED_VERIFIED'; $reason = 'MatchingPublicationReconciled'; $transmission = 'Verified' }
    elseif ($mode.Outcome -eq 'SUCCEEDED_VERIFIED' -and $mode.Mode -ceq 'PrOnly' -and -not $prMayHaveBeenSent -and $refMayHaveBeenSent) { $outcome = 'PARTIAL'; $reason = 'RemoteCandidateWithoutPr'; $transmission = 'NoPendingPr' }
    elseif (-not $refMayHaveBeenSent -and -not $prMayHaveBeenSent) { $outcome = 'FAILED'; $reason = 'NoEffectWasInitiated'; $transmission = 'NotStarted' }
    $context = [pscustomobject]@{
        Request = $Request; Directory = $AttemptDirectory; AttemptId = $AttemptId; AuthorizationId = $events[0].authorizationId
        Plan = [pscustomobject]@{ TargetDigest = $events[0].planDigest; Mode = $events[0].mode; Effects = @($events[0].intendedEffects) }; RequestDigest = $events[0].requestDigest
        Sequence = $events[-1].sequence
    }
    if (-not (Save-ForjaPublicationEvent -Context $context -Stage 'Reconciled' -Transmission $transmission -Outcome $outcome -Observation $observation)) { return New-ForjaPublicationResult 'UNKNOWN' 'ReconciliationPersistenceFailed' }
    New-ForjaPublicationResult $outcome $reason $mode.Mode $mode.Plan $events $AttemptId
    }
    finally { $storeLock.Dispose() }
}

Export-ModuleMember -Function Get-ForjaPublicationMode, Test-ForjaPublicationAuthorization, Invoke-ForjaPublication, Resolve-ForjaPublicationAttempt
