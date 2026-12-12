Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-ForjaCanonicalValue {
    [CmdletBinding()]
    param([Parameter(Mandatory, ValueFromPipeline)]$InputObject)

    process {
        if ($null -eq $InputObject) {
            return $null
        }

        if ($InputObject -is [System.Collections.IDictionary]) {
            $ordered = [ordered]@{}
            foreach ($key in @($InputObject.Keys | Sort-Object -CaseSensitive)) {
                $ordered[[string]$key] = ConvertTo-ForjaCanonicalValue -InputObject $InputObject[$key]
            }
            return $ordered
        }

        if ($InputObject -is [pscustomobject]) {
            $ordered = [ordered]@{}
            foreach ($property in @($InputObject.PSObject.Properties | Sort-Object Name -CaseSensitive)) {
                $ordered[$property.Name] = ConvertTo-ForjaCanonicalValue -InputObject $property.Value
            }
            return $ordered
        }

        if ($InputObject -is [System.Collections.IEnumerable] -and $InputObject -isnot [string]) {
            return @($InputObject | ForEach-Object { ConvertTo-ForjaCanonicalValue -InputObject $_ })
        }

        return $InputObject
    }
}

function ConvertTo-ForjaCanonicalJson {
    [CmdletBinding()]
    param([Parameter(Mandatory, ValueFromPipeline)]$InputObject)

    process {
        $canonical = ConvertTo-ForjaCanonicalValue -InputObject $InputObject
        return ($canonical | ConvertTo-Json -Depth 100 -Compress -EscapeHandling EscapeNonAscii)
    }
}

function Get-ForjaSha256 {
    [CmdletBinding(DefaultParameterSetName = 'Text')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Text')][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string]$Path
    )

    if ($PSCmdlet.ParameterSetName -eq 'Path') {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
            throw [System.IO.FileNotFoundException]::new("Cannot identify missing file: $Path", $Path)
        }
        return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    }

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $hash = [System.Security.Cryptography.SHA256]::HashData($bytes)
    return [Convert]::ToHexString($hash).ToLowerInvariant()
}

function Get-ForjaObjectIdentity {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$InputObject)

    return Get-ForjaSha256 -Text (ConvertTo-ForjaCanonicalJson -InputObject $InputObject)
}

Export-ModuleMember -Function ConvertTo-ForjaCanonicalJson, Get-ForjaSha256, Get-ForjaObjectIdentity
