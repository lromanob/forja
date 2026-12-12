[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Title,[Parameter(Mandatory=$true)][string]$BodyFile,[switch]$Apply)
. "$PSScriptRoot/Forja.Common.ps1"
$root = Get-ForjaRoot
$config = Get-ForjaConfig -Root $root
$branch = (& git -C $root branch --show-current).Trim()
if ($branch -eq $config.baseBranch -or [string]::IsNullOrWhiteSpace($branch)) {throw 'Must publish from a task branch.'}
if (-not $branch.StartsWith([string]$config.branchPrefix)) {throw 'Branch is outside configured task prefix.'}
Assert-ForjaClean -At $root
$upstream = & git -C $root rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>$null
if ($LASTEXITCODE -ne 0 -or ($upstream -join '').Trim() -cne "origin/$branch") {throw "Push first with: git push -u origin $branch"}
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {throw 'gh CLI required.'}
$existing = & gh pr list --head $branch --state all --limit 2 --json number,url
if ($LASTEXITCODE -ne 0) {throw 'Cannot check for an existing PR.'}
$matches = @($existing | ConvertFrom-Json)
if ($matches.Count -gt 0) {Write-Host "PR already exists: $($matches[0].url)";return}
if (-not (Test-Path -LiteralPath $BodyFile -PathType Leaf)) {throw 'BodyFile missing.'}
Write-Host "Draft PR: $branch => $($config.baseBranch)"
if (-not $Apply) {Write-Host 'PREVIEW ONLY. Re-run with -Apply.';return}
& gh pr create --draft --base $config.baseBranch --head $branch --title $Title --body-file $BodyFile
if ($LASTEXITCODE -ne 0) {throw 'GitHub PR creation failed.'}
