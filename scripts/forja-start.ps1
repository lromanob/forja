[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$TaskId,[switch]$Apply)
. "$PSScriptRoot/Forja.Common.ps1"
$root = Get-ForjaRoot
$config = Get-ForjaConfig -Root $root
Assert-ForjaTaskId -TaskId $TaskId -Config $config
$branch = $config.branchPrefix + $TaskId.ToLowerInvariant()
$target = Get-ForjaTarget -Root $root -Config $config -TaskId $TaskId
$base = 'origin/' + $config.baseBranch
$sha = & git -C $root rev-parse --verify "$base^{commit}" 2>$null
if ($LASTEXITCODE -ne 0) {throw "Missing $base. Fetch explicitly first."}
& git -C $root show-ref --verify --quiet "refs/heads/$branch"
if ($LASTEXITCODE -eq 0) {throw "Branch already exists: $branch"}
if (Test-Path -LiteralPath $target) {throw "Worktree path already exists: $target"}
Write-Host "Branch: $branch"
Write-Host "Base: $base ($sha)"
Write-Host "Worktree: $target"
if (-not $Apply) {Write-Host 'PREVIEW ONLY. Re-run with -Apply.';return}
$parent = Split-Path -Parent $target
New-Item -ItemType Directory -Force -Path $parent | Out-Null
& git -C $root worktree add --no-track -b $branch $target $base
if ($LASTEXITCODE -ne 0) {throw 'Git worktree add failed; inspect registration before retry.'}
Write-Host 'Created. Check branch and status before editing.'
