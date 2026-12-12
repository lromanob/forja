[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$MarkerPath,
    [Parameter(Mandatory)][int]$ExitCode
)

[System.IO.File]::WriteAllText($MarkerPath, 'started', [System.Text.UTF8Encoding]::new($false))
exit $ExitCode
