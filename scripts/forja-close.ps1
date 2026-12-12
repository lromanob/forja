[CmdletBinding()]
param([Parameter(Mandatory=$true)][ValidateRange(1,2147483647)][int]$PrNumber,[switch]$Apply)
. "$PSScriptRoot/Forja.Common.ps1"
$root = Get-ForjaRoot
$config = Get-ForjaConfig -Root $root
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {throw 'gh CLI required.'}
$raw = & gh pr view $PrNumber --json number,state,mergedAt,headRefName,headRefOid
if ($LASTEXITCODE -ne 0) {throw 'Cannot inspect PR; no cleanup attempted.'}
$pr = ($raw -join "`n") | ConvertFrom-Json
if ($pr.state -ne 'MERGED' -or -not $pr.mergedAt) {throw 'PR is not merged.'}
$branch = [string]$pr.headRefName
if (-not $branch.StartsWith([string]$config.branchPrefix) -or $branch -eq $config.baseBranch) {throw 'PR branch outside project task convention.'}
$task = $branch.Substring(([string]$config.branchPrefix).Length)
Assert-ForjaTaskId -TaskId $task.ToUpperInvariant() -Config $config
$target = Get-ForjaTarget -Root $root -Config $config -TaskId $task
$sha = (& git -C $root rev-parse --verify "refs/heads/$branch^{commit}" 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace(($sha -join ''))) {throw 'Local task branch missing; inspect manually.'}
$sha = ($sha | Select-Object -First 1).Trim()
if ($sha -ine [string]$pr.headRefOid) {throw 'Branch differs from merged PR head.'}
$registered = @(& git -C $root worktree list --porcelain | Where-Object {$_ -eq "worktree $target" -or $_ -eq "worktree $($target.Replace('\','/'))"})
if ($registered.Count -ne 1) {throw 'Cannot establish exact worktree registration; inspect manually.'}
if (-not (Test-Path -LiteralPath $target -PathType Container)) {throw 'Worktree path missing.'}
Assert-ForjaClean -At $target
# We deliberately refuse ALL ignored/untracked files. Do not force-remove caches by default.
$ignored = @(& git -C $target ls-files --others --ignored --exclude-standard)
if ($LASTEXITCODE -ne 0 -or $ignored.Count -gt 0) {throw 'Ignored/untracked generated files present. Preserve them manually; no forced cleanup.'}
Write-Host "PR #$PrNumber merged; exact branch $branch at $sha"
Write-Host "Worktree: $target"
if (-not $Apply) {Write-Host 'PREVIEW ONLY. Re-run with -Apply.';return}
# Recheck right before deletion.
Assert-ForjaClean -At $target
$again = (& git -C $root rev-parse --verify "refs/heads/$branch^{commit}" 2>$null)
if ($LASTEXITCODE -ne 0 -or ($again -join '').Trim() -ine $sha) {throw 'Branch SHA changed; aborted.'}
& git -C $root worktree remove -- $target
if ($LASTEXITCODE -ne 0) {throw 'Worktree remove failed; inspect exact residual before retry.'}
& git -C $root update-ref -d "refs/heads/$branch" $sha
if ($LASTEXITCODE -ne 0) {throw 'Worktree removed but local branch deletion failed; inspect before retry.'}
Write-Host 'Cleanup complete. No remote branch deletion or merge was performed.'
