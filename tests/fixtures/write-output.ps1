[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$StandardOutput,
    [Parameter(Mandatory)][string]$StandardError
)

[Console]::Out.WriteLine($StandardOutput)
[Console]::Error.WriteLine($StandardError)
