Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\Forja.GitIdentity\Forja.GitIdentity.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.Validation\Forja.Evidence.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.Configuration\Forja.Identity.psm1')

function New-ForjaPublicationResult {
    param([string]$Outcome, [string]$Reason, [string]$Mode = '', $Plan = $null, [object[]]$History = @())
    [pscustomobject]@{ Outcome = $Outcome; Reason = $Reason; Mode = $Mode; Plan = $Plan; History = @($History); ObservedAtUtc = [datetimeoffset]::UtcNow }
}

function Test-ForjaPublicationShape {
    param($Request)
    if ($Request -isnot [System.Collections.IDictionary]) { return $false }
    $strings = @('RepositoryRoot','GitCommonDirectory','WorktreePath','ProviderNameWithOwner','BranchRef','BaseRef','CandidateCommit','CandidateTree','BaseCommit','TaskId','ScopeRevision','DisclosureScope','Title','Body')
    foreach ($key in $strings) {
        if (-not $Request.Contains($key) -or $Request[$key] -isnot [string] -or [string]::IsNullOrWhiteSpace($Request[$key]) -or $Request[$key].Contains([char]0)) { return $false }
    }
    if ($Request.ProviderId -isnot [string] -or $Request.ProviderId -cnotmatch '\A[1-9][0-9]*\z') { return $false }
    if ($Request.ProviderIsFork -isnot [bool] -or $Request.ProviderIsFork) { return $false }
    if ($Request.ProviderNameWithOwner -cnotmatch '\A[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z') { return $false }
    if ($Request.BranchRef -cnotmatch '\Arefs/heads/[A-Za-z0-9._/-]+\z' -or $Request.BaseRef -cnotmatch '\Arefs/heads/[A-Za-z0-9._/-]+\z' -or $Request.BranchRef -ceq $Request.BaseRef) { return $false }
    foreach ($key in @('CandidateCommit','CandidateTree','BaseCommit')) { if ($Request[$key] -cnotmatch '\A[0-9a-f]{40}\z') { return $false } }
    if ($Request.Title.Length -gt 256 -or $Request.Body.Length -gt 65536 -or $Request.Draft -isnot [bool] -or -not $Request.Draft) { return $false }
    if (-not $Request.Contains('PreviousCommit') -or ($null -ne $Request.PreviousCommit -and ($Request.PreviousCommit -isnot [string] -or $Request.PreviousCommit -cnotmatch '\A[0-9a-f]{40}\z'))) { return $false }
    return $true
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

function Get-ForjaPublicationMode {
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
    $effects = switch ($mode) { 'Initial' { @('CreateRef','CreatePr') } 'PrOnly' { @('CreatePr') } 'Update' { @('UpdateRef','UpdatePr') } default { @() } }
    $prior = [ordered]@{ branchCommit = $Observation.BranchCommit; prId = if ($null -eq $pr) { $null } else { $pr.Id }; prHead = if ($null -eq $pr) { $null } else { $pr.HeadCommit } }
    $target = [ordered]@{ providerId = $Request.ProviderId; providerNameWithOwner = $Request.ProviderNameWithOwner; taskId = $Request.TaskId; scopeRevision = $Request.ScopeRevision; branchRef = $Request.BranchRef; candidateCommit = $Request.CandidateCommit; candidateTree = $Request.CandidateTree; baseRef = $Request.BaseRef; baseCommit = $Request.BaseCommit; mode = $mode; prior = $prior; disclosureScope = $Request.DisclosureScope; title = $Request.Title; body = $Request.Body; draft = $Request.Draft; effects = $effects }
    $plan = [pscustomobject]@{ Mode = $mode; Effects = $effects; Prior = $prior; TargetDigest = (Get-ForjaObjectIdentity -InputObject $target); Target = $target }
    return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'PublicationModeSelected' $mode $plan
}

function Test-ForjaPublicationAuthorization {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Authorization, [Parameter(Mandatory)]$Plan, [datetimeoffset]$NowUtc = [datetimeoffset]::UtcNow)
    if ($Authorization -isnot [System.Collections.IDictionary]) { return New-ForjaPublicationResult 'BLOCKED' 'AuthorizationMissing' }
    if ($Authorization.Contains('Denied') -and $Authorization.Denied -eq $true) { return New-ForjaPublicationResult 'REFUSED' 'AuthorizationDenied' }
    foreach ($key in @('Authority','Verified','GrantedAtUtc','ExpiresAtUtc','TargetDigest','Mode','Effects','Revoked')) { if (-not $Authorization.Contains($key)) { return New-ForjaPublicationResult 'BLOCKED' 'AuthorizationIncomplete' } }
    if ($Authorization.Revoked -eq $true) { return New-ForjaPublicationResult 'REFUSED' 'AuthorizationRevoked' }
    if ($Authorization.Authority -isnot [string] -or [string]::IsNullOrWhiteSpace($Authorization.Authority) -or $Authorization.Verified -isnot [bool] -or -not $Authorization.Verified) { return New-ForjaPublicationResult 'BLOCKED' 'HumanAuthorityUnverified' }
    $granted = [datetimeoffset]::MinValue; $expires = [datetimeoffset]::MinValue
    if (-not [datetimeoffset]::TryParse([string]$Authorization.GrantedAtUtc,[ref]$granted) -or -not [datetimeoffset]::TryParse([string]$Authorization.ExpiresAtUtc,[ref]$expires) -or $granted -gt $NowUtc -or $expires -le $NowUtc) { return New-ForjaPublicationResult 'BLOCKED' 'AuthorizationExpiredOrInvalid' }
    if ($Authorization.TargetDigest -cne $Plan.TargetDigest -or $Authorization.Mode -cne $Plan.Mode -or $Authorization.Effects -isnot [array] -or (@($Authorization.Effects) -join ',') -cne (@($Plan.Effects) -join ',')) { return New-ForjaPublicationResult 'REFUSED' 'AuthorizationTargetMismatch' }
    return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'AuthorizationCurrent' $Plan.Mode $Plan
}

function Invoke-ForjaPublication {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Request,
        [Parameter(Mandatory)]$Evidence,
        [Parameter(Mandatory)]$CurrentValidationSubject,
        [Parameter(Mandatory)][System.Collections.IDictionary]$CurrentEnvironment,
        [Parameter(Mandatory)]$Authorization,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Adapter,
        [timespan]$MaximumEvidenceAge = ([timespan]::FromHours(24))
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
    catch { return New-ForjaPublicationResult 'BLOCKED' 'ProviderObservationFailed' }
    $decision = Get-ForjaPublicationMode -Request $Request -Observation $observation
    if ($decision.Outcome -ne 'SUCCEEDED_VERIFIED') { return $decision }
    $plan = $decision.Plan
    $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $plan
    if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return $authority }
    $history.Add([pscustomobject]@{ Stage = 'Preflight'; Observation = $observation; Plan = $plan })
    if ($plan.Mode -ceq 'AlreadyPublished') { return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'AlreadyPublishedVerified' $plan.Mode $plan $history.ToArray() }
    if ($plan.Mode -ceq 'Update') {
        # A non-force GitHub ref update is not a compare-and-swap. No production
        # adapter currently provides an atomic conditional fast-forward operation.
        return New-ForjaPublicationResult 'BLOCKED' 'ConditionalFastForwardUnavailable' $plan.Mode $plan $history.ToArray()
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
    catch { return New-ForjaPublicationResult 'BLOCKED' 'ProviderReobservationFailed' $plan.Mode $plan $history.ToArray() }
    $freshDecision = Get-ForjaPublicationMode -Request $Request -Observation $fresh
    if ($freshDecision.Outcome -ne 'SUCCEEDED_VERIFIED' -or $freshDecision.Plan.TargetDigest -cne $plan.TargetDigest) { return New-ForjaPublicationResult $(if ($freshDecision.Outcome -eq 'REFUSED') { 'REFUSED' } else { 'BLOCKED' }) 'ProviderStateChangedBeforeEffect' $plan.Mode $plan $history.ToArray() }
    $history.Add([pscustomobject]@{ Stage = 'BeforeFirstEffect'; Observation = $fresh })
    if ($plan.Mode -ceq 'Initial') {
        try { $refResult = & $Adapter.CreateRef $Request $plan }
        catch { $refResult = [pscustomobject]@{ Status = 'Unknown' } }
        $history.Add([pscustomobject]@{ Stage = 'CreateRef'; Result = $refResult })
        if ($null -eq $refResult -or $refResult.Status -cne 'Succeeded') {
            if ($null -ne $refResult -and $refResult.Status -ceq 'FailedWithoutEffect') {
                $reconciled = Resolve-ForjaPublicationAttempt -Request $Request -PriorHistory $history.ToArray() -Adapter $Adapter
                if ($reconciled.Outcome -ceq 'FAILED') { return New-ForjaPublicationResult 'FAILED' 'RefCreationFailedWithoutEffect' $plan.Mode $plan $reconciled.History }
                if ($reconciled.Outcome -ceq 'PARTIAL') { return New-ForjaPublicationResult 'PARTIAL' 'RefEffectObservedAfterFailure' $plan.Mode $plan $reconciled.History }
            }
            return New-ForjaPublicationResult 'UNKNOWN' 'RefCreationUnverified' $plan.Mode $plan $history.ToArray()
        }
        try { $afterRef = & $Adapter.Observe $Request }
        catch { return New-ForjaPublicationResult 'UNKNOWN' 'RefPostconditionUnavailable' $plan.Mode $plan $history.ToArray() }
        $history.Add([pscustomobject]@{ Stage = 'AfterRef'; Observation = $afterRef })
        $afterRefDecision = Get-ForjaPublicationMode -Request $Request -Observation $afterRef
        if ($afterRefDecision.Outcome -ne 'SUCCEEDED_VERIFIED' -or $afterRefDecision.Mode -cne 'PrOnly') { return New-ForjaPublicationResult 'UNKNOWN' 'RefPostconditionUnexpected' $plan.Mode $plan $history.ToArray() }
    }
    # A PR-only continuation also arrives here. The exact branch and authoritative
    # PR absence are re-observed, including pending-request state, before creation.
    $local = Test-ForjaPublicationLocal -Request $Request
    if ($local.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult 'PARTIAL' 'LocalIdentityChangedAfterEffect' $plan.Mode $plan $history.ToArray() }
    $applicability = Test-ForjaEvidenceApplicability -Evidence $Evidence -CurrentSubject $CurrentValidationSubject -CurrentEnvironment $CurrentEnvironment -MaximumAge $MaximumEvidenceAge
    if (-not $applicability.Applicable) { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { 'BLOCKED' }) 'EvidenceBecameStale' $plan.Mode $plan $history.ToArray() }
    $authority = Test-ForjaPublicationAuthorization -Authorization $Authorization -Plan $plan
    if ($authority.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { $authority.Outcome }) 'AuthorizationChangedBeforePr' $plan.Mode $plan $history.ToArray() }
    try { $beforePr = & $Adapter.Observe $Request }
    catch { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'UNKNOWN' } else { 'BLOCKED' }) 'PrPreconditionUnavailable' $plan.Mode $plan $history.ToArray() }
    $beforePrDecision = Get-ForjaPublicationMode -Request $Request -Observation $beforePr
    if ($beforePrDecision.Outcome -ne 'SUCCEEDED_VERIFIED' -or $beforePrDecision.Mode -cne 'PrOnly') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { 'REFUSED' }) 'PrPreconditionChanged' $plan.Mode $plan $history.ToArray() }
    $history.Add([pscustomobject]@{ Stage = 'BeforePr'; Observation = $beforePr })
    try { $prResult = & $Adapter.CreatePr $Request $plan }
    catch { $prResult = [pscustomobject]@{ Status = 'Unknown' } }
    $history.Add([pscustomobject]@{ Stage = 'CreatePr'; Result = $prResult })
    if ($null -eq $prResult -or $prResult.Status -cne 'Succeeded') {
        if ($null -ne $prResult -and $prResult.Status -ceq 'FailedWithoutEffect') {
            $reconciled = Resolve-ForjaPublicationAttempt -Request $Request -PriorHistory $history.ToArray() -Adapter $Adapter
            if ($reconciled.Outcome -ceq 'PARTIAL') { return New-ForjaPublicationResult $(if ($plan.Mode -ceq 'Initial') { 'PARTIAL' } else { 'FAILED' }) 'PrCreationFailedWithoutEffect' $plan.Mode $plan $reconciled.History }
            if ($reconciled.Outcome -ceq 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'MatchingPublicationReconciled' $plan.Mode $plan $reconciled.History }
        }
        return New-ForjaPublicationResult 'UNKNOWN' 'PrCreationUnverified' $plan.Mode $plan $history.ToArray()
    }
    try { $afterPr = & $Adapter.Observe $Request }
    catch { return New-ForjaPublicationResult 'UNKNOWN' 'PrPostconditionUnavailable' $plan.Mode $plan $history.ToArray() }
    $history.Add([pscustomobject]@{ Stage = 'AfterPr'; Observation = $afterPr })
    $post = Get-ForjaPublicationMode -Request $Request -Observation $afterPr
    if ($post.Outcome -ne 'SUCCEEDED_VERIFIED' -or $post.Mode -cne 'AlreadyPublished') { return New-ForjaPublicationResult 'UNKNOWN' 'PublicationPostconditionUnexpected' $plan.Mode $plan $history.ToArray() }
    return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'PublicationVerified' $plan.Mode $plan $history.ToArray()
}

function Resolve-ForjaPublicationAttempt {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Request, [Parameter(Mandatory)][object[]]$PriorHistory, [Parameter(Mandatory)][System.Collections.IDictionary]$Adapter)
    if ($PriorHistory.Count -eq 0) { return New-ForjaPublicationResult 'BLOCKED' 'PriorAttemptEvidenceRequired' }
    if (-not $Adapter.Contains('Observe') -or $Adapter.Observe -isnot [scriptblock]) { return New-ForjaPublicationResult 'BLOCKED' 'ProviderObserverUnavailable' '' $null $PriorHistory }
    try { $observation = & $Adapter.Observe $Request }
    catch { return New-ForjaPublicationResult 'UNKNOWN' 'ReconciliationObservationUnavailable' '' $null $PriorHistory }
    $history = @($PriorHistory) + @([pscustomobject]@{ Stage = 'Reconciliation'; Observation = $observation })
    $mode = Get-ForjaPublicationMode -Request $Request -Observation $observation
    if ($mode.Outcome -ne 'SUCCEEDED_VERIFIED') { return New-ForjaPublicationResult 'UNKNOWN' 'ReconciliationInconclusive' '' $null $history }
    switch ($mode.Mode) {
        'AlreadyPublished' { return New-ForjaPublicationResult 'SUCCEEDED_VERIFIED' 'MatchingPublicationReconciled' $mode.Mode $mode.Plan $history }
        'PrOnly' { return New-ForjaPublicationResult 'PARTIAL' 'RemoteCandidateWithoutPr' $mode.Mode $mode.Plan $history }
        'Initial' { return New-ForjaPublicationResult 'FAILED' 'NoPublicationEffectObserved' $mode.Mode $mode.Plan $history }
        default { return New-ForjaPublicationResult 'UNKNOWN' 'UnexpectedReconciliationMode' $mode.Mode $mode.Plan $history }
    }
}

Export-ModuleMember -Function Get-ForjaPublicationMode, Test-ForjaPublicationAuthorization, Invoke-ForjaPublication, Resolve-ForjaPublicationAttempt
