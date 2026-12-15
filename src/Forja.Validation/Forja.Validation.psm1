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

function Test-ForjaValidationGuid {
    param($Value)

    return ($Value -is [string] -and $Value -cmatch '\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z')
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
            if ($condition -isnot [string] -or $condition -cne 'exitCode == 0') { $errors.Add("RequiredChecks[$i] has an unsupported SuccessCondition") }
        }
    }
    $auth = Get-ForjaValidationProperty $Subject 'AuthorizationReference'
    if ($auth -isnot [System.Collections.IDictionary] -and $auth -isnot [pscustomobject]) { $errors.Add('AuthorizationReference must be an object.') }
    elseif ($(Test-ForjaValidationHasProperty $auth 'AuthorizationId') -or $(Test-ForjaValidationHasProperty $auth 'authorizationId')) {
        $authId = if (Test-ForjaValidationHasProperty $auth 'AuthorizationId') { Get-ForjaValidationProperty $auth 'AuthorizationId' } else { Get-ForjaValidationProperty $auth 'authorizationId' }
        if ($null -ne $authId -and -not (Test-ForjaValidationGuid $authId)) { $errors.Add('AuthorizationReference.AuthorizationId must be a hyphenated GUID or null.') }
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
    param([Parameter(Mandatory)]$Subject, [switch]$ExpectedOnly)

    $dependencies = @()
    if (-not (Test-ForjaValidationHasProperty $Subject 'Dependencies')) { throw [System.IO.InvalidDataException]::new('A complete explicit dependency inventory is required.') }
    $dependencies = @(Get-ForjaValidationProperty $Subject 'Dependencies')
    $observed = [System.Collections.Generic.List[object]]::new()
    $paths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($dependency in $dependencies) {
        if ($dependency -isnot [System.Collections.IDictionary] -and $dependency -isnot [pscustomobject]) { throw [System.IO.InvalidDataException]::new('Supported dependency entries must be objects.') }
        foreach ($field in @('Path','Sha256','Kind')) { if (-not (Test-ForjaValidationHasProperty $dependency $field)) { throw [System.IO.InvalidDataException]::new("Supported dependency is missing $field.") } }
        $path = Get-ForjaValidationProperty $dependency 'Path'
        $expectedDigest = Get-ForjaValidationProperty $dependency 'Sha256'
        $kind = Get-ForjaValidationProperty $dependency 'Kind'
        if ($path -isnot [string] -or [string]::IsNullOrWhiteSpace($path) -or $path.Contains([char]0) -or -not [System.IO.Path]::IsPathFullyQualified($path) -or $expectedDigest -isnot [string] -or $expectedDigest -notmatch '\A[0-9a-f]{64}\z' -or $kind -isnot [string] -or $kind -notin @('RepositoryFile', 'ExternalFile')) { throw [System.InvalidDataException]::new('Supported dependencies require an absolute path, lowercase SHA-256 digest, and RepositoryFile or ExternalFile kind.') }
        $resolved = [System.IO.Path]::GetFullPath($path)
        if (-not $paths.Add($resolved)) { throw [System.InvalidDataException]::new('Supported dependency paths must be unique.') }
        $contained = Test-ForjaValidationPathWithin -Path $resolved -Root $Subject.WorktreePath
        if (($kind -ceq 'RepositoryFile') -ne $contained) { throw [System.InvalidDataException]::new('Dependency kind does not match the selected task worktree containment.') }
        if (-not $ExpectedOnly -and -not (Test-Path -LiteralPath $resolved -PathType Leaf)) { throw [System.IO.FileNotFoundException]::new("Supported dependency is unavailable: $resolved") }
        $actualDigest = if ($ExpectedOnly) { $expectedDigest } else { Get-ForjaSha256 -Path $resolved }
        $observed.Add([ordered]@{ path = $resolved; sha256 = $actualDigest; kind = $kind })
    }
    return @($observed)
}

function Test-ForjaValidationPathWithin {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Root
    )

    $resolvedPath = [System.IO.Path]::GetFullPath($Path)
    $resolvedRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $comparison = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    if ($resolvedPath.Equals($resolvedRoot, $comparison)) { return $true }
    $prefix = $resolvedRoot + [System.IO.Path]::DirectorySeparatorChar
    return $resolvedPath.StartsWith($prefix, $comparison)
}

function Get-ForjaValidationUnsupportedCommandReason {
    param(
        [Parameter(Mandatory)]$Command,
        [Parameter(Mandatory)]$Subject
    )

    $executableName = [System.IO.Path]::GetFileNameWithoutExtension([string]$Command.ResolvedExecutable).ToLowerInvariant()
    if ($executableName -cne 'pwsh') { return 'UnsupportedValidationExecutable' }
    $arguments = @($Command.Arguments)
    $startupOptions = @('-NoLogo', '-NoProfile', '-NonInteractive')
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $index = 0
    while ($index -lt $arguments.Count -and $arguments[$index] -in $startupOptions) {
        if (-not $seen.Add([string]$arguments[$index])) { return 'DuplicateInterpreterStartupOption' }
        $index++
    }
    if ($index -ge $arguments.Count) { return 'UnsupportedInterpreterInput' }
    $mode = [string]$arguments[$index]
    if ($mode -in @('-EncodedCommand','-e','-EncodedArguments','-ea')) { return 'UnsupportedEncodedInterpreterInput' }
    if ($mode -in @('-Command','-c','--Command','-CommandWithArgs')) { return 'UnsupportedInterpreterCommandInput' }
    if ($mode -ceq '--version') {
        if ($index -ne $arguments.Count - 1) { return 'UnsupportedInterpreterInput' }
        return $null
    }
    if ($mode -notin @('-File','-f')) { return 'UnsupportedInterpreterInput' }
    if ($index + 1 -ge $arguments.Count) { return 'IncompleteInterpreterFileInput' }
    $inputPath = [string]$arguments[$index + 1]
    if (-not [System.IO.Path]::IsPathFullyQualified($inputPath)) { return 'RelativeInterpreterFileInput' }
    $inputPath = [System.IO.Path]::GetFullPath($inputPath)
    $comparison = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    $declared = @($Subject.Dependencies | Where-Object { [string]::Equals([System.IO.Path]::GetFullPath([string](Get-ForjaValidationProperty $_ 'Path')), $inputPath, $comparison) })
    if ($declared.Count -ne 1) { return 'UndeclaredInterpreterFileInput' }
    $expectedKind = if (Test-ForjaValidationPathWithin -Path $inputPath -Root $Subject.WorktreePath) { 'RepositoryFile' } else { 'ExternalFile' }
    if ((Get-ForjaValidationProperty $declared[0] 'Kind') -cne $expectedKind) { return 'DependencyKindMismatch' }
    return $null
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
        repositoryRoot = if ($Repository.RepositoryRoot) { $Repository.RepositoryRoot } else { '' }
        commonGitDirectory = if ($Repository.GitCommonDirectory) { $Repository.GitCommonDirectory } else { '' }
        objectFormat = if ($Repository.ObjectFormat) { $Repository.ObjectFormat } else { '' }
    }
    $worktreeSummary = [ordered]@{
        status = if ($Worktree.PSObject.Properties['Status']) { $Worktree.Status } else { $Worktree.Outcome }
        identityMatches = [bool]($Worktree.IdentityMatches)
        branchRef = if ($Worktree.ActualBranch) { [string]$Worktree.ActualBranch } else { '' }
        head = if ($Worktree.ActualHead) { [string]$Worktree.ActualHead } else { '' }
        fileSafety = if ($Worktree.FileSafety) { $Worktree.FileSafety } else { 'Unavailable' }
        trackedCount = @($Worktree.TrackedChanges).Count
        untrackedCount = @($Worktree.UntrackedFiles).Count
        ignoredCount = @($Worktree.IgnoredFiles).Count
        indexFlagCount = @($Worktree.IndexFlags).Count
    }
    $candidateSummary = [ordered]@{
        status = if ($Candidate.PSObject.Properties['Status']) { $Candidate.Status } else { $Candidate.Outcome }
        commit = if ($Candidate.Commit) { $Candidate.Commit } else { '' }
        tree = if ($Candidate.Tree) { $Candidate.Tree } else { '' }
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
    $repository = [pscustomobject]@{ Status = 'Unavailable'; RepositoryRoot = ''; GitCommonDirectory = ''; ObjectFormat = '' }
    $worktree = [pscustomobject]@{ Status = 'Unavailable'; IdentityMatches = $false; ActualBranch = ''; ActualHead = ''; FileSafety = 'Unavailable'; TrackedChanges = @(); UntrackedFiles = @(); IgnoredFiles = @(); IndexFlags = @() }
    $candidate = [pscustomobject]@{ Status = 'Unavailable'; Commit = ''; Tree = ''; IsCommit = $false }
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
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $configuration -RepositoryRoot $Subject.WorktreePath -Category $Subject.Category
        if (@($plan.Commands).Count -eq 0) { return Get-ForjaValidationObservationSummary $Subject 'Unavailable' 'EmptyRequiredCheckSet' $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        if ($plan.PlanDigest -cne $Subject.PlanDigest -or @($plan.Commands).Count -ne @($Subject.RequiredChecks).Count) { return Get-ForjaValidationObservationSummary $Subject 'Changed' 'PlanIdentityChanged' $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        for ($i = 0; $i -lt $plan.Commands.Count; $i++) { if ($plan.Commands[$i].Id -cne $Subject.RequiredChecks[$i].Id) { return Get-ForjaValidationObservationSummary $Subject 'Changed' 'RequiredCheckInventoryChanged' $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate } }
        $currentPlan = Test-ForjaExecutionPlanCurrent -Plan $plan
        if (-not $currentPlan.IsCurrent) { return Get-ForjaValidationObservationSummary $Subject 'Changed' $currentPlan.Reason $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        foreach ($command in $plan.Commands) {
            $unsupportedReason = Get-ForjaValidationUnsupportedCommandReason -Command $command -Subject $Subject
            if ($null -ne $unsupportedReason) { return Get-ForjaValidationObservationSummary $Subject 'Unavailable' $unsupportedReason $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        }
        try { $dependencies = @(Get-ForjaValidationDependencies -Subject $Subject) }
        catch [System.IO.FileNotFoundException] { return Get-ForjaValidationObservationSummary $Subject 'Unavailable' 'SupportedDependencyUnavailable' $configuration.ConfigurationDigest $plan.PlanDigest $emptyDependencyDigest $repository $worktree $candidate }
        $dependencyDigest = Get-ForjaObjectIdentity -InputObject $dependencies
        $expectedDependencies = @(Get-ForjaValidationDependencies -Subject $Subject -ExpectedOnly)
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
    $dependencies = @(Get-ForjaValidationDependencies -Subject $Subject -ExpectedOnly)
    [ordered]@{
        repository = [ordered]@{ repositoryRoot = [System.IO.Path]::GetFullPath($Subject.RepositoryRoot); commonGitDirectory = [System.IO.Path]::GetFullPath($Subject.CommonGitDirectory); objectFormat = 'sha1'; observationSource = 'LocalGit' }
        worktree = [ordered]@{ path = [System.IO.Path]::GetFullPath($Subject.WorktreePath); branchRef = $Subject.BranchRef; registeredPath = [System.IO.Path]::GetFullPath($Subject.WorktreePath); actualPath = [System.IO.Path]::GetFullPath($Subject.WorktreePath); fileSafety = 'CleanIncludingIgnored' }
        task = [ordered]@{ id = $Subject.TaskId; owner = $Subject.Owner; scopeRevision = $Subject.ScopeRevision }
        candidate = [ordered]@{ commit = $Subject.CandidateCommit.ToLowerInvariant(); tree = $Subject.CommitTree.ToLowerInvariant() }
        configuration = [ordered]@{ path = [System.IO.Path]::GetFullPath($ConfigurationPath); digest = $Subject.ConfigurationDigest }
        plan = [ordered]@{ digest = $Plan.PlanDigest; identity = 'ForjaExecutionPlan/v1' }
        dependencies = $dependencies
        category = $Subject.Category
        requiredChecks = @($checks)
        authorizationReference = [ordered]@{ authorizationId = Get-ForjaValidationProperty $auth 'AuthorizationId'; action = Get-ForjaValidationProperty $auth 'Action'; planDigest = Get-ForjaValidationProperty $auth 'PlanDigest' }
    }
}

function New-ForjaSyntheticExecution {
    param([string]$Reason, [string]$Timestamp)

    [ordered]@{ processStarted = $false; executionStatus = 'NotStarted'; exitCode = $null; startedAtUtc = $Timestamp; endedAtUtc = $Timestamp; diagnosticReference = $Reason }
}

function Set-ForjaValidationObservationStatus {
    param(
        [Parameter(Mandatory)]$Observation,
        [Parameter(Mandatory)][string]$Status,
        [Parameter(Mandatory)][string]$Reason
    )

    $Observation.Status = $Status
    $Observation.Reason = $Reason
    $digestContent = [ordered]@{
        status = $Observation.Status
        reason = $Observation.Reason
        observedAtUtc = $Observation.ObservedAtUtc
        subjectDigest = $null
        repository = $Observation.Repository
        worktree = $Observation.Worktree
        candidate = $Observation.Candidate
        configurationDigest = $Observation.ConfigurationDigest
        planDigest = $Observation.PlanDigest
        dependencyDigest = $Observation.DependencyDigest
    }
    $Observation.SubjectDigest = Get-ForjaObjectIdentity -InputObject $digestContent
    return $Observation
}

function Invoke-ForjaCandidateValidationExecution {
    param(
        [Parameter(Mandatory)][string]$ConfigurationPath,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][ValidateSet('Code', 'Docs')][string]$Category,
        $Authorization,
        [Parameter(Mandatory)][scriptblock]$CandidateSubjectGuard
    )

    $executionModule = Get-Module -Name Forja.Execution | Select-Object -First 1
    if ($null -eq $executionModule) {
        throw [System.InvalidOperationException]::new('The shared execution core is unavailable.')
    }
    return & $executionModule {
        param($innerConfigurationPath, $innerRepositoryRoot, $innerCategory, $innerAuthorization, $innerGuard)
        Invoke-ForjaCandidateValidationPlan -ConfigurationPath $innerConfigurationPath -RepositoryRoot $innerRepositoryRoot -Category $innerCategory -Authorization $innerAuthorization -CandidateSubjectGuard $innerGuard
    } $ConfigurationPath $RepositoryRoot $Category $Authorization $CandidateSubjectGuard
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
        if ([System.IO.Path]::GetFullPath($RepositoryRoot) -cne [System.IO.Path]::GetFullPath($subject.WorktreePath)) { throw [System.IO.InvalidDataException]::new('RepositoryRoot must identify the exact expected task worktree.') }
        $configFullPath = [System.IO.Path]::GetFullPath($ConfigurationPath)
        $worktreePrefix = [System.IO.Path]::GetFullPath($subject.WorktreePath).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
        if (-not (Test-Path -LiteralPath $configFullPath -PathType Leaf) -or -not $configFullPath.StartsWith($worktreePrefix,[System.StringComparison]::OrdinalIgnoreCase)) { throw [System.IO.InvalidDataException]::new('Configuration path must be a file inside the validation worktree.') }
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $record -RepositoryRoot $subject.WorktreePath -Category $Category
    }
    catch {
        return [pscustomobject]@{ Outcome = 'BLOCKED'; VerificationStatus = 'BLOCKED'; Reason = 'PlanUnavailable'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'NoEvidenceForUnavailablePlan' }; DurableEvidence = $false; Errors = @($_.Exception.Message) }
    }
    if (@($plan.Commands).Count -eq 0) { return [pscustomobject]@{ Outcome = 'BLOCKED'; VerificationStatus = 'BLOCKED'; Reason = 'EmptyRequiredCheckSet'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'EmptyRequiredCheckSet' }; DurableEvidence = $false; Errors = @('An empty required check set cannot produce PASS.') } }
    if ($record.ConfigurationDigest -cne $subject.ConfigurationDigest) { return [pscustomobject]@{ Outcome = 'REFUSED'; VerificationStatus = 'BLOCKED'; Reason = 'ConfigurationIdentityMismatch'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'SubjectMismatch' }; DurableEvidence = $false; Errors = @('Expected configuration digest differs from the observed configuration.') } }
    if ($plan.PlanDigest -cne $subject.PlanDigest -or $plan.Category -cne $Category -or @($plan.Commands).Count -ne @($subject.RequiredChecks).Count) { return [pscustomobject]@{ Outcome = 'REFUSED'; VerificationStatus = 'BLOCKED'; Reason = 'PlanIdentityMismatch'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'SubjectMismatch' }; DurableEvidence = $false; Errors = @('Expected plan identity or required check inventory differs.') } }
    $environment = $null
    try { $environment = Get-ForjaValidationEnvironment } catch { return [pscustomobject]@{ Outcome = 'BLOCKED'; VerificationStatus = 'BLOCKED'; Reason = 'EnvironmentUnavailable'; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'NoEvidenceForUnavailableEnvironment' }; DurableEvidence = $false; Errors = @($_.Exception.Message) } }
    $environmentDigest = Get-ForjaObjectIdentity -InputObject $environment
    $setObservationStatus = ${function:Set-ForjaValidationObservationStatus}.GetNewClosure()
    $getEnvironment = ${function:Get-ForjaValidationEnvironment}.GetNewClosure()
    $initialObservation = Get-ForjaValidationSubjectObservation -Subject $subject -ConfigurationPath $ConfigurationPath -ExpectedPlan $plan
    try { $subjectEvidence = ConvertTo-ForjaEvidenceSubject -Subject $subject -ConfigurationPath $ConfigurationPath -Plan $plan }
    catch { return [pscustomobject]@{ Outcome = 'BLOCKED'; VerificationStatus = 'BLOCKED'; Reason = $initialObservation.Reason; Evidence = $null; EvidenceDigest = $null; Persistence = [pscustomobject]@{ Persisted = $false; Reason = 'NoEvidenceForInvalidDependencyInventory' }; DurableEvidence = $false; Errors = @($_.Exception.Message) } }
    $authorizationResult = Test-ForjaPlanAuthorization -Authorization $Authorization -Plan $plan
    $authReference = $subject.AuthorizationReference
    if ($authorizationResult.Permitted) {
        $referenceId = Get-ForjaValidationProperty $authReference 'AuthorizationId'
        $referenceAction = Get-ForjaValidationProperty $authReference 'Action'
        $referencePlan = Get-ForjaValidationProperty $authReference 'PlanDigest'
        $grantId = Get-ForjaValidationProperty $Authorization 'AuthorizationId'
        if ($referenceId -isnot [string] -or $grantId -isnot [string] -or ([guid]$referenceId) -ne ([guid]$grantId) -or $referenceAction -cne 'ExecuteValidationPlan' -or $referencePlan -cne $plan.PlanDigest) {
            $authorizationResult = [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'AuthorizationReferenceMismatch'; AuthorizationId = $null }
        }
    }
    $boundaryEvents = [System.Collections.Generic.List[object]]::new()
    $subjectGuard = {
        param($Event)
        $observation = Get-ForjaValidationSubjectObservation -Subject $subject -ConfigurationPath $ConfigurationPath -ExpectedPlan $plan
        try {
            $currentEnvironment = & $getEnvironment
            if ((Get-ForjaObjectIdentity -InputObject $currentEnvironment) -ne $environmentDigest -and $observation.Status -ceq 'Current') {
                $observation = & $setObservationStatus -Observation $observation -Status 'Changed' -Reason 'EnvironmentIdentityChanged'
            }
        }
        catch {
            $observation = & $setObservationStatus -Observation $observation -Status 'Unavailable' -Reason 'EnvironmentUnavailable'
        }
        $boundaryEvents.Add([pscustomobject]@{ Phase = $Event.Phase; Index = $Event.Index; CheckId = $Event.CheckId; Observation = $observation })
        return $observation
    }.GetNewClosure()
    $execution = $null
    if ($initialObservation.Status -ceq 'Current' -and $authorizationResult.Permitted) {
        $execution = Invoke-ForjaCandidateValidationExecution -ConfigurationPath $ConfigurationPath -RepositoryRoot $subject.WorktreePath -Category $Category -Authorization $Authorization -CandidateSubjectGuard $subjectGuard
    }
    else {
        $execution = [pscustomobject]@{ Outcome = if ($authorizationResult.Outcome) { $authorizationResult.Outcome } elseif ($initialObservation.Status -ceq 'Refused') { 'REFUSED' } else { 'BLOCKED' }; Reason = if (-not $authorizationResult.Permitted) { $authorizationResult.Reason } else { $initialObservation.Reason }; CommandResults = @() }
    }
    $finalObservation = Get-ForjaValidationSubjectObservation -Subject $subject -ConfigurationPath $ConfigurationPath -ExpectedPlan $plan
    try {
        $finalEnvironment = Get-ForjaValidationEnvironment
        if ((Get-ForjaObjectIdentity -InputObject $finalEnvironment) -ne $environmentDigest -and $finalObservation.Status -ceq 'Current') {
            $finalObservation = Set-ForjaValidationObservationStatus -Observation $finalObservation -Status 'Changed' -Reason 'EnvironmentIdentityChanged'
        }
    }
    catch {
        $finalObservation = Set-ForjaValidationObservationStatus -Observation $finalObservation -Status 'Unavailable' -Reason 'EnvironmentUnavailable'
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
        $preObservation = if ($null -ne $preEvent) { $preEvent.Observation } else { $null }
        $postObservation = if ($null -ne $postEvent) { $postEvent.Observation } else { $null }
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
        $checks.Add([ordered]@{ id = $expectedCheck.Id; order = [int]$expectedCheck.Order; successCondition = $expectedCheck.SuccessCondition; outcome = $outcome; reason = $reason; preObservation = if ($null -ne $preObservation) { ConvertTo-ForjaEvidenceObservation $preObservation } else { $null }; execution = if ($null -ne $commandResult) { [ordered]@{ processStarted = [bool]$commandResult.ProcessStarted; executionStatus = $commandResult.ExecutionStatus; exitCode = $commandResult.ExitCode; startedAtUtc = $timestamp; endedAtUtc = $endedTimestamp; diagnosticReference = if ($commandResult.Diagnostic) { "check-$i" } else { $null } } } else { New-ForjaSyntheticExecution -Reason $reason -Timestamp $timestamp }; postObservation = if ($null -ne $postObservation) { ConvertTo-ForjaEvidenceObservation $postObservation } else { $null } })
    }
    $hasMutationOrUncertainty = $finalObservation.Status -cne 'Current' -or @($boundaryEvents | Where-Object { $_.Observation.Status -cne 'Current' }).Count -gt 0 -or $execution.Outcome -in @('PARTIAL', 'UNKNOWN')
    $hasFailure = @($checks | Where-Object { $_.outcome -ceq 'FAIL' }).Count -gt 0
    $allPass = $checks.Count -gt 0 -and @($checks | Where-Object { $_.outcome -ne 'PASS' }).Count -eq 0
    $verification = if (-not $hasMutationOrUncertainty -and $execution.Outcome -ceq 'SUCCEEDED_VERIFIED' -and $allPass) { 'PASS' } elseif (-not $hasMutationOrUncertainty -and $hasFailure) { 'FAIL' } else { 'BLOCKED' }
    $validity = if ($hasMutationOrUncertainty) { 'STALE' } elseif ($verification -eq 'BLOCKED') { 'INCOMPLETE' } else { 'CURRENT' }
    $aggregate = [ordered]@{ verification = $verification; operationOutcome = $execution.Outcome; evidenceValidity = $validity; applicable = ($validity -eq 'CURRENT'); reason = if ($verification -eq 'PASS') { 'AllRequiredChecksPassedAgainstCurrentSubject' } elseif ($hasFailure) { 'RequiredCheckFailed' } elseif ($finalObservation.Status -in @('Changed','Refused','Unavailable')) { [string]$finalObservation.Reason } elseif ($hasMutationOrUncertainty) { 'SubjectChangedOrExecutionUncertain' } else { [string]$execution.Reason } }
    $unavailableDependencies = @()
    if ($initialObservation.Reason -ceq 'SupportedDependencyUnavailable' -or $finalObservation.Reason -ceq 'SupportedDependencyUnavailable' -or @($boundaryEvents | Where-Object { $_.Observation.Reason -ceq 'SupportedDependencyUnavailable' }).Count -gt 0) { $unavailableDependencies = @('SupportedDependencyUnavailable') }
    $evidence = New-ForjaEvidence -ValidationSubject $subjectEvidence -Environment $environment -FinalObservation (ConvertTo-ForjaEvidenceObservation $finalObservation) -Timestamps ([ordered]@{ startedAtUtc = $startedAt; endedAtUtc = $endedAt }) -Checks $checks.ToArray() -Aggregate $aggregate -Diagnostics $diagnostics.ToArray() -Limitations @('Observations are point-in-time and do not provide continuous mutation monitoring.', 'Child processes, network state, generated artifacts, and arbitrary interpreter dependencies are outside the supported dependency boundary.') -UnavailableDependencies $unavailableDependencies
    $persistence = [pscustomobject]@{ Persisted = $false; Reason = 'NotRequested'; Path = $null }
    if (-not [string]::IsNullOrWhiteSpace($EvidencePath)) { $persistence = Save-ForjaEvidence -Evidence $evidence -Path $EvidencePath }
    [pscustomobject]@{ Outcome = $execution.Outcome; VerificationStatus = $verification; Reason = $aggregate.reason; Evidence = $evidence; EvidenceDigest = $evidence.integrity.evidenceDigest; Persistence = $persistence; DurableEvidence = [bool]$persistence.Persisted; Errors = @() }
}

function Get-ForjaValidationResultShareableSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Result)

    $safeReason = if ($Result.Reason -in @('MissingAuthorization','ExplicitDenial','ExpiredAuthorization','AuthorizationReferenceMismatch','RepositoryIdentityMismatch','CandidateTreeMismatch','ConfigurationIdentityChanged','PlanIdentityChanged','DirtyOrAmbiguousWorktree','SupportedDependencyIdentityChanged','UndeclaredInterpreterFileInput','EmptyRequiredCheckSet')) { [string]$Result.Reason } else { 'Other' }
    if ($null -eq $Result.Evidence) { return [pscustomobject]@{ Disclosure = 'ShareableSummary'; Outcome = $Result.Outcome; VerificationStatus = $Result.VerificationStatus; ReasonCode = $safeReason; DurableEvidence = $false } }
    $summary = Get-ForjaEvidenceShareableSummary -Evidence $Result.Evidence
    [pscustomobject]@{ Disclosure = 'ShareableSummary'; Outcome = $Result.Outcome; VerificationStatus = $Result.VerificationStatus; ReasonCode = $safeReason; DurableEvidence = $Result.DurableEvidence; Evidence = $summary }
}

Export-ModuleMember -Function Test-ForjaValidationSubject, Get-ForjaValidationSubjectObservation, Invoke-ForjaValidation, Get-ForjaValidationResultShareableSummary
