Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'Forja.Evidence.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.Configuration\Forja.Configuration.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.Configuration\Forja.Plan.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.Configuration\Forja.Execution.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.Configuration\Forja.Trust.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.GitIdentity\Forja.GitIdentity.psm1')

function Get-ForjaValidationProperty {
    param([Parameter(Mandatory)]$Object, [Parameter(Mandatory)][string]$Name)

    if ($Object -is [System.Collections.IDictionary]) { return $Object[$Name] }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-ForjaValidationPropertyNames {
    param([Parameter(Mandatory)]$Object)

    if ($Object -is [System.Collections.IDictionary]) { return @($Object.Keys | ForEach-Object { [string]$_ }) }
    return @($Object.PSObject.Properties.Name)
}

function Test-ForjaValidationHasProperty {
    param([Parameter(Mandatory)]$Object, [Parameter(Mandatory)][string]$Name)

    return ((Get-ForjaValidationPropertyNames -Object $Object) -ccontains $Name)
}

function New-ForjaValidationSubjectResult {
    param([bool]$Valid, [string]$Reason, [string[]]$Errors = @())

    [pscustomobject]@{ IsValid = $Valid; Valid = $Valid; Reason = $Reason; Errors = @($Errors) }
}

function Test-ForjaValidationSha256 {
    param($Value)

    return ($Value -is [string] -and $Value -cmatch '\A[0-9a-f]{64}\z')
}

function Test-ForjaValidationSubject {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Subject)

    $errors = [System.Collections.Generic.List[string]]::new()
    if ($Subject -isnot [System.Collections.IDictionary] -and $Subject -isnot [pscustomobject]) { return New-ForjaValidationSubjectResult $false 'MalformedExpectedSubject' @('ExpectedSubject must be an object.') }
    $allowed = @('RepositoryRoot', 'CommonGitDirectory', 'WorktreePath', 'BranchRef', 'CandidateCommit', 'CommitTree', 'TaskId', 'Owner', 'ScopeRevision', 'ConfigurationDigest', 'PlanDigest', 'Category', 'RequiredChecks', 'AuthorizationReference', 'Dependencies', 'Environment')
    foreach ($name in Get-ForjaValidationPropertyNames $Subject) { if ($allowed -cnotcontains $name) { $errors.Add("Unexpected expected-subject field: $name") } }
    foreach ($name in @('RepositoryRoot', 'CommonGitDirectory', 'WorktreePath', 'BranchRef', 'CandidateCommit', 'CommitTree', 'TaskId', 'Owner', 'ScopeRevision', 'ConfigurationDigest', 'PlanDigest', 'Category', 'RequiredChecks', 'AuthorizationReference')) {
        if (-not (Test-ForjaValidationHasProperty -Object $Subject -Name $name)) { $errors.Add("Missing expected-subject field: $name") }
    }
    foreach ($name in @('RepositoryRoot', 'CommonGitDirectory', 'WorktreePath', 'BranchRef', 'TaskId', 'Owner', 'ScopeRevision')) {
        $value = Get-ForjaValidationProperty $Subject $name
        if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value) -or $value.Contains([char]0)) { $errors.Add("Expected a non-empty string at $name") }
    }
    if ((Get-ForjaValidationProperty $Subject 'BranchRef') -notmatch '\Arefs/heads/.+\z') { $errors.Add('BranchRef must be a full refs/heads reference.') }
    foreach ($name in @('CandidateCommit', 'CommitTree')) {
        $value = Get-ForjaValidationProperty $Subject $name
        if ($value -isnot [string] -or $value -notmatch '\A[0-9a-fA-F]{40}\z') { $errors.Add("$name must be a full SHA-1 commit/tree identifier.") }
    }
    foreach ($name in @('ConfigurationDigest', 'PlanDigest')) { if (-not (Test-ForjaValidationSha256 (Get-ForjaValidationProperty $Subject $name))) { $errors.Add("$name must be a lowercase SHA-256 digest.") } }
    if ((Get-ForjaValidationProperty $Subject 'Category') -notin @('Code', 'Docs')) { $errors.Add('Category must be Code or Docs.') }
    $checks = @(Get-ForjaValidationProperty $Subject 'RequiredChecks')
    if ($checks -isnot [System.Array] -or $checks.Count -eq 0) { $errors.Add('RequiredChecks must be a nonempty array.') }
    else {
        $ids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        for ($i = 0; $i -lt $checks.Count; $i++) {
            $check = $checks[$i]
            if ($check -isnot [System.Collections.IDictionary] -and $check -isnot [pscustomobject]) { $errors.Add("RequiredChecks[$i] must be an object."); continue }
            foreach ($name in @('Id', 'Order', 'SuccessCondition')) { if (-not (Test-ForjaValidationHasProperty $check $name) -and -not (Test-ForjaValidationHasProperty $check ($name.ToLowerInvariant()))) { $errors.Add("RequiredChecks[$i] is missing $name") } }
            $id = if (Test-ForjaValidationHasProperty $check 'Id') { Get-ForjaValidationProperty $check 'Id' } else { Get-ForjaValidationProperty $check 'id' }
            $order = if (Test-ForjaValidationHasProperty $check 'Order') { Get-ForjaValidationProperty $check 'Order' } else { Get-ForjaValidationProperty $check 'order' }
            $condition = if (Test-ForjaValidationHasProperty $check 'SuccessCondition') { Get-ForjaValidationProperty $check 'SuccessCondition' } else { Get-ForjaValidationProperty $check 'successCondition' }
            if ($id -isnot [string] -or [string]::IsNullOrWhiteSpace($id) -or -not $ids.Add($id)) { $errors.Add("RequiredChecks[$i] has an invalid or duplicate Id") }
            if (($order -isnot [int] -and $order -isnot [long]) -or $order -ne $i) { $errors.Add("RequiredChecks[$i] has an invalid Order") }
            if ($condition -isnot [string] -or [string]::IsNullOrWhiteSpace($condition)) { $errors.Add("RequiredChecks[$i] has an invalid SuccessCondition") }
        }
    }
    $auth = Get-ForjaValidationProperty $Subject 'AuthorizationReference'
    if ($auth -isnot [System.Collections.IDictionary] -and $auth -isnot [pscustomobject]) { $errors.Add('AuthorizationReference must be an object.') }
    elseif ($(Test-ForjaValidationHasProperty $auth 'AuthorizationId') -or $(Test-ForjaValidationHasProperty $auth 'authorizationId')) {
        $authId = if (Test-ForjaValidationHasProperty $auth 'AuthorizationId') { Get-ForjaValidationProperty $auth 'AuthorizationId' } else { Get-ForjaValidationProperty $auth 'authorizationId' }
        if ($null -ne $authId) { $guid = [guid]::Empty; if ($authId -isnot [string] -or -not [guid]::TryParse($authId, [ref]$guid)) { $errors.Add('AuthorizationReference.AuthorizationId must be a GUID or null.') } }
    }
    $reason = if ($errors.Count -eq 0) { 'ExpectedSubjectValid' } else { 'MalformedExpectedSubject' }
    return New-ForjaValidationSubjectResult ($errors.Count -eq 0) $reason $errors.ToArray()
}

function New-ForjaValidationTimestamp {
    return ([datetimeoffset]::UtcNow.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture))
}

function Get-ForjaValidationEnvironment {
    $pwsh = Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $git) { throw [System.InvalidOperationException]::new('Git executable is unavailable.') }
    $gitPath = [System.IO.Path]::GetFullPath($git.Source)
    $gitVersion = (& $gitPath --version 2>$null | Out-String).Trim()
    if ([string]::IsNullOrWhiteSpace($gitVersion)) { throw [System.InvalidOperationException]::new('Git version observation is unavailable.') }
    [ordered]@{
        powershellVersion = $PSVersionTable.PSVersion.ToString()
        osDescription = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
        gitPath = $gitPath
        gitSha256 = Get-ForjaSha256 -Path $gitPath
        gitVersion = $gitVersion
    }
}

function Get-ForjaValidationDependencies {
    param([Parameter(Mandatory)]$Subject)

    $dependencies = @()
    if (Test-ForjaValidationHasProperty $Subject 'Dependencies') { $dependencies = @(Get-ForjaValidationProperty $Subject 'Dependencies') }
    $observed = [System.Collections.Generic.List[object]]::new()
    foreach ($dependency in $dependencies) {
        if ($dependency -isnot [System.Collections.IDictionary] -and $dependency -isnot [pscustomobject]) { throw [System.InvalidDataException]::new('Supported dependency entries must be objects.') }
        $path = Get-ForjaValidationProperty $dependency 'Path'
        $expectedDigest = Get-ForjaValidationProperty $dependency 'Sha256'
        $kind = Get-ForjaValidationProperty $dependency 'Kind'
        if ($path -isnot [string] -or -not [System.IO.Path]::IsPathFullyQualified($path) -or $expectedDigest -notmatch '\A[0-9a-f]{64}\z' -or $kind -notin @('RepositoryFile', 'ExternalFile')) { throw [System.InvalidDataException]::new('Supported dependencies require an absolute path, lowercase SHA-256 digest, and RepositoryFile or ExternalFile kind.') }
        $resolved = [System.IO.Path]::GetFullPath($path)
        if (-not (Test-Path -LiteralPath $resolved -PathType Leaf)) { throw [System.IO.FileNotFoundException]::new("Supported dependency is unavailable: $resolved") }
        $observed.Add([ordered]@{ path = $resolved; sha256 = Get-ForjaSha256 -Path $resolved; kind = $kind })
    }
    return @($observed)
}

function Get-ForjaValidationObservationSummary {
    param(
        [Parameter(Mandatory)]$Subject,
        [Parameter(Mandatory)][string]$Status,
        [Parameter(Mandatory)][string]$Reason,
        [Parameter(Mandatory)][string]$ConfigurationDigest,
        [Parameter(Mandatory)][string]$PlanDigest,
        [Parameter(Mandatory)][string]$DependencyDigest,
        [Parameter(Mandatory)]$Repository,
        [Parameter(Mandatory)]$Worktree,
        [Parameter(Mandatory)]$Candidate
    )

    $repositorySummary = [ordered]@{
        status = if ($Repository.PSObject.Properties['Status']) { $Repository.Status } else { $Repository.Outcome }
        repositoryRoot = if ($Repository.RepositoryRoot) { $Repository.RepositoryRoot } else { $Subject.RepositoryRoot }
        commonGitDirectory = if ($Repository.GitCommonDirectory) { $Repository.GitCommonDirectory } else { $Subject.CommonGitDirectory }
        objectFormat = if ($Repository.ObjectFormat) { $Repository.ObjectFormat } else { 'sha1' }
    }
    $worktreeSummary = [ordered]@{
        status = if ($Worktree.PSObject.Properties['Status']) { $Worktree.Status } else { $Worktree.Outcome }
        identityMatches = [bool]($Worktree.IdentityMatches)
        branchRef = if ($Worktree.ActualBranch) { [string]$Worktree.ActualBranch } else { [string]$Subject.BranchRef }
        head = if ($Worktree.ActualHead) { [string]$Worktree.ActualHead } else { [string]$Subject.CandidateCommit }
        fileSafety = if ($Worktree.FileSafety) { $Worktree.FileSafety } else { 'Unavailable' }
        trackedCount = @($Worktree.TrackedChanges).Count
        untrackedCount = @($Worktree.UntrackedFiles).Count
        ignoredCount = @($Worktree.IgnoredFiles).Count
        indexFlagCount = @($Worktree.IndexFlags).Count
    }
    $candidateSummary = [ordered]@{
        status = if ($Candidate.PSObject.Properties['Status']) { $Candidate.Status } else { $Candidate.Outcome }
        commit = if ($Candidate.Commit) { $Candidate.Commit } else { $Subject.CandidateCommit }
        tree = if ($Candidate.Tree) { $Candidate.Tree } else { $Subject.CommitTree }
        isCommit = [bool]($Candidate.IsCommit)
    }
    $base = [ordered]@{
        status = $Status
        reason = $Reason
        observedAtUtc = New-ForjaValidationTimestamp
        subjectDigest = $null
        repository = $repositorySummary
        worktree = $worktreeSummary
        candidate = $candidateSummary
        configurationDigest = $ConfigurationDigest
        planDigest = $PlanDigest
        dependencyDigest = $DependencyDigest
    }
    $base.subjectDigest = Get-ForjaObjectIdentity -InputObject $base
    $base.Diagnostic = $null
    return $base
}

function Get-ForjaValidationSubjectObservation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Subject,
        [Parameter(Mandatory)][string]$ConfigurationPath,
        [Parameter(Mandatory)]$ExpectedPlan
    )

    $emptyDependencyDigest = Get-ForjaObjectIdentity -InputObject @()
    $repository = [pscustomobject]@{ Status = 'Unavailable'; RepositoryRoot = $Subject.RepositoryRoot; GitCommonDirectory = $Subject.CommonGitDirectory; ObjectFormat = 'sha1' }
    $worktree = [pscustomobject]@{ Status = 'Unavailable'; IdentityMatches = $false; ActualBranch = $Subject.BranchRef; ActualHead = $Subject.CandidateCommit; FileSafety = 'Unavailable'; TrackedChanges = @(); UntrackedFiles = @(); IgnoredFiles = @(); IndexFlags = @() }
    $candidate = [pscustomobject]@{ Status = 'Unavailable'; Commit = $Subject.CandidateCommit; Tree = $Subject.CommitTree; IsCommit = $false }
    try {
        $repository = Get-ForjaRepositoryIdentity -RepositoryPath $Subject.RepositoryRoot
        if ($repository.Outcome -ne 'SUCCEEDED_VERIFIED') { return Get-ForjaValidationObservationSummary $Subject 'Unavailable' 'RepositoryIdentityUnavailable' $Subject.ConfigurationDigest $Subject.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        if ($repository.RepositoryRoot -cne [System.IO.Path]::GetFullPath($Subject.RepositoryRoot) -or $repository.GitCommonDirectory -cne [System.IO.Path]::GetFullPath($Subject.CommonGitDirectory)) { return Get-ForjaValidationObservationSummary $Subject 'Refused' 'RepositoryIdentityMismatch' $Subject.ConfigurationDigest $Subject.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        $candidate = Get-ForjaGitCommitObservation -RepositoryPath $repository.RepositoryRoot -Commit $Subject.CandidateCommit
        if ($candidate.Outcome -ne 'SUCCEEDED_VERIFIED' -or -not $candidate.IsCommit) { return Get-ForjaValidationObservationSummary $Subject 'Unavailable' 'CandidateCommitUnavailable' $Subject.ConfigurationDigest $Subject.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        if ($candidate.Tree -cne $Subject.CommitTree) { return Get-ForjaValidationObservationSummary $Subject 'Changed' 'CandidateTreeMismatch' $Subject.ConfigurationDigest $Subject.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        $worktree = Get-ForjaWorktreeIdentity -RepositoryPath $repository.RepositoryRoot -ExpectedPath $Subject.WorktreePath -ExpectedBranch $Subject.BranchRef -ExpectedCommit $Subject.CandidateCommit -ExpectedGitCommonDirectory $Subject.CommonGitDirectory
        if ($worktree.Outcome -ne 'SUCCEEDED_VERIFIED') {
            $status = if ($worktree.Outcome -ceq 'REFUSED') { 'Refused' } else { 'Unavailable' }
            return Get-ForjaValidationObservationSummary $Subject $status $worktree.Reason $Subject.ConfigurationDigest $Subject.PlanDigest $emptyDependencyDigest $repository $worktree $candidate
        }
        if (-not $worktree.IsSafeFileObservation) { return Get-ForjaValidationObservationSummary $Subject 'Unavailable' 'DirtyOrAmbiguousWorktree' $Subject.ConfigurationDigest $Subject.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        $configuration = Import-ForjaConfiguration -Path $ConfigurationPath
        if ($configuration.ConfigurationDigest -cne $Subject.ConfigurationDigest) { return Get-ForjaValidationObservationSummary $Subject 'Changed' 'ConfigurationIdentityChanged' $configuration.ConfigurationDigest $Subject.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $configuration -RepositoryRoot $repository.RepositoryRoot -Category $Subject.Category
        if (@($plan.Commands).Count -eq 0) { return Get-ForjaValidationObservationSummary $Subject 'Unavailable' 'EmptyRequiredCheckSet' $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        if ($plan.PlanDigest -cne $Subject.PlanDigest -or @($plan.Commands).Count -ne @($Subject.RequiredChecks).Count) { return Get-ForjaValidationObservationSummary $Subject 'Changed' 'PlanIdentityChanged' $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        for ($i = 0; $i -lt $plan.Commands.Count; $i++) { if ($plan.Commands[$i].Id -cne $Subject.RequiredChecks[$i].Id) { return Get-ForjaValidationObservationSummary $Subject 'Changed' 'RequiredCheckInventoryChanged' $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate } }
        $currentPlan = Test-ForjaExecutionPlanCurrent -Plan $plan
        if (-not $currentPlan.IsCurrent) { return Get-ForjaValidationObservationSummary $Subject 'Changed' $currentPlan.Reason $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        $dependencies = @(Get-ForjaValidationDependencies -Subject $Subject)
        $dependencyDigest = Get-ForjaObjectIdentity -InputObject $dependencies
        $expectedDependencies = @()
        if (Test-ForjaValidationHasProperty $Subject 'Dependencies') { $expectedDependencies = @(Get-ForjaValidationProperty $Subject 'Dependencies' | ForEach-Object { [ordered]@{ path = [System.IO.Path]::GetFullPath((Get-ForjaValidationProperty $_ 'Path')); sha256 = (Get-ForjaValidationProperty $_ 'Sha256'); kind = (Get-ForjaValidationProperty $_ 'Kind') } }) }
        if ((Get-ForjaObjectIdentity -InputObject $expectedDependencies) -ne $dependencyDigest) { return Get-ForjaValidationObservationSummary $Subject 'Changed' 'SupportedDependencyIdentityChanged' $configuration.ConfigurationDigest $plan.PlanDigest $dependencyDigest $repository $worktree $candidate }
        return Get-ForjaValidationObservationSummary $Subject 'Current' 'ValidationSubjectCurrent' $configuration.ConfigurationDigest $plan.PlanDigest $dependencyDigest $repository $worktree $candidate
    }
    catch {
        return Get-ForjaValidationObservationSummary $Subject 'Unavailable' 'SubjectObservationUnavailable' $Subject.ConfigurationDigest $Subject.PlanDigest $emptyDependencyDigest $repository $worktree $candidate
    }
}

function ConvertTo-ForjaEvidenceObservation {
    param([Parameter(Mandatory)]$Observation)

    [ordered]@{
        status = $Observation.Status
        reason = $Observation.Reason
        observedAtUtc = $Observation.ObservedAtUtc
        subjectDigest = $Observation.SubjectDigest
        repository = $Observation.Repository
        worktree = $Observation.Worktree
        candidate = $Observation.Candidate
        configurationDigest = $Observation.ConfigurationDigest
        planDigest = $Observation.PlanDigest
        dependencyDigest = $Observation.DependencyDigest
    }
}

function ConvertTo-ForjaEvidenceSubject {
    param([Parameter(Mandatory)]$Subject, [Parameter(Mandatory)][string]$ConfigurationPath, [Parameter(Mandatory)]$Plan)

    $checks = @($(foreach ($check in @($Subject.RequiredChecks)) {
        [ordered]@{
            id = $check.Id
            order = [int]$check.Order
            successCondition = $check.SuccessCondition
            definitionDigest = Get-ForjaObjectIdentity -InputObject ([ordered]@{ id = $check.Id; order = [int]$check.Order; successCondition = $check.SuccessCondition })
        }
    }))
    $auth = $Subject.AuthorizationReference
    [ordered]@{
        repository = [ordered]@{ repositoryRoot = [System.IO.Path]::GetFullPath($Subject.RepositoryRoot); commonGitDirectory = [System.IO.Path]::GetFullPath($Subject.CommonGitDirectory); objectFormat = 'sha1'; observationSource = 'LocalGit' }
        worktree = [ordered]@{ path = [System.IO.Path]::GetFullPath($Subject.WorktreePath); branchRef = $Subject.BranchRef; registeredPath = [System.IO.Path]::GetFullPath($Subject.WorktreePath); actualPath = [System.IO.Path]::GetFullPath($Subject.WorktreePath); fileSafety = 'CleanIncludingIgnored' }
        task = [ordered]@{ id = $Subject.TaskId; owner = $Subject.Owner; scopeRevision = $Subject.ScopeRevision }
        candidate = [ordered]@{ commit = $Subject.CandidateCommit.ToLowerInvariant(); tree = $Subject.CommitTree.ToLowerInvariant() }
        configuration = [ordered]@{ path = [System.IO.Path]::GetFullPath($ConfigurationPath); digest = $Subject.ConfigurationDigest }
        plan = [ordered]@{ digest = $Plan.PlanDigest; identity = 'ForjaExecutionPlan/v1' }
        category = $Subject.Category
        requiredChecks = @($checks)
        authorizationReference = [ordered]@{ authorizationId = Get-ForjaValidationProperty $auth 'AuthorizationId'; action = Get-ForjaValidationProperty $auth 'Action'; planDigest = Get-ForjaValidationProperty $auth 'PlanDigest' }
    }
}

function New-ForjaSyntheticExecution {
    param([string]$Reason, [string]$Timestamp)

    [ordered]@{ processStarted = $false; executionStatus = 'NotStarted'; exitCode = $null; startedAtUtc = $Timestamp; endedAtUtc = $Timestamp; diagnosticReference = $Reason }
}

function Invoke-ForjaValidation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ConfigurationPath,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][ValidateSet('Code', 'Docs')][string]$Category,
        [Parameter(Mandatory)]$ExpectedSubject,
        $Authorization,
        [string]$EvidencePath
    )

    $startedAt = New-ForjaValidationTimestamp
    $subjectResult = Test-ForjaValidationSubject -Subject $ExpectedSubject
    if (-not $subjectResult.IsValid) { return [pscustomobject]@{ Outcome = 'REFUSED'; VerificationStatus = 'BLOCKED'; Reason = $subjectResult.Reason; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'NoEvidenceForMalformedSubject' }; DurableEvidence = $false; Errors = $subjectResult.Errors } }
    $subject = $ExpectedSubject
    $record = $null
    $plan = $null
    try {
        $record = Import-ForjaConfiguration -Path $ConfigurationPath
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $record -RepositoryRoot $RepositoryRoot -Category $Category
    }
    catch {
        return [pscustomobject]@{ Outcome = 'BLOCKED'; VerificationStatus = 'BLOCKED'; Reason = 'PlanUnavailable'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'NoEvidenceForUnavailablePlan' }; DurableEvidence = $false; Errors = @($_.Exception.Message) }
    }
    if (@($plan.Commands).Count -eq 0) { return [pscustomobject]@{ Outcome = 'BLOCKED'; VerificationStatus = 'BLOCKED'; Reason = 'EmptyRequiredCheckSet'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'EmptyRequiredCheckSet' }; DurableEvidence = $false; Errors = @('An empty required check set cannot produce PASS.') } }
    if ($record.ConfigurationDigest -cne $subject.ConfigurationDigest) { return [pscustomobject]@{ Outcome = 'REFUSED'; VerificationStatus = 'BLOCKED'; Reason = 'ConfigurationIdentityMismatch'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'SubjectMismatch' }; DurableEvidence = $false; Errors = @('Expected configuration digest differs from the observed configuration.') } }
    if ($plan.PlanDigest -cne $subject.PlanDigest -or $plan.Category -cne $Category -or @($plan.Commands).Count -ne @($subject.RequiredChecks).Count) { return [pscustomobject]@{ Outcome = 'REFUSED'; VerificationStatus = 'BLOCKED'; Reason = 'PlanIdentityMismatch'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'SubjectMismatch' }; DurableEvidence = $false; Errors = @('Expected plan identity or required check inventory differs.') } }
    $environment = $null
    try { $environment = Get-ForjaValidationEnvironment } catch { return [pscustomobject]@{ Outcome = 'BLOCKED'; VerificationStatus = 'BLOCKED'; Reason = 'EnvironmentUnavailable'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'NoEvidenceForUnavailableEnvironment' }; DurableEvidence = $false; Errors = @($_.Exception.Message) } }
    $subjectEvidence = ConvertTo-ForjaEvidenceSubject -Subject $subject -ConfigurationPath $ConfigurationPath -Plan $plan
    $initialObservation = Get-ForjaValidationSubjectObservation -Subject $subject -ConfigurationPath $ConfigurationPath -ExpectedPlan $plan
    $authorizationResult = Test-ForjaPlanAuthorization -Authorization $Authorization -Plan $plan
    $boundaryEvents = [System.Collections.Generic.List[object]]::new()
    $observer = {
        param($Event)
        $observation = Get-ForjaValidationSubjectObservation -Subject $subject -ConfigurationPath $ConfigurationPath -ExpectedPlan $plan
        $boundaryEvents.Add([pscustomobject]@{ Phase = $Event.Phase; Index = $Event.Index; CheckId = $Event.Command.Id; Observation = $observation })
        return $observation
    }.GetNewClosure()
    $execution = $null
    if ($initialObservation.Status -ceq 'Current' -and $authorizationResult.Permitted) {
        $execution = Invoke-ForjaAuthorizedPlan -ConfigurationPath $ConfigurationPath -RepositoryRoot $RepositoryRoot -Category $Category -Authorization $Authorization -BoundaryObserver $observer
    }
    else {
        $execution = [pscustomobject]@{ Outcome = if ($authorizationResult.Outcome) { $authorizationResult.Outcome } elseif ($initialObservation.Status -ceq 'Refused') { 'REFUSED' } else { 'BLOCKED' }; Reason = if (-not $authorizationResult.Permitted) { $authorizationResult.Reason } else { $initialObservation.Reason }; CommandResults = @() }
    }
    $endedAt = New-ForjaValidationTimestamp
    $fallbackObservation = $initialObservation
    if ($boundaryEvents.Count -gt 0) { $fallbackObservation = $boundaryEvents[$boundaryEvents.Count - 1].Observation }
    $checks = [System.Collections.Generic.List[object]]::new()
    $diagnostics = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $subject.RequiredChecks.Count; $i++) {
        $expectedCheck = $subject.RequiredChecks[$i]
        $commandResult = if ($i -lt @($execution.CommandResults).Count) { $execution.CommandResults[$i] } else { $null }
        $preEvent = @($boundaryEvents | Where-Object { $_.Index -eq $i -and $_.Phase -ceq 'Pre' }) | Select-Object -Last 1
        $postEvent = @($boundaryEvents | Where-Object { $_.Index -eq $i -and $_.Phase -ceq 'Post' }) | Select-Object -Last 1
        $preObservation = if ($null -ne $preEvent) { $preEvent.Observation } else { $fallbackObservation }
        $postObservation = if ($null -ne $postEvent) { $postEvent.Observation } elseif ($null -ne $preEvent) { $preEvent.Observation } else { $fallbackObservation }
        $timestamp = if ($null -ne $commandResult -and $commandResult.StartedAtUtc) { $commandResult.StartedAtUtc.ToString('o') } else { $startedAt }
        $endedTimestamp = if ($null -ne $commandResult -and $commandResult.EndedAtUtc) { $commandResult.EndedAtUtc.ToString('o') } else { $endedAt }
        $outcome = 'NOT RUN'
        $reason = if ($null -eq $commandResult) { [string]$execution.Reason } else { 'ProcessDidNotStart' }
        if ($null -ne $commandResult) {
            if ($commandResult.ExecutionStatus -ceq 'Exited' -and $commandResult.ProcessStarted -and $commandResult.ExitCode -eq 0) { $outcome = 'PASS'; $reason = 'ExitCodeZero' }
            elseif ($commandResult.ExecutionStatus -ceq 'Exited' -and $commandResult.ProcessStarted) { $outcome = 'FAIL'; $reason = 'ExitCodeNonZero' }
            elseif ($commandResult.ExecutionStatus -ceq 'UncertainAfterStart') { $reason = 'InterruptedOrUncertainProcessOutcome' }
            else { $reason = 'ProcessNotStarted' }
            if ($commandResult.Diagnostic) { $diagnostics.Add([ordered]@{ reference = "check-$i"; text = [string]$commandResult.Diagnostic; sensitivity = 'LocalSensitive' }) }
            if ($commandResult.StdOut) { $diagnostics.Add([ordered]@{ reference = "check-$i-stdout"; text = [string]$commandResult.StdOut; sensitivity = 'LocalSensitive' }) }
            if ($commandResult.StdErr) { $diagnostics.Add([ordered]@{ reference = "check-$i-stderr"; text = [string]$commandResult.StdErr; sensitivity = 'LocalSensitive' }) }
        }
        $checks.Add([ordered]@{ id = $expectedCheck.Id; order = [int]$expectedCheck.Order; successCondition = $expectedCheck.SuccessCondition; outcome = $outcome; reason = $reason; preObservation = ConvertTo-ForjaEvidenceObservation $preObservation; execution = if ($null -ne $commandResult) { [ordered]@{ processStarted = [bool]$commandResult.ProcessStarted; executionStatus = $commandResult.ExecutionStatus; exitCode = $commandResult.ExitCode; startedAtUtc = $timestamp; endedAtUtc = $endedTimestamp; diagnosticReference = if ($commandResult.Diagnostic) { "check-$i" } else { $null } } } else { New-ForjaSyntheticExecution -Reason $reason -Timestamp $timestamp }; postObservation = ConvertTo-ForjaEvidenceObservation $postObservation })
    }
    $hasMutationOrUncertainty = @($boundaryEvents | Where-Object { $_.Observation.Status -cne 'Current' }).Count -gt 0 -or $execution.Outcome -in @('PARTIAL', 'UNKNOWN')
    $hasFailure = @($checks | Where-Object { $_.outcome -ceq 'FAIL' }).Count -gt 0
    $allPass = $checks.Count -gt 0 -and @($checks | Where-Object { $_.outcome -ne 'PASS' }).Count -eq 0
    $verification = if (-not $hasMutationOrUncertainty -and $execution.Outcome -ceq 'SUCCEEDED_VERIFIED' -and $allPass) { 'PASS' } elseif (-not $hasMutationOrUncertainty -and $hasFailure) { 'FAIL' } else { 'BLOCKED' }
    $validity = if ($hasMutationOrUncertainty) { 'STALE' } elseif ($verification -eq 'BLOCKED') { 'INCOMPLETE' } else { 'CURRENT' }
    $aggregate = [ordered]@{ verification = $verification; operationOutcome = $execution.Outcome; evidenceValidity = $validity; applicable = ($validity -eq 'CURRENT'); reason = if ($verification -eq 'PASS') { 'AllRequiredChecksPassedAgainstCurrentSubject' } elseif ($hasFailure) { 'RequiredCheckFailed' } elseif ($hasMutationOrUncertainty) { 'SubjectChangedOrExecutionUncertain' } else { [string]$execution.Reason } }
    $evidence = New-ForjaEvidence -ValidationSubject $subjectEvidence -Environment $environment -Timestamps ([ordered]@{ startedAtUtc = $startedAt; endedAtUtc = $endedAt }) -Checks $checks.ToArray() -Aggregate $aggregate -Diagnostics $diagnostics.ToArray() -Limitations @('Observations are point-in-time and do not provide continuous mutation monitoring.', 'Child processes, network state, generated artifacts, and arbitrary interpreter dependencies are outside the supported dependency boundary.') -UnavailableDependencies @()
    $persistence = [pscustomobject]@{ Persisted = $false; Reason = 'NotRequested'; Path = $null }
    if (-not [string]::IsNullOrWhiteSpace($EvidencePath)) { $persistence = Save-ForjaEvidence -Evidence $evidence -Path $EvidencePath }
    [pscustomobject]@{ Outcome = $execution.Outcome; VerificationStatus = $verification; Reason = $aggregate.reason; Evidence = $evidence; EvidenceDigest = $evidence.integrity.evidenceDigest; Persistence = $persistence; DurableEvidence = [bool]$persistence.Persisted; Errors = @() }
}

function Get-ForjaValidationResultShareableSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Result)

    if ($null -eq $Result.Evidence) { return [pscustomobject]@{ Disclosure = 'ShareableSummary'; Outcome = $Result.Outcome; VerificationStatus = $Result.VerificationStatus; Reason = $Result.Reason; DurableEvidence = $false } }
    $summary = Get-ForjaEvidenceShareableSummary -Evidence $Result.Evidence
    [pscustomobject]@{ Disclosure = 'ShareableSummary'; Outcome = $Result.Outcome; VerificationStatus = $Result.VerificationStatus; Reason = $Result.Reason; DurableEvidence = $Result.DurableEvidence; Evidence = $summary }
}

Export-ModuleMember -Function Test-ForjaValidationSubject, Get-ForjaValidationSubjectObservation, Invoke-ForjaValidation, Get-ForjaValidationResultShareableSummary
