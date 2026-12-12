[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$TaskId,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9A-Fa-f]{40}$')][string]$ExpectedBaseCommit,
    [switch]$Apply
)
. "$PSScriptRoot/Forja.Common.ps1"
Assert-ForjaNoAmbientGitOverrides
$root = Get-ForjaRoot
$config = Get-ForjaConfig -Root $root
$identityModule = Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Forja.GitIdentity/Forja.GitIdentity.psm1'
Import-Module $identityModule -Force
Assert-ForjaTaskId -TaskId $TaskId -Config $config
$branch = $config.branchPrefix + $TaskId.ToLowerInvariant()
$target = Get-ForjaTarget -Root $root -Config $config -TaskId $TaskId
$baseRef = 'refs/heads/' + $config.baseBranch
$branchValidation = Test-ForjaGitReferenceName -RepositoryPath $root -Name $branch -Kind Branch
if (-not $branchValidation.IsValid) { throw "REFUSED: invalid task branch identity: $($branchValidation.Reason)" }
$selection = Select-ForjaVerifiedBase -RepositoryPath $root -ExpectedCommit $ExpectedBaseCommit -ExpectedFullReference $baseRef -Mode Pinned
if ($selection.Outcome -ne 'SUCCEEDED_VERIFIED') { throw "$($selection.Outcome): exact base commit was not selected: $($selection.Reason)" }
$branchObservation = Get-ForjaGitReferenceObservation -RepositoryPath $root -FullReference $branchValidation.FullReference -Namespace Heads
if ($branchObservation.Outcome -ne 'SUCCEEDED_VERIFIED') { throw "$($branchObservation.Outcome): branch existence is unavailable: $($branchObservation.Reason)" }
if ($branchObservation.Exists) {throw "REFUSED: branch already exists: $branch"}
$parent = Split-Path -Parent $target
$containment = Test-ForjaPathContainment -ParentPath $parent -CandidatePath $target
if ($containment.Outcome -ne 'SUCCEEDED_VERIFIED') { throw "$($containment.Outcome): unsafe worktree target: $($containment.Reason)" }
if (Test-Path -LiteralPath $target) {throw "Worktree path already exists: $target"}
Write-Host "Branch: $branch"
Write-Host "Base ref policy: $baseRef"
Write-Host "Exact pinned base: $($selection.SelectedCommit)"
Write-Host 'The pinned selection does not claim that a remote base ref is current.'
Write-Host "Worktree: $target"
if (-not $Apply) {Write-Host 'PREVIEW ONLY. Re-run with -Apply.';return}
# Re-establish every mutable local prerequisite immediately before creation.
Assert-ForjaNoAmbientGitOverrides
$selection = Select-ForjaVerifiedBase -RepositoryPath $root -ExpectedCommit $ExpectedBaseCommit -ExpectedFullReference $baseRef -Mode Pinned
if ($selection.Outcome -ne 'SUCCEEDED_VERIFIED') { throw "$($selection.Outcome): exact base commit changed or became unavailable: $($selection.Reason)" }
$branchObservation = Get-ForjaGitReferenceObservation -RepositoryPath $root -FullReference $branchValidation.FullReference -Namespace Heads
if ($branchObservation.Outcome -ne 'SUCCEEDED_VERIFIED' -or $branchObservation.Exists) { throw 'REFUSED: branch state changed; no worktree was created.' }
if (Test-Path -LiteralPath $target) { throw 'REFUSED: worktree target appeared; no worktree was created.' }
New-Item -ItemType Directory -Force -Path $parent | Out-Null
& git -C $root worktree add --no-track -b $branch -- $target $selection.SelectedCommit
if ($LASTEXITCODE -ne 0) {throw 'Git worktree add failed; inspect registration before retry.'}
Write-Host 'Created. Check branch and status before editing.'
