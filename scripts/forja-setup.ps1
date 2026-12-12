[CmdletBinding()]
param([switch]$Check)
. "$PSScriptRoot/Forja.Common.ps1"
$root = Get-ForjaRoot
$config = Get-ForjaConfig -Root $root
Write-Host "FORJA config: $($config.projectName)"
Write-Host "Base branch: $($config.baseBranch)"
Write-Host "Task branch prefix: $($config.branchPrefix)"
Write-Host "Worktree parent: $($config.worktreeDirectory)"
foreach ($cmd in @('git','gh')) {
    $found = Get-Command $cmd -ErrorAction SilentlyContinue
    Write-Host "$cmd available: $($null -ne $found)"
}
Write-Host "Code commands configured: $(@($config.checks.Code).Count)"
Write-Host "Docs commands configured: $(@($config.checks.Docs).Count)"
if (-not $Check) {Write-Host 'No modifications made. Edit forja.config.json and re-run with -Check.'}
