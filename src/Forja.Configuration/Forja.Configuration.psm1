Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'Forja.Identity.psm1')

function New-ForjaConfigurationError {
    param([string]$Message)

    return [System.IO.InvalidDataException]::new($Message)
}

function Assert-ForjaNoDuplicateJsonKeys {
    param(
        [Parameter(Mandatory)][System.Text.Json.JsonElement]$Element,
        [string]$JsonPath = '$'
    )

    if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
        $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $names.Add($property.Name)) {
                throw (New-ForjaConfigurationError "Duplicate or ambiguous JSON key at ${JsonPath}: $($property.Name)")
            }
            Assert-ForjaNoDuplicateJsonKeys -Element $property.Value -JsonPath "$JsonPath.$($property.Name)"
        }
    }
    elseif ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
        $index = 0
        foreach ($item in $Element.EnumerateArray()) {
            Assert-ForjaNoDuplicateJsonKeys -Element $item -JsonPath "${JsonPath}[$index]"
            $index++
        }
    }
}

function Assert-ForjaObjectKeys {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Object,
        [Parameter(Mandatory)][string[]]$Allowed,
        [string[]]$Required = @(),
        [Parameter(Mandatory)][string]$JsonPath
    )

    foreach ($key in $Object.Keys) {
        if ($Allowed -cnotcontains [string]$key) {
            throw (New-ForjaConfigurationError "Unexpected field at ${JsonPath}: $key")
        }
    }
    foreach ($key in $Required) {
        if (-not $Object.Contains($key)) {
            throw (New-ForjaConfigurationError "Missing required field: $JsonPath.$key")
        }
    }
}

function Assert-ForjaString {
    param(
        $Value,
        [Parameter(Mandatory)][string]$JsonPath,
        [int]$MinimumLength = 1,
        [int]$MaximumLength = 4096,
        [string]$Pattern
    )

    if ($Value -isnot [string]) {
        throw (New-ForjaConfigurationError "Expected a string at $JsonPath.")
    }
    if ($Value.Length -lt $MinimumLength -or $Value.Length -gt $MaximumLength -or [string]::IsNullOrWhiteSpace($Value)) {
        throw (New-ForjaConfigurationError "String length is invalid at $JsonPath.")
    }
    if ($Pattern -and $Value -cnotmatch $Pattern) {
        throw (New-ForjaConfigurationError "String value is invalid at $JsonPath.")
    }
}

function Assert-ForjaNoNul {
    param(
        [AllowEmptyString()][string]$Value,
        [Parameter(Mandatory)][string]$JsonPath
    )

    if ($Value.Contains([char]0)) {
        throw (New-ForjaConfigurationError "Embedded NUL characters are not supported at $JsonPath.")
    }
}

function Assert-ForjaConfigurationV2 {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Configuration)

    Assert-ForjaObjectKeys -Object $Configuration -Allowed @('schemaVersion', 'projectName', 'task', 'repository', 'checks') -Required @('schemaVersion', 'projectName', 'task', 'repository', 'checks') -JsonPath '$'
    if ($Configuration.schemaVersion -isnot [long] -and $Configuration.schemaVersion -isnot [int]) {
        throw (New-ForjaConfigurationError 'Expected an integer at $.schemaVersion.')
    }
    if ($Configuration.schemaVersion -ne 2) {
        throw (New-ForjaConfigurationError "Unsupported schemaVersion: $($Configuration.schemaVersion). Only version 2 is supported.")
    }
    Assert-ForjaString -Value $Configuration.projectName -JsonPath '$.projectName' -MaximumLength 128

    if ($Configuration.task -isnot [System.Collections.IDictionary]) {
        throw (New-ForjaConfigurationError 'Expected an object at $.task.')
    }
    Assert-ForjaObjectKeys -Object $Configuration.task -Allowed @('idPattern', 'branchPrefix') -Required @('idPattern', 'branchPrefix') -JsonPath '$.task'
    Assert-ForjaString -Value $Configuration.task.idPattern -JsonPath '$.task.idPattern' -MaximumLength 256
    try { [void][regex]::new($Configuration.task.idPattern) }
    catch { throw (New-ForjaConfigurationError 'Invalid regular expression at $.task.idPattern.') }
    Assert-ForjaString -Value $Configuration.task.branchPrefix -JsonPath '$.task.branchPrefix' -MaximumLength 128 -Pattern '^[A-Za-z0-9._/-]+/$'

    if ($Configuration.repository -isnot [System.Collections.IDictionary]) {
        throw (New-ForjaConfigurationError 'Expected an object at $.repository.')
    }
    Assert-ForjaObjectKeys -Object $Configuration.repository -Allowed @('baseBranch', 'worktreeDirectory') -Required @('baseBranch', 'worktreeDirectory') -JsonPath '$.repository'
    Assert-ForjaString -Value $Configuration.repository.baseBranch -JsonPath '$.repository.baseBranch' -MaximumLength 256 -Pattern '^[A-Za-z0-9._/-]+$'
    Assert-ForjaString -Value $Configuration.repository.worktreeDirectory -JsonPath '$.repository.worktreeDirectory' -MaximumLength 512

    if ($Configuration.checks -isnot [System.Collections.IDictionary]) {
        throw (New-ForjaConfigurationError 'Expected an object at $.checks.')
    }
    Assert-ForjaObjectKeys -Object $Configuration.checks -Allowed @('Code', 'Docs') -Required @('Code', 'Docs') -JsonPath '$.checks'

    $allCheckIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($category in @('Code', 'Docs')) {
        $commands = $Configuration.checks[$category]
        if ($commands -isnot [System.Array]) {
            throw (New-ForjaConfigurationError "Expected an array at $.checks.$category.")
        }
        if ($commands.Count -gt 64) {
            throw (New-ForjaConfigurationError "Too many commands at $.checks.$category; maximum is 64.")
        }
        for ($commandIndex = 0; $commandIndex -lt $commands.Count; $commandIndex++) {
            $command = $commands[$commandIndex]
            $commandPath = "$.checks.${category}[$commandIndex]"
            if ($command -isnot [System.Collections.IDictionary]) {
                throw (New-ForjaConfigurationError "Expected an object at $commandPath; legacy command strings are not supported.")
            }
            Assert-ForjaObjectKeys -Object $command -Allowed @('id', 'executable', 'arguments', 'workingDirectory', 'environment') -Required @('id', 'executable', 'arguments', 'workingDirectory', 'environment') -JsonPath $commandPath
            Assert-ForjaString -Value $command.id -JsonPath "$commandPath.id" -MaximumLength 64 -Pattern '^[a-z][a-z0-9.-]*$'
            if (-not $allCheckIds.Add($command.id)) {
                throw (New-ForjaConfigurationError "Duplicate check identifier: $($command.id)")
            }

            if ($command.executable -isnot [System.Collections.IDictionary]) {
                throw (New-ForjaConfigurationError "Expected an object at $commandPath.executable.")
            }
            Assert-ForjaObjectKeys -Object $command.executable -Allowed @('name', 'resolution') -Required @('name', 'resolution') -JsonPath "$commandPath.executable"
            Assert-ForjaString -Value $command.executable.name -JsonPath "$commandPath.executable.name" -MaximumLength 1024
            Assert-ForjaNoNul -Value $command.executable.name -JsonPath "$commandPath.executable.name"
            if ($command.executable.resolution -isnot [string] -or @('absolute', 'path') -cnotcontains $command.executable.resolution) {
                throw (New-ForjaConfigurationError "Unsupported executable resolution at $commandPath.executable.resolution.")
            }

            if ($command.arguments -isnot [System.Array]) {
                throw (New-ForjaConfigurationError "Expected an array at $commandPath.arguments; command strings are not supported.")
            }
            if ($command.arguments.Count -gt 128) {
                throw (New-ForjaConfigurationError "Too many arguments at $commandPath.arguments; maximum is 128.")
            }
            for ($argumentIndex = 0; $argumentIndex -lt $command.arguments.Count; $argumentIndex++) {
                if ($command.arguments[$argumentIndex] -isnot [string] -or $command.arguments[$argumentIndex].Length -gt 4096) {
                    throw (New-ForjaConfigurationError "Expected a string of at most 4096 characters at $commandPath.arguments[$argumentIndex].")
                }
                Assert-ForjaNoNul -Value $command.arguments[$argumentIndex] -JsonPath "$commandPath.arguments[$argumentIndex]"
            }

            if ($command.workingDirectory -isnot [string] -or $command.workingDirectory -cne 'repositoryRoot') {
                throw (New-ForjaConfigurationError "workingDirectory must be 'repositoryRoot' at $commandPath.workingDirectory.")
            }

            if ($command.environment -isnot [System.Collections.IDictionary]) {
                throw (New-ForjaConfigurationError "Expected an object at $commandPath.environment.")
            }
            Assert-ForjaObjectKeys -Object $command.environment -Allowed @('inherit', 'variables') -Required @('inherit', 'variables') -JsonPath "$commandPath.environment"
            if ($command.environment.inherit -isnot [bool] -or $command.environment.inherit) {
                throw (New-ForjaConfigurationError "environment.inherit must be false at $commandPath.environment.inherit.")
            }
            if ($command.environment.variables -isnot [System.Array] -or $command.environment.variables.Count -gt 64) {
                throw (New-ForjaConfigurationError "environment.variables must be an array with at most 64 items at $commandPath.environment.variables.")
            }
            $variableNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            for ($variableIndex = 0; $variableIndex -lt $command.environment.variables.Count; $variableIndex++) {
                $variable = $command.environment.variables[$variableIndex]
                $variablePath = "$commandPath.environment.variables[$variableIndex]"
                if ($variable -isnot [System.Collections.IDictionary]) {
                    throw (New-ForjaConfigurationError "Expected an object at $variablePath.")
                }
                Assert-ForjaObjectKeys -Object $variable -Allowed @('name', 'value') -Required @('name', 'value') -JsonPath $variablePath
                Assert-ForjaString -Value $variable.name -JsonPath "$variablePath.name" -MaximumLength 128 -Pattern '^[A-Za-z_][A-Za-z0-9_]*$'
                if (-not $variableNames.Add($variable.name)) {
                    throw (New-ForjaConfigurationError "Duplicate environment variable at ${commandPath}: $($variable.name)")
                }
                if ($variable.value -isnot [string] -or $variable.value.Length -gt 4096) {
                    throw (New-ForjaConfigurationError "Expected a string of at most 4096 characters at $variablePath.value.")
                }
                Assert-ForjaNoNul -Value $variable.value -JsonPath "$variablePath.value"
            }
        }
    }
}

function Import-ForjaConfiguration {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $resolvedPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
        throw [System.IO.FileNotFoundException]::new("Configuration file not found: $resolvedPath", $resolvedPath)
    }
    $jsonText = Get-Content -Raw -LiteralPath $resolvedPath
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($jsonText)
    }
    catch {
        throw (New-ForjaConfigurationError "Malformed JSON in configuration: $($_.Exception.Message)")
    }
    try {
        Assert-ForjaNoDuplicateJsonKeys -Element $document.RootElement
        if ($document.RootElement.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) {
            throw (New-ForjaConfigurationError 'The configuration root must be an object.')
        }
    }
    finally {
        $document.Dispose()
    }

    try {
        $configuration = ConvertFrom-Json -InputObject $jsonText -AsHashtable -Depth 100 -DateKind String
    }
    catch {
        throw (New-ForjaConfigurationError "Unable to parse configuration: $($_.Exception.Message)")
    }
    Assert-ForjaConfigurationV2 -Configuration $configuration

    [pscustomobject]@{
        Path                = $resolvedPath
        Configuration       = $configuration
        ConfigurationDigest = Get-ForjaObjectIdentity -InputObject $configuration
        SchemaVersion       = 2
    }
}

Export-ModuleMember -Function Import-ForjaConfiguration
