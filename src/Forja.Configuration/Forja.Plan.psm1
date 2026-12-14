Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'Forja.Identity.psm1')

function New-ForjaPlanError {
    param([string]$Message)

    $exception = [System.InvalidOperationException]::new($Message)
    $exception.Data['ForjaOutcome'] = 'BLOCKED'
    return $exception
}

function Resolve-ForjaExecutable {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ValidateSet('absolute', 'path')][string]$Resolution
    )

    if ($Resolution -eq 'absolute') {
        if (-not [System.IO.Path]::IsPathFullyQualified($Name)) {
            throw (New-ForjaPlanError "Executable resolution is 'absolute', but the path is not absolute: $Name")
        }
        $paths = @([System.IO.Path]::GetFullPath($Name))
    }
    else {
        if ($Name.Contains('/') -or $Name.Contains('\')) {
            throw (New-ForjaPlanError "PATH executable names must not contain directory separators: $Name")
        }
        if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($Name)) {
            throw (New-ForjaPlanError "PATH executable names must not contain wildcard characters: $Name")
        }
        $paths = @(Get-Command -Name $Name -CommandType Application -All -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Source } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
            ForEach-Object { [System.IO.Path]::GetFullPath($_) })
    }

    if ($paths.Count -eq 0) {
        throw (New-ForjaPlanError "Executable could not be resolved: $Name")
    }
    if (-not (Test-Path -LiteralPath $paths[0] -PathType Leaf)) {
        throw (New-ForjaPlanError "Resolved executable is not a file: $($paths[0])")
    }

    [pscustomobject]@{
        Path   = $paths[0]
        Sha256 = Get-ForjaSha256 -Path $paths[0]
    }
}

function Get-ForjaPlanIdentityContent {
    param([Parameter(Mandatory)]$Plan)

    [ordered]@{
        schemaVersion       = 1
        configurationDigest = $Plan.ConfigurationDigest
        category            = $Plan.Category
        repositoryRoot      = $Plan.RepositoryRoot
        commands            = @($Plan.Commands | ForEach-Object {
            [ordered]@{
                id                   = $_.Id
                executableName       = $_.ExecutableName
                executableResolution = $_.ExecutableResolution
                resolvedExecutable   = $_.ResolvedExecutable
                executableSha256     = $_.ExecutableSha256
                arguments            = @($_.Arguments)
                workingDirectory     = $_.WorkingDirectory
                inheritEnvironment   = $false
                environment          = @($_.Environment | ForEach-Object { [ordered]@{ name = $_.Name; value = $_.Value } })
            }
        })
    }
}

function New-ForjaExecutionPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$ConfigurationRecord,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][ValidateSet('Code', 'Docs')][string]$Category
    )

    $resolvedRoot = [System.IO.Path]::GetFullPath($RepositoryRoot)
    if (-not (Test-Path -LiteralPath $resolvedRoot -PathType Container)) {
        throw (New-ForjaPlanError "Repository root is unavailable: $resolvedRoot")
    }
    $configuredCommands = @($ConfigurationRecord.Configuration.checks[$Category])
    if ($configuredCommands.Count -eq 0) {
        throw (New-ForjaPlanError "Executable validation plans must contain at least one check: $Category")
    }

    $commands = foreach ($command in $configuredCommands) {
        $executable = Resolve-ForjaExecutable -Name $command.executable.name -Resolution $command.executable.resolution
        [pscustomobject]@{
            Id                   = $command.id
            ExecutableName       = $command.executable.name
            ExecutableResolution = $command.executable.resolution
            ResolvedExecutable   = $executable.Path
            ExecutableSha256     = $executable.Sha256
            Arguments            = @($command.arguments)
            WorkingDirectory     = $resolvedRoot
            Environment          = @($command.environment.variables | ForEach-Object { [pscustomobject]@{ Name = $_.name; Value = $_.value } })
        }
    }

    $plan = [pscustomobject]@{
        ConfigurationDigest = $ConfigurationRecord.ConfigurationDigest
        Category            = $Category
        RepositoryRoot      = $resolvedRoot
        Commands            = @($commands)
        PlanDigest          = $null
    }
    $plan.PlanDigest = Get-ForjaObjectIdentity -InputObject (Get-ForjaPlanIdentityContent -Plan $plan)
    return $plan
}

function Get-ForjaExecutionPlanPreview {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Plan)

    [pscustomobject]@{
        Disclosure          = 'LocalReviewSensitive'
        ConfigurationDigest = $Plan.ConfigurationDigest
        PlanDigest          = $Plan.PlanDigest
        Category            = $Plan.Category
        Commands            = @($Plan.Commands | ForEach-Object {
            [pscustomobject]@{
                Id                 = $_.Id
                ResolvedExecutable = $_.ResolvedExecutable
                ExecutableSha256   = $_.ExecutableSha256
                Arguments          = @($_.Arguments)
                WorkingDirectory   = $_.WorkingDirectory
                Environment        = @($_.Environment | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Value = '<redacted>' } })
            }
        })
    }
}

function Get-ForjaExecutionPlanShareableSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Plan)

    [pscustomobject]@{
        Disclosure          = 'ShareableSummary'
        ConfigurationDigest = $Plan.ConfigurationDigest
        PlanDigest          = $Plan.PlanDigest
        Category            = $Plan.Category
        Commands            = @($Plan.Commands | ForEach-Object {
            [pscustomobject]@{
                Id                   = $_.Id
                ExecutableResolution = $_.ExecutableResolution
                ExecutableSha256     = $_.ExecutableSha256
                ArgumentCount        = $_.Arguments.Count
                EnvironmentCount     = $_.Environment.Count
            }
        })
    }
}

function Test-ForjaExecutionPlanCurrent {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Plan)

    if (-not (Test-Path -LiteralPath $Plan.RepositoryRoot -PathType Container)) {
        return [pscustomobject]@{ IsCurrent = $false; Reason = 'WorkingDirectoryUnavailable'; Detail = $null }
    }
    foreach ($command in $Plan.Commands) {
        try {
            $current = Resolve-ForjaExecutable -Name $command.ExecutableName -Resolution $command.ExecutableResolution
        }
        catch {
            return [pscustomobject]@{ IsCurrent = $false; Reason = 'ExecutableResolutionChanged'; Detail = $_.Exception.Message }
        }
        if ($current.Path -cne $command.ResolvedExecutable -or $current.Sha256 -cne $command.ExecutableSha256) {
            return [pscustomobject]@{ IsCurrent = $false; Reason = 'ExecutableIdentityChanged'; Detail = $null }
        }
    }
    $currentDigest = Get-ForjaObjectIdentity -InputObject (Get-ForjaPlanIdentityContent -Plan $Plan)
    if ($currentDigest -cne $Plan.PlanDigest) {
        return [pscustomobject]@{ IsCurrent = $false; Reason = 'PlanIdentityChanged'; Detail = $null }
    }
    return [pscustomobject]@{ IsCurrent = $true; Reason = 'Current'; Detail = $null }
}

Export-ModuleMember -Function New-ForjaExecutionPlan, Get-ForjaExecutionPlanPreview, Get-ForjaExecutionPlanShareableSummary, Test-ForjaExecutionPlanCurrent
