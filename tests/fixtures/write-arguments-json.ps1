[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(ValueFromRemainingArguments)][AllowEmptyString()][string[]]$Values
)

$json = ConvertTo-Json -InputObject ([string[]]@($Values)) -Compress
[System.IO.File]::WriteAllText($OutputPath, $json, [System.Text.UTF8Encoding]::new($false))
