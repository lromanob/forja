[CmdletBinding()]
param([ValidateSet('Code','Docs')][string]$Mode='Code')
. "$PSScriptRoot/Forja.Common.ps1"
$root = Get-ForjaRoot
$config = Get-ForjaConfig -Root $root
& git -C $root diff --check
if ($LASTEXITCODE -ne 0) {throw 'Unstaged diff check failed.'}
& git -C $root diff --cached --check
if ($LASTEXITCODE -ne 0) {throw 'Staged diff check failed.'}
$commands = @($config.checks.$Mode | Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace([string]$_) })
if ($commands.Count -eq 0) {throw "No '$Mode' validation commands configured. Add commands to forja.config.json before claiming PASS."}
foreach ($command in $commands) {
    Write-Host "Executing configured $Mode check: $command"
    # Config is trusted repository policy. Command execution happens ONLY on explicit invocation.
    Push-Location $root
    try { & ([scriptblock]::Create([string]$command)); if (-not $?) {throw "Check failed: $command"}; if ($LASTEXITCODE -ne 0) {throw "Check exited nonzero: $command"} }
    finally {Pop-Location}
}
Write-Host "PASS: configured $Mode checks completed."
