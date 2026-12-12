[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$DestinationPath
)

[System.IO.File]::Copy($SourcePath, $DestinationPath, $true)
