[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$DestinationPath
)

[System.IO.File]::WriteAllText($DestinationPath, [System.IO.File]::ReadAllText($SourcePath), [System.Text.UTF8Encoding]::new($false))
