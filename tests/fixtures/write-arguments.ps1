[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(ValueFromRemainingArguments)][string[]]$Values
)

[System.IO.File]::WriteAllLines($OutputPath, @($Values), [System.Text.UTF8Encoding]::new($false))
