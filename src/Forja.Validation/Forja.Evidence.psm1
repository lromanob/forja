Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\Forja.Configuration\Forja.Identity.psm1')
Import-Module (Join-Path $PSScriptRoot '..\Forja.GitIdentity\Forja.GitIdentity.psm1')

function New-ForjaEvidenceError {
    param([Parameter(Mandatory)][string]$Message)

    return [System.IO.InvalidDataException]::new($Message)
}

function Test-ForjaEvidenceGuid {
    param($Value)

    return ($Value -is [string] -and $Value -cmatch '\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z')
}

function Test-ForjaEvidenceSha256 {
    param($Value)

    return ($Value -is [string] -and $Value -cmatch '\A[0-9a-f]{64}\z')
}

function Test-ForjaEvidenceIsoTimestamp {
    param($Value)

    $parsed = [datetimeoffset]::MinValue
    return ($Value -is [string] -and [datetimeoffset]::TryParse($Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsed))
}

function Assert-ForjaEvidenceKeys {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Object,
        [Parameter(Mandatory)][string[]]$Allowed,
        [Parameter(Mandatory)][string[]]$Required,
        [Parameter(Mandatory)][string]$Path
    )

    foreach ($key in $Object.Keys) {
        if ($Allowed -cnotcontains [string]$key) {
            throw (New-ForjaEvidenceError "Unexpected evidence field at ${Path}: $key")
        }
    }
    foreach ($key in $Required) {
        if (-not $Object.Contains($key)) {
            throw (New-ForjaEvidenceError "Missing required evidence field: $Path.$key")
        }
    }
}

function Assert-ForjaEvidenceString {
    param(
        $Value,
        [Parameter(Mandatory)][string]$Path,
        [int]$MaximumLength = 4096,
        [switch]$AllowEmpty
    )

    if ($Value -isnot [string] -or $Value.Length -gt $MaximumLength -or (-not $AllowEmpty -and [string]::IsNullOrWhiteSpace($Value))) {
        throw (New-ForjaEvidenceError "Expected a bounded string at $Path")
    }
    if ($Value.Contains([char]0)) {
        throw (New-ForjaEvidenceError "Embedded NUL characters are not supported at $Path")
    }
}

function Assert-ForjaEvidenceTimestamp {
    param($Value, [Parameter(Mandatory)][string]$Path)

    if (-not (Test-ForjaEvidenceIsoTimestamp $Value)) {
        throw (New-ForjaEvidenceError "Expected an ISO-8601 timestamp at $Path")
    }
}

function Get-ForjaEvidenceIntegrityContent {
    param([Parameter(Mandatory)]$Evidence)

    $content = ConvertFrom-Json -InputObject (ConvertTo-ForjaCanonicalJson -InputObject $Evidence) -AsHashtable -Depth 100 -DateKind String
    if ($content -isnot [System.Collections.IDictionary] -or -not $content.Contains('integrity')) {
        throw (New-ForjaEvidenceError 'Evidence integrity content is unavailable.')
    }
    $integrity = $content['integrity']
    if ($integrity -isnot [System.Collections.IDictionary]) {
        throw (New-ForjaEvidenceError 'Evidence integrity must be an object.')
    }
    [void]$integrity.Remove('evidenceDigest')
    return $content
}

function Get-ForjaEvidenceDigest {
    param([Parameter(Mandatory)]$Evidence)

    return Get-ForjaSha256 -Text (ConvertTo-ForjaCanonicalJson -InputObject (Get-ForjaEvidenceIntegrityContent -Evidence $Evidence))
}

function Assert-ForjaEvidenceObservation {
    param($Observation, [Parameter(Mandatory)][string]$Path)

    if ($Observation -isnot [System.Collections.IDictionary]) {
        throw (New-ForjaEvidenceError "Expected an observation object at $Path")
    }
    Assert-ForjaEvidenceKeys -Object $Observation -Allowed @('status', 'reason', 'observedAtUtc', 'subjectDigest', 'repository', 'worktree', 'candidate', 'configurationDigest', 'planDigest', 'dependencyDigest') -Required @('status', 'reason', 'observedAtUtc', 'subjectDigest', 'repository', 'worktree', 'candidate', 'configurationDigest', 'planDigest', 'dependencyDigest') -Path $Path
    Assert-ForjaEvidenceString $Observation.status "$Path.status" 32
    Assert-ForjaEvidenceString $Observation.reason "$Path.reason" 256
    Assert-ForjaEvidenceTimestamp $Observation.observedAtUtc "$Path.observedAtUtc"
    if (-not (Test-ForjaEvidenceSha256 $Observation.subjectDigest)) { throw (New-ForjaEvidenceError "Invalid subject digest at $Path.subjectDigest") }
    if (-not (Test-ForjaEvidenceSha256 $Observation.configurationDigest)) { throw (New-ForjaEvidenceError "Invalid configuration digest at $Path.configurationDigest") }
    if (-not (Test-ForjaEvidenceSha256 $Observation.planDigest)) { throw (New-ForjaEvidenceError "Invalid plan digest at $Path.planDigest") }
    if (-not (Test-ForjaEvidenceSha256 $Observation.dependencyDigest)) { throw (New-ForjaEvidenceError "Invalid dependency digest at $Path.dependencyDigest") }

    foreach ($nested in @('repository', 'worktree', 'candidate')) {
        $value = $Observation[$nested]
        if ($value -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError "Expected $nested observation at $Path.$nested") }
    }
    Assert-ForjaEvidenceKeys -Object $Observation.repository -Allowed @('status', 'repositoryRoot', 'commonGitDirectory', 'objectFormat') -Required @('status', 'repositoryRoot', 'commonGitDirectory', 'objectFormat') -Path "$Path.repository"
    Assert-ForjaEvidenceString $Observation.repository.status "$Path.repository.status" 32
    Assert-ForjaEvidenceString $Observation.repository.repositoryRoot "$Path.repository.repositoryRoot" 4096 -AllowEmpty
    Assert-ForjaEvidenceString $Observation.repository.commonGitDirectory "$Path.repository.commonGitDirectory" 4096 -AllowEmpty
    Assert-ForjaEvidenceString $Observation.repository.objectFormat "$Path.repository.objectFormat" 16 -AllowEmpty
    Assert-ForjaEvidenceKeys -Object $Observation.worktree -Allowed @('status', 'identityMatches', 'branchRef', 'head', 'fileSafety', 'trackedCount', 'untrackedCount', 'ignoredCount', 'indexFlagCount') -Required @('status', 'identityMatches', 'branchRef', 'head', 'fileSafety', 'trackedCount', 'untrackedCount', 'ignoredCount', 'indexFlagCount') -Path "$Path.worktree"
    Assert-ForjaEvidenceString $Observation.worktree.status "$Path.worktree.status" 32
    if ($Observation.worktree.identityMatches -isnot [bool]) { throw (New-ForjaEvidenceError "Expected Boolean at $Path.worktree.identityMatches") }
    Assert-ForjaEvidenceString $Observation.worktree.branchRef "$Path.worktree.branchRef" 1024 -AllowEmpty
    Assert-ForjaEvidenceString $Observation.worktree.head "$Path.worktree.head" 64 -AllowEmpty
    Assert-ForjaEvidenceString $Observation.worktree.fileSafety "$Path.worktree.fileSafety" 64
    foreach ($countName in @('trackedCount', 'untrackedCount', 'ignoredCount', 'indexFlagCount')) {
        if ($Observation.worktree[$countName] -isnot [long] -and $Observation.worktree[$countName] -isnot [int]) { throw (New-ForjaEvidenceError "Expected integer at $Path.worktree.$countName") }
        if ($Observation.worktree[$countName] -lt 0) { throw (New-ForjaEvidenceError "Negative count at $Path.worktree.$countName") }
    }
    Assert-ForjaEvidenceKeys -Object $Observation.candidate -Allowed @('status', 'commit', 'tree', 'isCommit') -Required @('status', 'commit', 'tree', 'isCommit') -Path "$Path.candidate"
    Assert-ForjaEvidenceString $Observation.candidate.status "$Path.candidate.status" 32
    Assert-ForjaEvidenceString $Observation.candidate.commit "$Path.candidate.commit" 64 -AllowEmpty
    Assert-ForjaEvidenceString $Observation.candidate.tree "$Path.candidate.tree" 64 -AllowEmpty
    if ($Observation.candidate.isCommit -isnot [bool]) { throw (New-ForjaEvidenceError "Expected Boolean at $Path.candidate.isCommit") }
    if ($Observation.status -notin @('Current', 'Changed', 'Unavailable', 'Refused')) { throw (New-ForjaEvidenceError "Unsupported observation status at $Path.status") }
    $digestContent = [ordered]@{
        status = $Observation.status
        reason = $Observation.reason
        observedAtUtc = $Observation.observedAtUtc
        subjectDigest = $null
        repository = $Observation.repository
        worktree = $Observation.worktree
        candidate = $Observation.candidate
        configurationDigest = $Observation.configurationDigest
        planDigest = $Observation.planDigest
        dependencyDigest = $Observation.dependencyDigest
    }
    if ((Get-ForjaObjectIdentity -InputObject $digestContent) -cne $Observation.subjectDigest) { throw (New-ForjaEvidenceError "Observation subject digest is inconsistent at $Path") }
}

function Assert-ForjaEvidenceObservationMatchesSubject {
    param(
        [Parameter(Mandatory)]$Observation,
        [Parameter(Mandatory)]$Subject,
        [Parameter(Mandatory)][string]$Path
    )

    if ($null -eq $Observation) { throw (New-ForjaEvidenceError "Aggregate PASS requires an observation at $Path") }
    Assert-ForjaEvidenceObservation -Observation $Observation -Path $Path
    if ($Observation.status -cne 'Current' -or
        $Observation.repository.status -cne 'SUCCEEDED_VERIFIED' -or
        $Observation.repository.repositoryRoot -cne $Subject.repository.repositoryRoot -or
        $Observation.repository.commonGitDirectory -cne $Subject.repository.commonGitDirectory -or
        $Observation.repository.objectFormat -cne $Subject.repository.objectFormat -or
        $Subject.repository.observationSource -cne 'LocalGit' -or
        $Subject.worktree.path -cne $Subject.worktree.registeredPath -or
        $Subject.worktree.path -cne $Subject.worktree.actualPath -or
        $Subject.worktree.fileSafety -cne 'CleanIncludingIgnored' -or
        $Observation.worktree.status -cne 'SUCCEEDED_VERIFIED' -or
        -not $Observation.worktree.identityMatches -or
        $Observation.worktree.branchRef -cne $Subject.worktree.branchRef -or
        $Observation.worktree.head -cne $Subject.candidate.commit -or
        $Observation.worktree.fileSafety -cne 'CleanIncludingIgnored' -or
        $Observation.worktree.trackedCount -ne 0 -or
        $Observation.worktree.untrackedCount -ne 0 -or
        $Observation.worktree.ignoredCount -ne 0 -or
        $Observation.worktree.indexFlagCount -ne 0 -or
        $Observation.candidate.status -cne 'SUCCEEDED_VERIFIED' -or
        -not $Observation.candidate.isCommit -or
        $Observation.candidate.commit -cne $Subject.candidate.commit -or
        $Observation.candidate.tree -cne $Subject.candidate.tree -or
        $Observation.configurationDigest -cne $Subject.configuration.digest -or
        $Observation.planDigest -cne $Subject.plan.digest -or
        $Observation.dependencyDigest -cne (Get-ForjaObjectIdentity -InputObject $Subject.dependencies)) {
        throw (New-ForjaEvidenceError "Aggregate PASS requires matching current subject observations at $Path")
    }
}

function Assert-ForjaEvidenceShape {
    param([Parameter(Mandatory)]$Evidence)

    if ($Evidence -isnot [System.Collections.IDictionary]) {
        throw (New-ForjaEvidenceError 'Evidence must be an object.')
    }
    Assert-ForjaEvidenceKeys -Object $Evidence -Allowed @('schemaVersion', 'evidenceId', 'runId', 'validationSubject', 'environment', 'finalObservation', 'timestamps', 'checks', 'aggregate', 'diagnostics', 'limitations', 'unavailableDependencies', 'integrity') -Required @('schemaVersion', 'evidenceId', 'runId', 'validationSubject', 'environment', 'finalObservation', 'timestamps', 'checks', 'aggregate', 'diagnostics', 'limitations', 'unavailableDependencies', 'integrity') -Path '$'
    if (($Evidence.schemaVersion -isnot [long] -and $Evidence.schemaVersion -isnot [int]) -or $Evidence.schemaVersion -ne 1) { throw (New-ForjaEvidenceError 'Unsupported evidence schemaVersion.') }
    foreach ($id in @('evidenceId', 'runId')) { if (-not (Test-ForjaEvidenceGuid $Evidence[$id])) { throw (New-ForjaEvidenceError "Invalid GUID at `$.${id}") } }

    $subject = $Evidence.validationSubject
    if ($subject -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError 'validationSubject must be an object.') }
    Assert-ForjaEvidenceKeys -Object $subject -Allowed @('repository', 'worktree', 'task', 'candidate', 'configuration', 'plan', 'dependencies', 'category', 'requiredChecks', 'authorizationReference') -Required @('repository', 'worktree', 'task', 'candidate', 'configuration', 'plan', 'dependencies', 'category', 'requiredChecks', 'authorizationReference') -Path '$.validationSubject'
    foreach ($name in @('repository', 'worktree', 'task', 'candidate', 'configuration', 'plan')) { if ($subject[$name] -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError "validationSubject.$name must be an object.") } }
    Assert-ForjaEvidenceKeys -Object $subject.repository -Allowed @('repositoryRoot', 'commonGitDirectory', 'objectFormat', 'observationSource') -Required @('repositoryRoot', 'commonGitDirectory', 'objectFormat', 'observationSource') -Path '$.validationSubject.repository'
    Assert-ForjaEvidenceString $subject.repository.repositoryRoot '$.validationSubject.repository.repositoryRoot' 4096
    Assert-ForjaEvidenceString $subject.repository.commonGitDirectory '$.validationSubject.repository.commonGitDirectory' 4096
    Assert-ForjaEvidenceString $subject.repository.objectFormat '$.validationSubject.repository.objectFormat' 16
    if ($subject.repository.objectFormat -cne 'sha1') { throw (New-ForjaEvidenceError 'Only the supported SHA-1 Git object format is accepted.') }
    Assert-ForjaEvidenceString $subject.repository.observationSource '$.validationSubject.repository.observationSource' 64
    Assert-ForjaEvidenceKeys -Object $subject.worktree -Allowed @('path', 'branchRef', 'registeredPath', 'actualPath', 'fileSafety') -Required @('path', 'branchRef', 'registeredPath', 'actualPath', 'fileSafety') -Path '$.validationSubject.worktree'
    foreach ($name in @('path', 'registeredPath', 'actualPath')) { Assert-ForjaEvidenceString $subject.worktree[$name] "`$.validationSubject.worktree.$name" 4096 }
    Assert-ForjaEvidenceString $subject.worktree.branchRef '$.validationSubject.worktree.branchRef' 1024
    Assert-ForjaEvidenceString $subject.worktree.fileSafety '$.validationSubject.worktree.fileSafety' 64
    Assert-ForjaEvidenceKeys -Object $subject.task -Allowed @('id', 'owner', 'scopeRevision') -Required @('id', 'owner', 'scopeRevision') -Path '$.validationSubject.task'
    Assert-ForjaEvidenceString $subject.task.id '$.validationSubject.task.id' 256
    Assert-ForjaEvidenceString $subject.task.owner '$.validationSubject.task.owner' 256
    Assert-ForjaEvidenceString $subject.task.scopeRevision '$.validationSubject.task.scopeRevision' 256
    Assert-ForjaEvidenceKeys -Object $subject.candidate -Allowed @('commit', 'tree') -Required @('commit', 'tree') -Path '$.validationSubject.candidate'
    if ($subject.candidate.commit -notmatch '\A[0-9a-f]{40}\z' -or $subject.candidate.tree -notmatch '\A[0-9a-f]{40}\z') { throw (New-ForjaEvidenceError 'Candidate commit and tree must be full SHA-1 identifiers.') }
    Assert-ForjaEvidenceKeys -Object $subject.configuration -Allowed @('path', 'digest') -Required @('path', 'digest') -Path '$.validationSubject.configuration'
    Assert-ForjaEvidenceString $subject.configuration.path '$.validationSubject.configuration.path' 4096
    if (-not (Test-ForjaEvidenceSha256 $subject.configuration.digest)) { throw (New-ForjaEvidenceError 'Invalid configuration digest.') }
    Assert-ForjaEvidenceKeys -Object $subject.plan -Allowed @('digest', 'identity') -Required @('digest', 'identity') -Path '$.validationSubject.plan'
    if (-not (Test-ForjaEvidenceSha256 $subject.plan.digest)) { throw (New-ForjaEvidenceError 'Invalid plan digest.') }
    Assert-ForjaEvidenceString $subject.plan.identity '$.validationSubject.plan.identity' 128
    if ($subject.dependencies -isnot [System.Array]) { throw (New-ForjaEvidenceError 'validationSubject.dependencies must be an array.') }
    foreach ($dependency in $subject.dependencies) {
        if ($dependency -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError 'Dependency entries must be objects.') }
        Assert-ForjaEvidenceKeys -Object $dependency -Allowed @('path','sha256','kind') -Required @('path','sha256','kind') -Path '$.validationSubject.dependencies[]'
        Assert-ForjaEvidenceString $dependency.path '$.validationSubject.dependencies[].path' 4096
        if (-not (Test-ForjaEvidenceSha256 $dependency.sha256) -or $dependency.kind -notin @('RepositoryFile','ExternalFile')) { throw (New-ForjaEvidenceError 'Invalid dependency digest or kind.') }
    }
    Assert-ForjaEvidenceString $subject.category '$.validationSubject.category' 32
    if ($subject.category -notin @('Code','Docs')) { throw (New-ForjaEvidenceError 'Unsupported validation category.') }
    if ($subject.requiredChecks -isnot [System.Array] -or $subject.requiredChecks.Count -eq 0) { throw (New-ForjaEvidenceError 'requiredChecks must be a nonempty array.') }
    $ids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    for ($i = 0; $i -lt $subject.requiredChecks.Count; $i++) {
        $check = $subject.requiredChecks[$i]
        if ($check -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError "Required check $i must be an object.") }
        Assert-ForjaEvidenceKeys -Object $check -Allowed @('id', 'order', 'successCondition', 'definitionDigest') -Required @('id', 'order', 'successCondition', 'definitionDigest') -Path "`$.validationSubject.requiredChecks[$i]"
        Assert-ForjaEvidenceString $check.id "`$.validationSubject.requiredChecks[$i].id" 128
        if (-not $ids.Add($check.id)) { throw (New-ForjaEvidenceError 'Duplicate required check identifier.') }
        if (($check.order -isnot [long] -and $check.order -isnot [int]) -or $check.order -ne $i) { throw (New-ForjaEvidenceError 'Required check order is not complete and ordered.') }
        Assert-ForjaEvidenceString $check.successCondition "`$.validationSubject.requiredChecks[$i].successCondition" 256
        if (-not (Test-ForjaEvidenceSha256 $check.definitionDigest)) { throw (New-ForjaEvidenceError 'Invalid check definition digest.') }
    }
    $auth = $subject.authorizationReference
    if ($auth -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError 'authorizationReference must be an object.') }
    Assert-ForjaEvidenceKeys -Object $auth -Allowed @('authorizationId', 'action', 'planDigest') -Required @('authorizationId', 'action', 'planDigest') -Path '$.validationSubject.authorizationReference'
    if ($null -ne $auth.authorizationId -and -not (Test-ForjaEvidenceGuid $auth.authorizationId)) { throw (New-ForjaEvidenceError 'Invalid authorization identifier.') }
    Assert-ForjaEvidenceString $auth.action '$.validationSubject.authorizationReference.action' 128 -AllowEmpty
    if ($null -ne $auth.planDigest -and -not (Test-ForjaEvidenceSha256 $auth.planDigest)) { throw (New-ForjaEvidenceError 'Invalid authorization plan digest.') }
    if ($auth.action -cne 'ExecuteValidationPlan' -or ($null -ne $auth.planDigest -and $auth.planDigest -cne $subject.plan.digest)) { throw (New-ForjaEvidenceError 'Authorization reference does not match the supported action and plan.') }

    $environment = $Evidence.environment
    if ($environment -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError 'environment must be an object.') }
    Assert-ForjaEvidenceKeys -Object $environment -Allowed @('powershellVersion', 'osDescription', 'gitPath', 'gitSha256', 'gitVersion') -Required @('powershellVersion', 'osDescription', 'gitPath', 'gitSha256', 'gitVersion') -Path '$.environment'
    foreach ($name in @('powershellVersion', 'osDescription', 'gitPath', 'gitVersion')) { Assert-ForjaEvidenceString $environment[$name] "`$.environment.$name" 512 -AllowEmpty }
    if (-not (Test-ForjaEvidenceSha256 $environment.gitSha256)) { throw (New-ForjaEvidenceError 'Invalid Git executable digest.') }
    Assert-ForjaEvidenceObservation $Evidence.finalObservation '$.finalObservation'

    Assert-ForjaEvidenceKeys -Object $Evidence.timestamps -Allowed @('startedAtUtc', 'endedAtUtc') -Required @('startedAtUtc', 'endedAtUtc') -Path '$.timestamps'
    Assert-ForjaEvidenceTimestamp $Evidence.timestamps.startedAtUtc '$.timestamps.startedAtUtc'
    Assert-ForjaEvidenceTimestamp $Evidence.timestamps.endedAtUtc '$.timestamps.endedAtUtc'
    if ([datetimeoffset]::Parse($Evidence.timestamps.endedAtUtc) -lt [datetimeoffset]::Parse($Evidence.timestamps.startedAtUtc)) { throw (New-ForjaEvidenceError 'Evidence end precedes its start.') }

    if ($Evidence.checks -isnot [System.Array]) { throw (New-ForjaEvidenceError 'checks must be an array.') }
    if ($Evidence.checks.Count -ne $subject.requiredChecks.Count) { throw (New-ForjaEvidenceError 'Actual check count does not equal the complete required check inventory.') }
    $allowedOutcomes = @('PASS', 'FAIL', 'NOT RUN', 'NOT APPLICABLE')
    for ($i = 0; $i -lt $Evidence.checks.Count; $i++) {
        $check = $Evidence.checks[$i]
        if ($check -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError "Actual check $i must be an object.") }
        Assert-ForjaEvidenceKeys -Object $check -Allowed @('id', 'order', 'successCondition', 'outcome', 'reason', 'preObservation', 'execution', 'postObservation') -Required @('id', 'order', 'successCondition', 'outcome', 'reason', 'preObservation', 'execution', 'postObservation') -Path "`$.checks[$i]"
        if ($check.id -cne $subject.requiredChecks[$i].id -or ($check.order -isnot [long] -and $check.order -isnot [int]) -or $check.order -ne $i -or $check.successCondition -cne $subject.requiredChecks[$i].successCondition) { throw (New-ForjaEvidenceError 'Actual checks do not match the ordered required inventory.') }
        if ($allowedOutcomes -cnotcontains $check.outcome) { throw (New-ForjaEvidenceError "Unsupported check outcome at `$.checks[$i].outcome") }
        Assert-ForjaEvidenceString $check.id "`$.checks[$i].id" 128
        Assert-ForjaEvidenceString $check.successCondition "`$.checks[$i].successCondition" 256
        $definition = [ordered]@{ id = $check.id; order = [int]$check.order; successCondition = $check.successCondition }
        if ((Get-ForjaObjectIdentity -InputObject $definition) -cne $subject.requiredChecks[$i].definitionDigest) { throw (New-ForjaEvidenceError 'Required check definition digest is inconsistent.') }
        Assert-ForjaEvidenceString $check.reason "`$.checks[$i].reason" 512
        if ($null -ne $check.preObservation) { Assert-ForjaEvidenceObservation $check.preObservation "`$.checks[$i].preObservation" }
        if ($null -ne $check.postObservation) { Assert-ForjaEvidenceObservation $check.postObservation "`$.checks[$i].postObservation" }
        if ($check.successCondition -cne 'exitCode == 0') { throw (New-ForjaEvidenceError 'Only the supported exitCode == 0 success condition is accepted.') }
        $execution = $check.execution
        if ($execution -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError "Execution must be an object at `$.checks[$i].execution") }
        Assert-ForjaEvidenceKeys -Object $execution -Allowed @('processStarted', 'executionStatus', 'exitCode', 'startedAtUtc', 'endedAtUtc', 'diagnosticReference') -Required @('processStarted', 'executionStatus', 'exitCode', 'startedAtUtc', 'endedAtUtc', 'diagnosticReference') -Path "`$.checks[$i].execution"
        if ($execution.processStarted -isnot [bool]) { throw (New-ForjaEvidenceError 'processStarted must be Boolean.') }
        Assert-ForjaEvidenceString $execution.executionStatus "`$.checks[$i].execution.executionStatus" 64
        if ($null -ne $execution.exitCode -and ($execution.exitCode -isnot [long] -and $execution.exitCode -isnot [int])) { throw (New-ForjaEvidenceError 'exitCode must be an integer or null.') }
        Assert-ForjaEvidenceTimestamp $execution.startedAtUtc "`$.checks[$i].execution.startedAtUtc"
        Assert-ForjaEvidenceTimestamp $execution.endedAtUtc "`$.checks[$i].execution.endedAtUtc"
        if ([datetimeoffset]::Parse($execution.endedAtUtc) -lt [datetimeoffset]::Parse($execution.startedAtUtc)) { throw (New-ForjaEvidenceError "Check execution end precedes its start at `$.checks[$i].execution") }
        if ($null -ne $execution.diagnosticReference) { Assert-ForjaEvidenceString $execution.diagnosticReference "`$.checks[$i].execution.diagnosticReference" 128 -AllowEmpty }
        if ($execution.executionStatus -notin @('NotStarted', 'Exited', 'UncertainAfterStart')) { throw (New-ForjaEvidenceError "Unsupported execution status at `$.checks[$i].execution.executionStatus") }
        if (($execution.executionStatus -ceq 'NotStarted' -and ($execution.processStarted -or $null -ne $execution.exitCode)) -or ($execution.executionStatus -ceq 'Exited' -and (-not $execution.processStarted -or $null -eq $execution.exitCode)) -or ($execution.executionStatus -ceq 'UncertainAfterStart' -and -not $execution.processStarted)) { throw (New-ForjaEvidenceError 'Native process state contradicts its exit status.') }
        if ($check.outcome -ceq 'NOT RUN' -and $execution.processStarted) { throw (New-ForjaEvidenceError 'NOT RUN cannot describe a started process.') }
        if ($check.outcome -ceq 'PASS') {
            if ($null -eq $check.preObservation -or $null -eq $check.postObservation) { throw (New-ForjaEvidenceError "PASS requires both pre and post observations at `$.checks[$i]") }
            if (-not $execution.processStarted -or $execution.executionStatus -cne 'Exited' -or $execution.exitCode -ne 0) { throw (New-ForjaEvidenceError "PASS is contradictory to native execution at `$.checks[$i]") }
            Assert-ForjaEvidenceObservation -Observation $check.preObservation -Path "`$.checks[$i].preObservation"
            Assert-ForjaEvidenceObservation -Observation $check.postObservation -Path "`$.checks[$i].postObservation"
        }
        if ($check.outcome -ceq 'FAIL' -and (-not $execution.processStarted -or $execution.executionStatus -cne 'Exited' -or $execution.exitCode -eq 0 -or $null -eq $execution.exitCode)) { throw (New-ForjaEvidenceError "FAIL is contradictory to native execution at `$.checks[$i]") }
        if ($check.outcome -ceq 'NOT APPLICABLE' -and -not $check.reason.StartsWith('NotApplicable:', [System.StringComparison]::Ordinal)) { throw (New-ForjaEvidenceError "NOT APPLICABLE requires a rule and rationale at `$.checks[$i]") }
    }

    Assert-ForjaEvidenceKeys -Object $Evidence.aggregate -Allowed @('verification', 'operationOutcome', 'evidenceValidity', 'applicable', 'reason') -Required @('verification', 'operationOutcome', 'evidenceValidity', 'applicable', 'reason') -Path '$.aggregate'
    Assert-ForjaEvidenceString $Evidence.aggregate.verification '$.aggregate.verification' 32
    Assert-ForjaEvidenceString $Evidence.aggregate.operationOutcome '$.aggregate.operationOutcome' 32
    Assert-ForjaEvidenceString $Evidence.aggregate.evidenceValidity '$.aggregate.evidenceValidity' 32
    if ($Evidence.aggregate.applicable -isnot [bool]) { throw (New-ForjaEvidenceError 'aggregate.applicable must be Boolean.') }
    Assert-ForjaEvidenceString $Evidence.aggregate.reason '$.aggregate.reason' 512
    if ($Evidence.aggregate.verification -notin @('PASS', 'FAIL', 'BLOCKED') -or $Evidence.aggregate.operationOutcome -notin @('SUCCEEDED_VERIFIED', 'REFUSED', 'BLOCKED', 'FAILED', 'PARTIAL', 'UNKNOWN') -or $Evidence.aggregate.evidenceValidity -notin @('CURRENT', 'STALE', 'SUPERSEDED', 'INCOMPLETE', 'INVALID')) { throw (New-ForjaEvidenceError 'Unsupported aggregate state.') }
    $passCount = @($Evidence.checks | Where-Object { $_.outcome -ceq 'PASS' }).Count
    $notRunCount = @($Evidence.checks | Where-Object { $_.outcome -ceq 'NOT RUN' }).Count
    $failCount = @($Evidence.checks | Where-Object { $_.outcome -ceq 'FAIL' }).Count
    if ($Evidence.aggregate.applicable -and $Evidence.aggregate.evidenceValidity -cne 'CURRENT') { throw (New-ForjaEvidenceError 'Only CURRENT evidence can be applicable.') }
    if ($Evidence.aggregate.verification -ceq 'PASS' -and ($passCount -ne $Evidence.checks.Count -or $Evidence.aggregate.operationOutcome -cne 'SUCCEEDED_VERIFIED' -or $Evidence.aggregate.evidenceValidity -cne 'CURRENT' -or -not $Evidence.aggregate.applicable)) { throw (New-ForjaEvidenceError 'Aggregate PASS is contradictory to required check or applicability state.') }
    if ($Evidence.aggregate.verification -ceq 'PASS') {
        if (-not (Test-ForjaEvidenceGuid $auth.authorizationId) -or $auth.planDigest -cne $subject.plan.digest) { throw (New-ForjaEvidenceError 'Aggregate PASS requires a matching authorization reference.') }
        Assert-ForjaEvidenceObservationMatchesSubject -Observation $Evidence.finalObservation -Subject $subject -Path '$.finalObservation'
        for ($i = 0; $i -lt $Evidence.checks.Count; $i++) {
            Assert-ForjaEvidenceObservationMatchesSubject -Observation $Evidence.checks[$i].preObservation -Subject $subject -Path "`$.checks[$i].preObservation"
            Assert-ForjaEvidenceObservationMatchesSubject -Observation $Evidence.checks[$i].postObservation -Subject $subject -Path "`$.checks[$i].postObservation"
        }
    }
    if ($Evidence.aggregate.verification -ceq 'FAIL' -and ($failCount -eq 0 -or $notRunCount -gt 0)) { throw (New-ForjaEvidenceError 'Aggregate FAIL requires a complete set with at least one failed check.') }
    if ($Evidence.diagnostics -isnot [System.Array] -or $Evidence.limitations -isnot [System.Array] -or $Evidence.unavailableDependencies -isnot [System.Array]) { throw (New-ForjaEvidenceError 'Diagnostic, limitation, and unavailable-dependency fields must be arrays.') }
    foreach ($item in @($Evidence.limitations + $Evidence.unavailableDependencies)) { Assert-ForjaEvidenceString $item '$.limitations[]' 512 -AllowEmpty }
    foreach ($diagnostic in $Evidence.diagnostics) {
        if ($diagnostic -isnot [System.Collections.IDictionary]) { throw (New-ForjaEvidenceError 'Diagnostic entries must be objects.') }
        Assert-ForjaEvidenceKeys -Object $diagnostic -Allowed @('reference', 'text', 'sensitivity') -Required @('reference', 'text', 'sensitivity') -Path '$.diagnostics[]'
        Assert-ForjaEvidenceString $diagnostic.reference '$.diagnostics[].reference' 128
        Assert-ForjaEvidenceString $diagnostic.text '$.diagnostics[].text' 65536 -AllowEmpty
        Assert-ForjaEvidenceString $diagnostic.sensitivity '$.diagnostics[].sensitivity' 64
    }
    Assert-ForjaEvidenceKeys -Object $Evidence.integrity -Allowed @('algorithm', 'canonicalization', 'evidenceDigest') -Required @('algorithm', 'canonicalization', 'evidenceDigest') -Path '$.integrity'
    if ($Evidence.integrity.algorithm -cne 'SHA-256' -or $Evidence.integrity.canonicalization -cne 'ForjaCanonicalJson/v1' -or -not (Test-ForjaEvidenceSha256 $Evidence.integrity.evidenceDigest)) { throw (New-ForjaEvidenceError 'Unsupported or malformed evidence integrity.') }
}

function New-ForjaEvidence {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$ValidationSubject,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Environment,
        [Parameter(Mandatory)][System.Collections.IDictionary]$FinalObservation,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Timestamps,
        [Parameter(Mandatory)][System.Collections.IDictionary[]]$Checks,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Aggregate,
        [System.Collections.IDictionary[]]$Diagnostics = @(),
        [string[]]$Limitations = @(),
        [string[]]$UnavailableDependencies = @()
    )

    $evidence = [ordered]@{
        schemaVersion = 1
        evidenceId = [guid]::NewGuid().ToString('D')
        runId = [guid]::NewGuid().ToString('D')
        validationSubject = $ValidationSubject
        environment = $Environment
        finalObservation = $FinalObservation
        timestamps = $Timestamps
        checks = @($Checks)
        aggregate = $Aggregate
        diagnostics = @($Diagnostics)
        limitations = @($Limitations)
        unavailableDependencies = @($UnavailableDependencies)
        integrity = [ordered]@{ algorithm = 'SHA-256'; canonicalization = 'ForjaCanonicalJson/v1'; evidenceDigest = $null }
    }
    $evidence.integrity.evidenceDigest = Get-ForjaEvidenceDigest -Evidence $evidence
    Assert-ForjaEvidenceShape -Evidence $evidence
    return $evidence
}

function Test-ForjaEvidence {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Evidence)

    try {
        Assert-ForjaEvidenceShape -Evidence $Evidence
        $actual = Get-ForjaEvidenceDigest -Evidence $Evidence
        if ($actual -cne $Evidence.integrity.evidenceDigest) {
            return [pscustomobject]@{ IsValid = $false; Valid = $false; Reason = 'EvidenceDigestMismatch'; Errors = @('Evidence digest does not match canonical content.') }
        }
        return [pscustomobject]@{ IsValid = $true; Valid = $true; Reason = 'EvidenceValid'; Errors = @() }
    }
    catch {
        return [pscustomobject]@{ IsValid = $false; Valid = $false; Reason = 'MalformedEvidence'; Errors = @($_.Exception.Message) }
    }
}

function Assert-ForjaEvidence {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Evidence)

    $result = Test-ForjaEvidence -Evidence $Evidence
    if (-not $result.IsValid) { throw (New-ForjaEvidenceError (($result.Errors -join '; '))) }
    return $Evidence
}

function ConvertTo-ForjaEvidenceJson {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Evidence)

    Assert-ForjaEvidence -Evidence $Evidence | Out-Null
    return ConvertTo-ForjaCanonicalJson -InputObject $Evidence
}

function ConvertFrom-ForjaEvidenceJson {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Json)

    try {
        $document = [System.Text.Json.JsonDocument]::Parse($Json)
        try {
            function Assert-ForjaEvidenceNoDuplicateKeys {
                param([System.Text.Json.JsonElement]$Element, [string]$Path = '$')
                if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
                    $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                    foreach ($property in $Element.EnumerateObject()) {
                        if (-not $names.Add($property.Name)) { throw (New-ForjaEvidenceError "Duplicate evidence field at ${Path}: $($property.Name)") }
                        Assert-ForjaEvidenceNoDuplicateKeys -Element $property.Value -Path "$Path.$($property.Name)"
                    }
                }
                elseif ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
                    $index = 0
                    foreach ($item in $Element.EnumerateArray()) { Assert-ForjaEvidenceNoDuplicateKeys -Element $item -Path "$Path[$index]"; $index++ }
                }
            }
            Assert-ForjaEvidenceNoDuplicateKeys -Element $document.RootElement
        }
        finally { $document.Dispose() }
        $parsed = ConvertFrom-Json -InputObject $Json -AsHashtable -Depth 100 -DateKind String
    }
    catch { throw (New-ForjaEvidenceError "Malformed evidence JSON: $($_.Exception.Message)") }
    Assert-ForjaEvidence -Evidence $parsed | Out-Null
    return $parsed
}

function Test-ForjaEvidenceApplicability {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Evidence,
        [Parameter(Mandatory)]$CurrentSubject,
        [Parameter(Mandatory)][System.Collections.IDictionary]$CurrentEnvironment,
        [datetimeoffset]$NowUtc = [datetimeoffset]::UtcNow,
        [timespan]$MaximumAge = ([timespan]::FromHours(24))
    )

    $valid = Test-ForjaEvidence -Evidence $Evidence
    if (-not $valid.IsValid) { return [pscustomobject]@{ Applicable = $false; State = 'INVALID'; Reason = $valid.Reason } }
    $ended = [datetimeoffset]::Parse($Evidence.timestamps.endedAtUtc)
    if ($ended -gt $NowUtc.ToUniversalTime() -or ($NowUtc.ToUniversalTime() - $ended) -gt $MaximumAge) { return [pscustomobject]@{ Applicable = $false; State = 'STALE'; Reason = 'EvidenceExpired' } }
    $subjectDigest = Get-ForjaObjectIdentity -InputObject $CurrentSubject
    $evidenceSubject = [ordered]@{
        repository = $Evidence.validationSubject.repository
        worktree = $Evidence.validationSubject.worktree
        task = $Evidence.validationSubject.task
        candidate = $Evidence.validationSubject.candidate
        configuration = $Evidence.validationSubject.configuration
        plan = $Evidence.validationSubject.plan
        dependencies = $Evidence.validationSubject.dependencies
        category = $Evidence.validationSubject.category
        requiredChecks = $Evidence.validationSubject.requiredChecks
        authorizationReference = $Evidence.validationSubject.authorizationReference
    }
    if ($subjectDigest -ne (Get-ForjaObjectIdentity -InputObject $evidenceSubject)) { return [pscustomobject]@{ Applicable = $false; State = 'STALE'; Reason = 'ValidationSubjectChanged' } }
    if ((Get-ForjaObjectIdentity -InputObject $CurrentEnvironment) -ne (Get-ForjaObjectIdentity -InputObject $Evidence.environment)) { return [pscustomobject]@{ Applicable = $false; State = 'STALE'; Reason = 'EnvironmentChanged' } }
    if (-not $Evidence.aggregate.applicable -or $Evidence.aggregate.evidenceValidity -ne 'CURRENT') { return [pscustomobject]@{ Applicable = $false; State = 'INAPPLICABLE'; Reason = 'EvidenceMarkedInapplicable' } }
    return [pscustomobject]@{ Applicable = $true; State = 'CURRENT'; Reason = 'EvidenceApplicable' }
}

function Get-ForjaEvidenceShareableSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Evidence)

    Assert-ForjaEvidence -Evidence $Evidence | Out-Null
    $taskIdentifier = if ($Evidence.validationSubject.task.id -match '\A[A-Z][A-Z0-9]*-[0-9]{1,12}\z') { $Evidence.validationSubject.task.id } else { '<redacted>' }
    [pscustomobject]@{
        Disclosure = 'ShareableSummary'
        SchemaVersion = $Evidence.schemaVersion
        EvidenceId = $Evidence.evidenceId
        RunId = $Evidence.runId
        Task = [pscustomobject]@{ Id = $taskIdentifier }
        Candidate = [pscustomobject]@{ Commit = $Evidence.validationSubject.candidate.commit; Tree = $Evidence.validationSubject.candidate.tree }
        Category = $Evidence.validationSubject.category
        RequiredChecks = @($Evidence.checks | ForEach-Object { [pscustomobject]@{ Order = $_.order; Outcome = $_.outcome; ReasonCode = if ($_.reason -in @('ExitCodeZero','ExitCodeNonZero','ProcessDidNotStart','ProcessNotStarted','InterruptedOrUncertainProcessOutcome')) { $_.reason } else { 'Other' } } })
        Aggregate = [pscustomobject]@{ Verification = $Evidence.aggregate.verification; OperationOutcome = $Evidence.aggregate.operationOutcome; EvidenceValidity = $Evidence.aggregate.evidenceValidity; Applicable = $Evidence.aggregate.applicable }
        Timestamps = $Evidence.timestamps
        Limitations = @('Point-in-time observations; arbitrary child processes, network state, and transient changes are outside the supported boundary.')
        UnavailableDependencyCount = @($Evidence.unavailableDependencies).Count
        EvidenceDigest = $Evidence.integrity.evidenceDigest
    }
}

function Save-ForjaEvidence {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Evidence,
        [Parameter(Mandatory)][string]$Path
    )

    Assert-ForjaEvidence -Evidence $Evidence | Out-Null
    if (-not [System.IO.Path]::IsPathFullyQualified($Path)) { return [pscustomobject]@{ Persisted = $false; Path = $null; Reason = 'StoragePathMustBeAbsolute' } }
    $resolved = [System.IO.Path]::GetFullPath($Path)
    $parent = Split-Path -Parent $resolved
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'StorageDirectoryUnavailable' } }
    $pathComparison = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    $roots = [System.Collections.Generic.List[string]]::new()
    try {
        $repositoryRoot = [System.IO.Path]::GetFullPath($Evidence.validationSubject.repository.repositoryRoot)
        $commonGitDirectory = [System.IO.Path]::GetFullPath($Evidence.validationSubject.repository.commonGitDirectory)
        $registrations = Get-ForjaWorktreeRegistrations -RepositoryPath $repositoryRoot
        if ($registrations.Outcome -cne 'SUCCEEDED_VERIFIED' -or
            -not [string]::Equals($registrations.Repository.RepositoryRoot, $repositoryRoot, $pathComparison) -or
            -not [string]::Equals($registrations.Repository.GitCommonDirectory, $commonGitDirectory, $pathComparison)) {
            return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'StorageBoundaryUnavailable' }
        }
        $roots.Add($repositoryRoot)
        $roots.Add($commonGitDirectory)
        $roots.Add([System.IO.Path]::GetFullPath($Evidence.validationSubject.worktree.path))
        foreach ($record in $registrations.Records) {
            if ($record.Bare -or $record.Prunable -or $record.UnknownFields.Count -gt 0 -or -not [System.IO.Path]::IsPathFullyQualified($record.Path)) {
                return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'StorageBoundaryUnavailable' }
            }
            $worktreePath = [System.IO.Path]::GetFullPath($record.Path)
            $worktreeIdentity = Get-ForjaRepositoryIdentity -RepositoryPath $worktreePath
            if ($worktreeIdentity.Outcome -cne 'SUCCEEDED_VERIFIED' -or
                -not [string]::Equals($worktreeIdentity.RepositoryRoot, $worktreePath, $pathComparison) -or
                -not [string]::Equals($worktreeIdentity.GitCommonDirectory, $commonGitDirectory, $pathComparison)) {
                return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'StorageBoundaryUnavailable' }
            }
            $roots.Add($worktreePath)
        }
    }
    catch {
        return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'StorageBoundaryUnavailable' }
    }
    foreach ($rootPath in $roots) {
        $root = $rootPath.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        if ($resolved.Equals($rootPath,$pathComparison) -or $resolved.StartsWith($root,$pathComparison)) { return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'StorageInsideValidatedRepository' } }
    }
    $cursor = [System.IO.DirectoryInfo]::new($parent)
    try {
        while ($null -ne $cursor) {
            if (($cursor.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'StoragePathHasReparsePoint' } }
            $cursor = $cursor.Parent
        }
    }
    catch {
        return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'StoragePathAncestorUnavailable'; Diagnostic = $_.Exception.Message }
    }
    if (Test-Path -LiteralPath $resolved) { return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'EvidencePathAlreadyExists' } }
    try {
        $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes((ConvertTo-ForjaEvidenceJson -Evidence $Evidence))
        $stream = [System.IO.FileStream]::new($resolved, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        $persisted = ConvertFrom-ForjaEvidenceJson -Json (Get-Content -Raw -LiteralPath $resolved)
        if ($persisted.integrity.evidenceDigest -cne $Evidence.integrity.evidenceDigest) { return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'EvidencePersistenceVerificationFailed' } }
        return [pscustomobject]@{ Persisted = $true; Path = $resolved; Reason = 'EvidencePersisted'; EvidenceDigest = $Evidence.integrity.evidenceDigest }
    }
    catch {
        return [pscustomobject]@{ Persisted = $false; Path = $resolved; Reason = 'EvidencePersistenceFailed'; Diagnostic = $_.Exception.Message }
    }
}

Export-ModuleMember -Function New-ForjaEvidence, Test-ForjaEvidence, Assert-ForjaEvidence, ConvertTo-ForjaEvidenceJson, ConvertFrom-ForjaEvidenceJson, Test-ForjaEvidenceApplicability, Get-ForjaEvidenceShareableSummary, Save-ForjaEvidence
