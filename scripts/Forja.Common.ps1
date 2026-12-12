Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-ForjaNoAmbientGitOverrides {
    $overrideNames = @(
        'GIT_DIR',
        'GIT_WORK_TREE',
        'GIT_COMMON_DIR',
        'GIT_INDEX_FILE',
        'GIT_OBJECT_DIRECTORY',
        'GIT_ALTERNATE_OBJECT_DIRECTORIES',
        'GIT_NAMESPACE',
        'GIT_CEILING_DIRECTORIES',
        'GIT_DISCOVERY_ACROSS_FILESYSTEM',
        'GIT_CONFIG_COUNT',
        'GIT_CONFIG_PARAMETERS',
        'GIT_CONFIG_SYSTEM',
        'GIT_CONFIG_GLOBAL',
        'GIT_CONFIG_NOSYSTEM',
        'GIT_SSH',
        'GIT_SSH_COMMAND',
        'GIT_PROXY_COMMAND',
        'GIT_HTTP_PROXY_AUTHMETHOD',
        'GIT_SSL_NO_VERIFY'
    )
    $present = @($overrideNames | Where-Object { -not [string]::IsNullOrWhiteSpace([System.Environment]::GetEnvironmentVariable($_)) })
    $present += @([System.Environment]::GetEnvironmentVariables().Keys | Where-Object { [string]$_ -match '\AGIT_CONFIG_(KEY|VALUE)_[0-9]+\z' })
    if ($present.Count -gt 0) {
        throw "REFUSED: ambient Git repository overrides are not supported: $($present -join ', ')"
    }
}

function Get-ForjaRoot {
    $root = (& git -C $PSScriptRoot rev-parse --show-toplevel 2>$null)
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace(($root -join ''))) { throw 'FORJA scripts must be inside a Git repository.' }
    return ($root | Select-Object -First 1).Trim()
}
function Get-ForjaConfig {
    param([string]$Root)
    $path = Join-Path $Root 'forja.config.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing config: $path" }
    $config = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
    if ($config.schemaVersion -ne 1) { throw 'Unsupported config version.' }
    if ([string]::IsNullOrWhiteSpace($config.baseBranch) -or $config.baseBranch -notmatch '^[A-Za-z0-9._/-]+$') { throw 'Invalid baseBranch.' }
    if ([string]::IsNullOrWhiteSpace($config.branchPrefix) -or $config.branchPrefix -notmatch '^[A-Za-z0-9._/-]+/$') { throw 'Invalid branchPrefix.' }
    if ([string]::IsNullOrWhiteSpace($config.taskIdPattern)) { throw 'Missing taskIdPattern.' }
    [void][regex]::new($config.taskIdPattern)
    if ([string]::IsNullOrWhiteSpace($config.worktreeDirectory)) { throw 'Missing worktreeDirectory.' }
    return $config
}
function Assert-ForjaTaskId {
    param([string]$TaskId,$Config)
    if (-not [regex]::IsMatch($TaskId,$Config.taskIdPattern)) { throw "Task ID does not match configured pattern: $TaskId" }
    if ($TaskId.Contains('/') -or $TaskId.Contains('\')) { throw 'Task ID cannot contain paths.' }
}
function Get-ForjaTarget {
    param([string]$Root,$Config,[string]$TaskId)
    $parent = [System.IO.Path]::GetFullPath((Join-Path $Root $Config.worktreeDirectory))
    $target = [System.IO.Path]::GetFullPath((Join-Path $parent $TaskId.ToLowerInvariant()))
    if (-not $target.StartsWith($parent.TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar,[System.StringComparison]::OrdinalIgnoreCase)) {throw 'Worktree target escaped configured parent.'}
    return $target
}
function Assert-ForjaClean {
    param([string]$At)
    $dirty = @(& git -C $At status --porcelain --untracked-files=all)
    if ($LASTEXITCODE -ne 0) {throw 'Unable to inspect Git status.'}
    if ($dirty.Count -gt 0) {throw 'Worktree has changed or untracked files.'}
}
