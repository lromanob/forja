Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'Forja.Configuration.psm1')
Import-Module (Join-Path $PSScriptRoot 'Forja.Plan.psm1')
Import-Module (Join-Path $PSScriptRoot 'Forja.Trust.psm1')

function New-ForjaExecutionResult {
    param(
        [Parameter(Mandatory)][string]$Outcome,
        [Parameter(Mandatory)][string]$Reason,
        $Plan,
        [object[]]$CommandResults = @()
    )

    [pscustomobject]@{
        Outcome             = $Outcome
        Reason              = $Reason
        ConfigurationDigest = if ($null -eq $Plan) { $null } else { $Plan.ConfigurationDigest }
        PlanDigest          = if ($null -eq $Plan) { $null } else { $Plan.PlanDigest }
        CommandResults      = @($CommandResults)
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
    try {
        if (-not $process.Start()) {
            throw [System.InvalidOperationException]::new("Native process did not start: $($Command.Id)")
        }
        $standardOutput = $process.StandardOutput.ReadToEndAsync()
        $standardError = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        [pscustomobject]@{
            Id       = $Command.Id
            ExitCode = $process.ExitCode
            StdOut   = $standardOutput.GetAwaiter().GetResult()
            StdErr   = $standardError.GetAwaiter().GetResult()
        }
    }
    finally {
        $process.Dispose()
    }
}

function Invoke-ForjaAuthorizedPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ConfigurationPath,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][ValidateSet('Code', 'Docs')][string]$Category,
        $Authorization
    )

    $plan = $null
    try {
        $configuration = Import-ForjaConfiguration -Path $ConfigurationPath
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $configuration -RepositoryRoot $RepositoryRoot -Category $Category
    }
    catch [System.IO.InvalidDataException] {
        return New-ForjaExecutionResult -Outcome 'REFUSED' -Reason "InvalidConfiguration: $($_.Exception.Message)" -Plan $null
    }
    catch {
        $outcome = if ($_.Exception.Data['ForjaOutcome']) { [string]$_.Exception.Data['ForjaOutcome'] } else { 'BLOCKED' }
        return New-ForjaExecutionResult -Outcome $outcome -Reason "PlanUnavailable: $($_.Exception.Message)" -Plan $plan
    }

    $authorizationResult = Test-ForjaPlanAuthorization -Authorization $Authorization -Plan $plan
    if (-not $authorizationResult.Permitted) {
        return New-ForjaExecutionResult -Outcome $authorizationResult.Outcome -Reason $authorizationResult.Reason -Plan $plan
    }

    try {
        $currentConfiguration = Import-ForjaConfiguration -Path $ConfigurationPath
        $currentPlan = New-ForjaExecutionPlan -ConfigurationRecord $currentConfiguration -RepositoryRoot $RepositoryRoot -Category $Category
    }
    catch [System.IO.InvalidDataException] {
        return New-ForjaExecutionResult -Outcome 'REFUSED' -Reason "ConfigurationChangedOrInvalid: $($_.Exception.Message)" -Plan $plan
    }
    catch {
        return New-ForjaExecutionResult -Outcome 'BLOCKED' -Reason "PlanRecheckUnavailable: $($_.Exception.Message)" -Plan $plan
    }
    if ($currentPlan.ConfigurationDigest -cne $plan.ConfigurationDigest -or $currentPlan.PlanDigest -cne $plan.PlanDigest) {
        return New-ForjaExecutionResult -Outcome 'REFUSED' -Reason 'PlanChangedAfterAuthorization' -Plan $currentPlan
    }
    $authorizationRecheck = Use-ForjaPlanAuthorization -Authorization $Authorization -Plan $currentPlan
    if (-not $authorizationRecheck.Permitted) {
        return New-ForjaExecutionResult -Outcome $authorizationRecheck.Outcome -Reason $authorizationRecheck.Reason -Plan $currentPlan
    }

    $results = [System.Collections.Generic.List[object]]::new()
    foreach ($command in $currentPlan.Commands) {
        try {
            $latestConfiguration = Import-ForjaConfiguration -Path $ConfigurationPath
            $latestPlan = New-ForjaExecutionPlan -ConfigurationRecord $latestConfiguration -RepositoryRoot $RepositoryRoot -Category $Category
        }
        catch {
            $outcome = if ($results.Count -eq 0) { 'REFUSED' } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason "ConfigurationOrPlanRecheckFailed: $($_.Exception.Message)" -Plan $currentPlan -CommandResults $results.ToArray()
        }
        if ($latestPlan.ConfigurationDigest -cne $currentPlan.ConfigurationDigest -or $latestPlan.PlanDigest -cne $currentPlan.PlanDigest) {
            $outcome = if ($results.Count -eq 0) { 'REFUSED' } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason 'PlanChangedImmediatelyBeforeInvocation' -Plan $latestPlan -CommandResults $results.ToArray()
        }
        $currentIdentity = Test-ForjaExecutionPlanCurrent -Plan $currentPlan
        if (-not $currentIdentity.IsCurrent) {
            $outcome = if ($results.Count -eq 0) { 'REFUSED' } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason $currentIdentity.Reason -Plan $currentPlan -CommandResults $results.ToArray()
        }
        try {
            $nativeResult = Invoke-ForjaNativeCommand -Command $command
            $results.Add($nativeResult)
        }
        catch {
            $failure = [pscustomobject]@{ Id = $command.Id; ExitCode = $null; StdOut = ''; StdErr = $_.Exception.Message }
            $results.Add($failure)
            $outcome = if ($results.Count -eq 1) { 'FAILED' } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason 'NativeInvocationFailed' -Plan $currentPlan -CommandResults $results.ToArray()
        }
        if ($nativeResult.ExitCode -ne 0) {
            $outcome = if ($results.Count -eq 1) { 'FAILED' } else { 'PARTIAL' }
            return New-ForjaExecutionResult -Outcome $outcome -Reason 'NativeProcessExitedNonZero' -Plan $currentPlan -CommandResults $results.ToArray()
        }
    }
    return New-ForjaExecutionResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'AuthorizedPlanCompleted' -Plan $currentPlan -CommandResults $results.ToArray()
}

Export-ModuleMember -Function Invoke-ForjaAuthorizedPlan
