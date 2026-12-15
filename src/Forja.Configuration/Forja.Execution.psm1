Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'Forja.Configuration.psm1')
Import-Module (Join-Path $PSScriptRoot 'Forja.Plan.psm1')
Import-Module (Join-Path $PSScriptRoot 'Forja.Trust.psm1')

$script:ForjaUtcNowProvider = { [datetimeoffset]::UtcNow }

function Get-ForjaUtcNow {
    return & $script:ForjaUtcNowProvider
}

function ConvertTo-ForjaCapturedText {
    param(
        [AllowNull()][string]$Text,
        [int]$MaximumLength = 65536
    )

    if ($null -eq $Text) {
        $Text = ''
    }
    $truncated = $Text.Length -gt $MaximumLength
    [pscustomobject]@{
        Text      = if ($truncated) { $Text.Substring(0, $MaximumLength) } else { $Text }
        Truncated = $truncated
    }
}

function Get-ForjaExceptionDiagnostic {
    param([Parameter(Mandatory)][System.Exception]$Exception)

    $message = ([string]$Exception.Message -replace '[\r\n]+', ' ').Trim()
    if ($message.Length -gt 512) {
        $message = $message.Substring(0, 512)
    }
    return "$($Exception.GetType().FullName): $message"
}

function New-ForjaExecutionResult {
    param(
        [Parameter(Mandatory)][string]$Outcome,
        [Parameter(Mandatory)][string]$Reason,
        $Plan,
        [object[]]$CommandResults = @(),
        [AllowNull()][string]$Diagnostic
    )

    [pscustomobject]@{
        Disclosure          = 'LocalSensitive'
        Outcome             = $Outcome
        Reason              = $Reason
        Diagnostic          = $Diagnostic
        ConfigurationDigest = if ($null -eq $Plan) { $null } else { $Plan.ConfigurationDigest }
        PlanDigest          = if ($null -eq $Plan) { $null } else { $Plan.PlanDigest }
        CommandResults      = @($CommandResults)
    }
}

function Get-ForjaExecutionResultShareableSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Result)

    $safeReasons = @('InvalidConfiguration', 'PlanUnavailable', 'MissingAuthorization', 'ExplicitDenial', 'ExpiredAuthorization', 'AuthorizationSubjectMismatch', 'AuthorizationAlreadyConsumed', 'PlanChangedAfterAuthorization', 'PlanUnavailableBeforeInvocation', 'PlanChangedImmediatelyBeforeInvocation', 'PlanChangedDuringBoundaryObservation', 'AuthorizationNoLongerApplicable:ExpiredAuthorization', 'AuthorizationNoLongerApplicable:AuthorizationAlreadyConsumed', 'SubjectBoundaryBeforeCheck:BoundaryObserverReturnedNoStatus', 'SubjectBoundaryAfterCheck:BoundaryObserverReturnedNoStatus', 'PlanChangedAfterInvocation', 'PlanIdentityUnavailableAfterInvocation', 'WorkingDirectoryUnavailable', 'ExecutableResolutionChanged', 'ExecutableIdentityChanged', 'NativeProcessNotStarted', 'NativeProcessOutcomeUnknown', 'NativeProcessExitedNonZero', 'AuthorizedPlanCompleted')
    $safeReason = if ($Result.Reason -in $safeReasons) { [string]$Result.Reason } else { 'Other' }
    [pscustomobject]@{
        Disclosure          = 'ShareableSummary'
        Outcome             = $Result.Outcome
        ReasonCode          = $safeReason
        ConfigurationDigest = $Result.ConfigurationDigest
        PlanDigest          = $Result.PlanDigest
        CommandResults      = @($Result.CommandResults | ForEach-Object {
            [pscustomobject]@{
                Id              = $_.Id
                ExecutionStatus = $_.ExecutionStatus
                ProcessStarted  = $_.ProcessStarted
                ExitCode        = $_.ExitCode
                StdOutCaptured  = -not [string]::IsNullOrEmpty($_.StdOut)
                StdErrCaptured  = -not [string]::IsNullOrEmpty($_.StdErr)
            }
        })
    }
}

function Invoke-ForjaNativeCommand {
    param([Parameter(Mandatory)]$Command)

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $Command.ResolvedExecutable
    $startInfo.WorkingDirectory = $Command.WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    [void]$startInfo.Environment.Clear()
    foreach ($variable in $Command.Environment) {
        $startInfo.Environment[$variable.Name] = $variable.Value
    }
    foreach ($argument in $Command.Arguments) {
        [void]$startInfo.ArgumentList.Add($argument)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    $processStarted = $false
    $standardOutput = $null
    $standardError = $null
    $startedAtUtc = Get-ForjaUtcNow
    try {
        if (-not $process.Start()) {
            return [pscustomobject]@{
                Id                 = $Command.Id
                ExecutionStatus    = 'NotStarted'
                ProcessStarted     = $false
                ExitCode           = $null
                StartedAtUtc       = $startedAtUtc
                EndedAtUtc         = Get-ForjaUtcNow
                StdOut             = ''
                StdErr             = ''
                StdOutTruncated    = $false
                StdErrTruncated    = $false
                Diagnostic         = 'System.InvalidOperationException: Native process did not start.'
                OutputSensitivity  = 'SensitiveUnreviewed'
            }
        }
        $processStarted = $true
        $standardOutput = $process.StandardOutput.ReadToEndAsync()
        $standardError = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = ConvertTo-ForjaCapturedText -Text $standardOutput.GetAwaiter().GetResult()
        $stderr = ConvertTo-ForjaCapturedText -Text $standardError.GetAwaiter().GetResult()
        [pscustomobject]@{
            Id                 = $Command.Id
            ExecutionStatus    = 'Exited'
            ProcessStarted     = $true
            ExitCode           = $process.ExitCode
            StartedAtUtc       = $startedAtUtc
            EndedAtUtc         = Get-ForjaUtcNow
            StdOut             = $stdout.Text
            StdErr             = $stderr.Text
            StdOutTruncated    = $stdout.Truncated
            StdErrTruncated    = $stderr.Truncated
            Diagnostic         = $null
            OutputSensitivity  = 'SensitiveUnreviewed'
        }
    }
    catch {
        $stdoutText = if ($null -ne $standardOutput -and $standardOutput.IsCompletedSuccessfully) { $standardOutput.GetAwaiter().GetResult() } else { '' }
        $stderrText = if ($null -ne $standardError -and $standardError.IsCompletedSuccessfully) { $standardError.GetAwaiter().GetResult() } else { '' }
        $stdout = ConvertTo-ForjaCapturedText -Text $stdoutText
        $stderr = ConvertTo-ForjaCapturedText -Text $stderrText
        $exitCode = $null
        if ($processStarted) {
            try {
                if ($process.HasExited) { $exitCode = $process.ExitCode }
            }
            catch { }
        }
        [pscustomobject]@{
            Id                 = $Command.Id
            ExecutionStatus    = if ($processStarted) { 'UncertainAfterStart' } else { 'NotStarted' }
            ProcessStarted     = $processStarted
            ExitCode           = $exitCode
            StartedAtUtc       = $startedAtUtc
            EndedAtUtc         = Get-ForjaUtcNow
            StdOut             = $stdout.Text
            StdErr             = $stderr.Text
            StdOutTruncated    = $stdout.Truncated
            StdErrTruncated    = $stderr.Truncated
            Diagnostic         = Get-ForjaExceptionDiagnostic -Exception $_.Exception
            OutputSensitivity  = 'SensitiveUnreviewed'
        }
    }
    finally {
        $process.Dispose()
    }
}

function Invoke-ForjaValidationBoundaryObserver {
    param(
        [AllowNull()][scriptblock]$Observer,
        [Parameter(Mandatory)][string]$Phase,
        [Parameter(Mandatory)]$Command,
        [Parameter(Mandatory)][int]$Index
    )

    if ($null -eq $Observer) {
        return $null
    }
    try {
        $observation = & $Observer ([pscustomobject]@{
            Phase = $Phase
            Index = $Index
            CheckId = [string]$Command.Id
        })
        $hasStatus = $false
        if ($null -ne $observation -and $observation -is [System.Collections.IDictionary]) { $hasStatus = $observation.Contains('Status') -or $observation.Contains('status') }
        elseif ($null -ne $observation) { $hasStatus = $null -ne $observation.PSObject.Properties['Status'] }
        if ($null -eq $observation -or -not $hasStatus) {
            return [pscustomobject]@{ Status = 'Unavailable'; Reason = 'BoundaryObserverReturnedNoStatus'; Diagnostic = $null }
        }
        $status = if ($observation -is [System.Collections.IDictionary]) { if ($observation.Contains('Status')) { $observation.Status } else { $observation.status } } else { $observation.Status }
        if ($status -notin @('Current','Changed','Unavailable','Refused')) { return [pscustomobject]@{ Status = 'Unavailable'; Reason = 'BoundaryObserverMalformedStatus'; Diagnostic = $null } }
        $reason = if ($observation -is [System.Collections.IDictionary]) { if ($observation.Contains('Reason')) { $observation.Reason } elseif ($observation.Contains('reason')) { $observation.reason } else { 'BoundaryObservation' } } elseif ($null -ne $observation.PSObject.Properties['Reason']) { $observation.Reason } else { 'BoundaryObservation' }
        $diagnostic = if ($observation -is [System.Collections.IDictionary]) { if ($observation.Contains('Diagnostic')) { $observation.Diagnostic } else { $null } } elseif ($null -ne $observation.PSObject.Properties['Diagnostic']) { $observation.Diagnostic } else { $null }
        return [pscustomobject]@{ Status = [string]$status; Reason = [string]$reason; Diagnostic = if ($diagnostic -is [string]) { $diagnostic } else { $null } }
    }
    catch {
        return [pscustomobject]@{ Status = 'Unavailable'; Reason = 'BoundaryObserverFailed'; Diagnostic = Get-ForjaExceptionDiagnostic -Exception $_.Exception }
    }
}

function Get-ForjaPlanObservation {
    param(
        [Parameter(Mandatory)][string]$ConfigurationPath,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)]$ExpectedPlan
    )

    try {
        $configuration = Import-ForjaConfiguration -Path $ConfigurationPath
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $configuration -RepositoryRoot $RepositoryRoot -Category $Category
    }
    catch {
        return [pscustomobject]@{
            Status     = 'Unavailable'
            Reason     = 'PlanIdentityUnavailable'
            Plan       = $ExpectedPlan
            Diagnostic = Get-ForjaExceptionDiagnostic -Exception $_.Exception
        }
    }
    if ($plan.ConfigurationDigest -cne $ExpectedPlan.ConfigurationDigest -or $plan.PlanDigest -cne $ExpectedPlan.PlanDigest) {
        return [pscustomobject]@{ Status = 'Changed'; Reason = 'PlanIdentityChanged'; Plan = $plan; Diagnostic = $null }
    }
    $identity = Test-ForjaExecutionPlanCurrent -Plan $plan
    if (-not $identity.IsCurrent) {
        $status = if ($identity.Reason -cin @('ExecutableResolutionChanged', 'WorkingDirectoryUnavailable')) { 'Unavailable' } else { 'Changed' }
        return [pscustomobject]@{ Status = $status; Reason = $identity.Reason; Plan = $plan; Diagnostic = $identity.Detail }
    }
    return [pscustomobject]@{ Status = 'Current'; Reason = 'PlanIdentityCurrent'; Plan = $plan; Diagnostic = $null }
}

function Invoke-ForjaExecutionCore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ConfigurationPath,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][ValidateSet('Code', 'Docs')][string]$Category,
        $Authorization,
        [AllowNull()][scriptblock]$BoundaryObserver,
        [AllowNull()][scriptblock]$CandidateSubjectGuard
    )

    if ($null -ne $BoundaryObserver -and $null -ne $CandidateSubjectGuard) {
        throw [System.ArgumentException]::new('Advisory observation and candidate subject validation cannot be combined.')
    }

    $plan = $null
    try {
        $configuration = Import-ForjaConfiguration -Path $ConfigurationPath
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $configuration -RepositoryRoot $RepositoryRoot -Category $Category
    }
    catch [System.IO.InvalidDataException] {
        return New-ForjaExecutionResult -Outcome 'REFUSED' -Reason 'InvalidConfiguration' -Plan $null -Diagnostic (Get-ForjaExceptionDiagnostic -Exception $_.Exception)
    }
    catch {
        $outcome = if ($_.Exception.Data['ForjaOutcome']) { [string]$_.Exception.Data['ForjaOutcome'] } else { 'BLOCKED' }
        return New-ForjaExecutionResult -Outcome $outcome -Reason 'PlanUnavailable' -Plan $plan -Diagnostic (Get-ForjaExceptionDiagnostic -Exception $_.Exception)
    }

    $authorizationResult = Test-ForjaPlanAuthorization -Authorization $Authorization -Plan $plan -NowUtc (Get-ForjaUtcNow)
    if (-not $authorizationResult.Permitted) {
        return New-ForjaExecutionResult -Outcome $authorizationResult.Outcome -Reason $authorizationResult.Reason -Plan $plan
    }

    if (@($plan.Commands).Count -eq 0) {
        return New-ForjaExecutionResult -Outcome 'BLOCKED' -Reason 'EmptyRequiredCheckSet' -Plan $plan
    }

    $initialObservation = Get-ForjaPlanObservation -ConfigurationPath $ConfigurationPath -RepositoryRoot $RepositoryRoot -Category $Category -ExpectedPlan $plan
    if ($initialObservation.Status -ceq 'Unavailable') {
        return New-ForjaExecutionResult -Outcome 'BLOCKED' -Reason $initialObservation.Reason -Plan $plan -Diagnostic $initialObservation.Diagnostic
    }
    if ($initialObservation.Status -ceq 'Changed') {
        return New-ForjaExecutionResult -Outcome 'REFUSED' -Reason 'PlanChangedAfterAuthorization' -Plan $initialObservation.Plan
    }
    $currentPlan = $initialObservation.Plan
    $authorizationRecheck = Use-ForjaPlanAuthorization -Authorization $Authorization -Plan $currentPlan -NowUtc (Get-ForjaUtcNow)
    if (-not $authorizationRecheck.Permitted) {
        return New-ForjaExecutionResult -Outcome $authorizationRecheck.Outcome -Reason $authorizationRecheck.Reason -Plan $currentPlan
    }

    $results = [System.Collections.Generic.List[object]]::new()
    for ($commandIndex = 0; $commandIndex -lt @($currentPlan.Commands).Count; $commandIndex++) {
        $command = $currentPlan.Commands[$commandIndex]
        $preObservation = Get-ForjaPlanObservation -ConfigurationPath $ConfigurationPath -RepositoryRoot $RepositoryRoot -Category $Category -ExpectedPlan $currentPlan
        if ($preObservation.Status -ceq 'Unavailable') {
            $outcome = if ($results.Count -eq 0) { 'BLOCKED' } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason 'PlanUnavailableBeforeInvocation' -Plan $currentPlan -CommandResults $results.ToArray() -Diagnostic $preObservation.Diagnostic
        }
        if ($preObservation.Status -ceq 'Changed') {
            $outcome = if ($results.Count -eq 0) { 'REFUSED' } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason 'PlanChangedImmediatelyBeforeInvocation' -Plan $preObservation.Plan -CommandResults $results.ToArray()
        }

        $activeAuthorization = Test-ForjaActivePlanAuthorization -Authorization $Authorization -Plan $currentPlan -ExpectedAuthorizationId $authorizationRecheck.AuthorizationId -NowUtc (Get-ForjaUtcNow)
        if (-not $activeAuthorization.Permitted) {
            $outcome = if ($results.Count -eq 0) { $activeAuthorization.Outcome } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason "AuthorizationNoLongerApplicable:$($activeAuthorization.Reason)" -Plan $currentPlan -CommandResults $results.ToArray()
        }

        $boundaryBefore = if ($null -ne $CandidateSubjectGuard) {
            Invoke-ForjaValidationBoundaryObserver -Observer $CandidateSubjectGuard -Phase 'Pre' -Command $command -Index $commandIndex
        }
        else {
            Invoke-ForjaValidationBoundaryObserver -Observer $BoundaryObserver -Phase 'Pre' -Command $command -Index $commandIndex
        }
        if ($null -ne $boundaryBefore -and $boundaryBefore.Status -cne 'Current') {
            $outcome = if ($results.Count -eq 0) {
                if ($boundaryBefore.Status -ceq 'Refused') { 'REFUSED' } else { 'BLOCKED' }
            }
            else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason "SubjectBoundaryBeforeCheck:$($boundaryBefore.Reason)" -Plan $currentPlan -CommandResults $results.ToArray() -Diagnostic $boundaryBefore.Diagnostic
        }

        if ($null -ne $BoundaryObserver -or $null -ne $CandidateSubjectGuard) {
            $postObserverPlan = Get-ForjaPlanObservation -ConfigurationPath $ConfigurationPath -RepositoryRoot $RepositoryRoot -Category $Category -ExpectedPlan $currentPlan
            if ($postObserverPlan.Status -cne 'Current') {
                $outcome = if ($results.Count -eq 0) { 'BLOCKED' } else { 'PARTIAL' }
                return New-ForjaExecutionResult -Outcome $outcome -Reason 'PlanChangedDuringBoundaryObservation' -Plan $currentPlan -CommandResults $results.ToArray() -Diagnostic $postObserverPlan.Diagnostic
            }
            $activeAuthorization = Test-ForjaActivePlanAuthorization -Authorization $Authorization -Plan $currentPlan -ExpectedAuthorizationId $authorizationRecheck.AuthorizationId -NowUtc (Get-ForjaUtcNow)
            if (-not $activeAuthorization.Permitted) {
                $outcome = if ($results.Count -eq 0) { $activeAuthorization.Outcome } else { 'PARTIAL' }
                return New-ForjaExecutionResult -Outcome $outcome -Reason "AuthorizationNoLongerApplicable:$($activeAuthorization.Reason)" -Plan $currentPlan -CommandResults $results.ToArray()
            }
        }

        $hadEstablishedEffects = @($results | Where-Object { $_.ProcessStarted }).Count -gt 0
        $nativeResult = Invoke-ForjaNativeCommand -Command $command
        $results.Add($nativeResult)
        $boundaryAfter = if ($null -ne $CandidateSubjectGuard) {
            Invoke-ForjaValidationBoundaryObserver -Observer $CandidateSubjectGuard -Phase 'Post' -Command $command -Index $commandIndex
        }
        else {
            Invoke-ForjaValidationBoundaryObserver -Observer $BoundaryObserver -Phase 'Post' -Command $command -Index $commandIndex
        }
        if ($null -ne $boundaryAfter -and $boundaryAfter.Status -cne 'Current') {
            $outcome = if ($boundaryAfter.Status -ceq 'Unavailable') { if ($nativeResult.ProcessStarted) { 'UNKNOWN' } else { 'BLOCKED' } } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason "SubjectBoundaryAfterCheck:$($boundaryAfter.Reason)" -Plan $currentPlan -CommandResults $results.ToArray() -Diagnostic $boundaryAfter.Diagnostic
        }
        $postObservation = Get-ForjaPlanObservation -ConfigurationPath $ConfigurationPath -RepositoryRoot $RepositoryRoot -Category $Category -ExpectedPlan $currentPlan
        if ($postObservation.Status -ceq 'Unavailable') {
            return New-ForjaExecutionResult -Outcome 'UNKNOWN' -Reason 'PlanIdentityUnavailableAfterInvocation' -Plan $currentPlan -CommandResults $results.ToArray() -Diagnostic $postObservation.Diagnostic
        }
        if ($postObservation.Status -ceq 'Changed') {
            $outcome = if ($hadEstablishedEffects -or $nativeResult.ProcessStarted) { 'PARTIAL' } else { 'REFUSED' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason 'PlanChangedAfterInvocation' -Plan $postObservation.Plan -CommandResults $results.ToArray()
        }

        if ($nativeResult.ExecutionStatus -ceq 'NotStarted') {
            $outcome = if ($hadEstablishedEffects) { 'PARTIAL' } else { 'FAILED' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason 'NativeProcessNotStarted' -Plan $currentPlan -CommandResults $results.ToArray() -Diagnostic $nativeResult.Diagnostic
        }
        if ($nativeResult.ExecutionStatus -ceq 'UncertainAfterStart') {
            return New-ForjaExecutionResult -Outcome 'UNKNOWN' -Reason 'NativeProcessOutcomeUnknown' -Plan $currentPlan -CommandResults $results.ToArray() -Diagnostic $nativeResult.Diagnostic
        }
        if ($nativeResult.ExitCode -ne 0) {
            $outcome = if ($results.Count -gt 1) { 'PARTIAL' } else { 'UNKNOWN' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason 'NativeProcessExitedNonZero' -Plan $currentPlan -CommandResults $results.ToArray()
        }
    }
    return New-ForjaExecutionResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'AuthorizedPlanCompleted' -Plan $currentPlan -CommandResults $results.ToArray()
}

function Invoke-ForjaAuthorizedPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ConfigurationPath,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][ValidateSet('Code', 'Docs')][string]$Category,
        $Authorization,
        [AllowNull()][scriptblock]$BoundaryObserver
    )

    return Invoke-ForjaExecutionCore -ConfigurationPath $ConfigurationPath -RepositoryRoot $RepositoryRoot -Category $Category -Authorization $Authorization -BoundaryObserver $BoundaryObserver
}

# Internal entry point used only by the candidate-validation module. The guard is
# created by that module from its own subject observation implementation; it is
# deliberately not part of the public authorized-plan API.
function Invoke-ForjaCandidateValidationPlan {
    param(
        [Parameter(Mandatory)][string]$ConfigurationPath,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][ValidateSet('Code', 'Docs')][string]$Category,
        $Authorization,
        [Parameter(Mandatory)][scriptblock]$CandidateSubjectGuard
    )

    return Invoke-ForjaExecutionCore -ConfigurationPath $ConfigurationPath -RepositoryRoot $RepositoryRoot -Category $Category -Authorization $Authorization -CandidateSubjectGuard $CandidateSubjectGuard
}

Export-ModuleMember -Function Invoke-ForjaAuthorizedPlan, Get-ForjaExecutionResultShareableSummary
