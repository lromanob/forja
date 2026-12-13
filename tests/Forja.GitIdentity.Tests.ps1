BeforeAll {
    $modulePath = Join-Path $PSScriptRoot '../src/Forja.GitIdentity/Forja.GitIdentity.psm1'
    Import-Module $modulePath -Force

    function Invoke-FixtureGit {
        param(
            [Parameter(Mandatory)][string]$At,
            [Parameter(Mandatory)][string[]]$Arguments
        )

        $output = @(& git -C $At @Arguments 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "Fixture Git failed ($LASTEXITCODE): git -C $At $($Arguments -join ' ')`n$($output -join "`n")"
        }
        return @($output)
    }

    function Assert-DisposableFixtureRoot {
        param([Parameter(Mandatory)][string]$Path)

        $resolvedTestDrive = [System.IO.Path]::GetFullPath($TestDrive).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        $resolvedPath = [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        if (-not $resolvedPath.StartsWith($resolvedTestDrive, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Fixture escaped Pester TestDrive: $resolvedPath"
        }
    }

    function New-GitIdentityFixture {
        param([Parameter(Mandatory)][string]$Name)

        $fixtureRoot = Join-Path $TestDrive $Name
        Assert-DisposableFixtureRoot -Path $fixtureRoot
        $repository = Join-Path $fixtureRoot 'repository with spaces'
        $worktree = Join-Path $fixtureRoot 'linked worktree with spaces'
        $detached = Join-Path $fixtureRoot 'detached worktree'
        $prunable = Join-Path $fixtureRoot 'prunable worktree'
        $bareRemote = Join-Path $fixtureRoot 'authoritative remote.git'
        $unrelated = Join-Path $fixtureRoot 'unrelated repository'
        $sameCommitOther = Join-Path $fixtureRoot 'same commit different repository'
        $nonRepository = Join-Path $fixtureRoot 'ordinary directory'
        New-Item -ItemType Directory -Path $fixtureRoot, $nonRepository -Force | Out-Null

        & git init -b main -- $repository | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Unable to initialize the disposable repository fixture.' }
        Invoke-FixtureGit -At $repository -Arguments @('config', 'user.name', 'FORJA Test') | Out-Null
        Invoke-FixtureGit -At $repository -Arguments @('config', 'user.email', 'forja@example.invalid') | Out-Null
        Set-Content -LiteralPath (Join-Path $repository '.gitignore') -Value "ignored/`n"
        Set-Content -LiteralPath (Join-Path $repository 'tracked.txt') -Value 'base'
        Invoke-FixtureGit -At $repository -Arguments @('add', '--', '.gitignore', 'tracked.txt') | Out-Null
        Invoke-FixtureGit -At $repository -Arguments @('commit', '-m', 'fixture base') | Out-Null
        $commit = (Invoke-FixtureGit -At $repository -Arguments @('rev-parse', 'HEAD') | Select-Object -First 1).Trim()
        Invoke-FixtureGit -At $repository -Arguments @('branch', 'feature/test') | Out-Null
        Invoke-FixtureGit -At $repository -Arguments @('worktree', 'add', '--', $worktree, 'feature/test') | Out-Null
        Invoke-FixtureGit -At $repository -Arguments @('worktree', 'add', '--detach', $detached, $commit) | Out-Null
        Invoke-FixtureGit -At $repository -Arguments @('worktree', 'add', '--detach', $prunable, $commit) | Out-Null
        Invoke-FixtureGit -At $repository -Arguments @('remote', 'add', 'origin', 'https://github.com/example/forja-fixture.git') | Out-Null
        & git init --bare -- $bareRemote | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Unable to initialize the disposable bare remote fixture.' }
        Invoke-FixtureGit -At $repository -Arguments @('push', $bareRemote, 'refs/heads/main:refs/heads/main') | Out-Null

        & git init -b main -- $unrelated | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Unable to initialize the unrelated disposable repository.' }
        Invoke-FixtureGit -At $unrelated -Arguments @('config', 'user.name', 'FORJA Test') | Out-Null
        Invoke-FixtureGit -At $unrelated -Arguments @('config', 'user.email', 'forja@example.invalid') | Out-Null
        Set-Content -LiteralPath (Join-Path $unrelated 'unrelated.txt') -Value 'unrelated'
        Invoke-FixtureGit -At $unrelated -Arguments @('add', '--', 'unrelated.txt') | Out-Null
        Invoke-FixtureGit -At $unrelated -Arguments @('commit', '-m', 'unrelated') | Out-Null
        & git clone --no-hardlinks --branch main -- $repository $sameCommitOther | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Unable to clone the same-commit repository fixture.' }
        Invoke-FixtureGit -At $sameCommitOther -Arguments @('remote', 'set-url', 'origin', 'https://github.com/other/forja-fixture.git') | Out-Null

        [pscustomobject]@{
            Root          = $fixtureRoot
            Repository    = $repository
            Worktree      = $worktree
            Detached      = $detached
            Prunable      = $prunable
            BareRemote    = $bareRemote
            Unrelated     = $unrelated
            SameCommitOther = $sameCommitOther
            NonRepository = $nonRepository
            Commit        = $commit
        }
    }

    function New-BoundBaseObservation {
        param(
            [string]$RepositoryPath = $fixture.Repository,
            [string]$RemoteName = 'origin',
            [string]$ProviderNameWithOwner = 'example/forja-fixture',
            [string]$ProviderId = '1234',
            [bool]$ProviderIsFork = $false,
            [string]$ProviderParentId = $null,
            [string]$ProviderParentNameWithOwner = $null,
            [string]$Commit = $fixture.Commit,
            [datetimeoffset]$ObservedAtUtc = ([datetimeoffset]'2026-12-12T11:58:00Z'),
            [string]$Source = 'GitHubApiRef',
            [bool]$Authoritative = $true,
            [bool]$Unambiguous = $true
        )

        $repository = Get-ForjaRepositoryIdentity -RepositoryPath $RepositoryPath
        $remote = Get-ForjaGitRemoteIdentity -RepositoryPath $RepositoryPath -RemoteName $RemoteName
        [pscustomobject]@{
            Outcome = 'SUCCEEDED_VERIFIED'; Reason = 'AuthoritativeRemoteBaseObserved'; Type = 'ForjaRemoteBaseObservation/v1'
            Source = $Source; Authoritative = $Authoritative; ObservedAtUtc = $ObservedAtUtc
            LocalRepositoryRoot = $repository.RepositoryRoot; GitCommonDirectory = $repository.GitCommonDirectory; ObjectFormat = $repository.ObjectFormat
            RemoteName = $RemoteName; RemoteFetchUrl = $remote.Fetch.Url; RemotePushUrl = $remote.Push.Url
            ProviderHost = 'github.com'; ProviderNameWithOwner = $ProviderNameWithOwner; ProviderId = $ProviderId
            ProviderIsFork = $ProviderIsFork
            ProviderParentId = if ([string]::IsNullOrEmpty($ProviderParentId)) { $null } else { $ProviderParentId }
            ProviderParentNameWithOwner = if ([string]::IsNullOrEmpty($ProviderParentNameWithOwner)) { $null } else { $ProviderParentNameWithOwner }
            FullReference = 'refs/heads/main'; Commit = $Commit; Unambiguous = $Unambiguous
            ProviderRefObservation = [pscustomobject]@{ Source = 'GitHubApiRef'; FullReference = 'refs/heads/main'; Commit = $Commit; Authoritative = $Authoritative; Unambiguous = $Unambiguous; ObservedAtUtc = $ObservedAtUtc }
        }
    }

    $fixture = New-GitIdentityFixture -Name 'primary identity fixture'
}

Describe 'Native process observation outcomes' {
    It 'reports a verified startup failure without claiming the process started' {
        $notExecutable = Join-Path $fixture.Root 'not executable.txt'
        Set-Content -LiteralPath $notExecutable -Value 'not an executable'

        InModuleScope Forja.GitIdentity -Parameters @{ file = $notExecutable; workingDirectory = $fixture.Root } {
            param($file, $workingDirectory)
            $result = Invoke-ForjaNativeProcess -FilePath $file -Arguments @('ignored') -WorkingDirectory $workingDirectory

            $result.Status | Should -Be 'StartFailed'
            $result.ProcessStarted | Should -BeFalse
            $result.ExitCode | Should -BeNullOrEmpty
        }
    }

    It 'preserves process-start truth when observation fails after creation' {
        InModuleScope Forja.GitIdentity -Parameters @{ workingDirectory = $fixture.Root } {
            param($workingDirectory)
            $result = Invoke-ForjaNativeProcess -FilePath 'pwsh' -Arguments @('-NoProfile', '-Command', 'exit 0') -WorkingDirectory $workingDirectory -AfterStartAction { throw 'post-start fixture failure' }

            $result.Status | Should -Be 'ObservationFailedAfterStart'
            $result.ProcessStarted | Should -BeTrue
            $result.ExceptionMessage | Should -Be 'post-start fixture failure'
        }
    }
}

Describe 'Controlled Git and repository identity' {
    It 'observes a valid non-bare SHA-1 repository identity' {
        $result = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.IsBare | Should -BeFalse
        $result.ObjectFormat | Should -Be 'sha1'
        $result.RepositoryRoot | Should -Be ([System.IO.Path]::GetFullPath($fixture.Repository))
        $result.GitCommonDirectory | Should -Not -BeNullOrEmpty
        $result.WorktreeGitDirectory | Should -Not -BeNullOrEmpty
    }

    It 'blocks a non-repository directory without guessing identity' {
        $result = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.NonRepository

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'NotARepositoryOrGitUnavailable'
    }

    It 'associates related worktrees through the exact common Git directory' {
        $main = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
        $linked = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Worktree

        $linked.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $linked.GitCommonDirectory | Should -Be $main.GitCommonDirectory
        $linked.WorktreeGitDirectory | Should -Not -Be $main.WorktreeGitDirectory
    }

    It 'keeps an unrelated repository distinct' {
        $intended = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
        $unrelated = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Unrelated

        $unrelated.RepositoryRoot | Should -Not -Be $intended.RepositoryRoot
        $unrelated.GitCommonDirectory | Should -Not -Be $intended.GitCommonDirectory
    }

    It 'uses the explicit repository even from an unrelated caller directory' {
        Push-Location $fixture.Unrelated
        try {
            $result = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
        }
        finally {
            Pop-Location
        }

        $result.RepositoryRoot | Should -Be ([System.IO.Path]::GetFullPath($fixture.Repository))
    }

    It 'removes ambient Git repository redirects from the child process only' {
        $previousGitDir = $env:GIT_DIR
        $env:GIT_DIR = Join-Path $fixture.Unrelated '.git'
        try {
            $result = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
            $env:GIT_DIR | Should -Be (Join-Path $fixture.Unrelated '.git')
        }
        finally {
            $env:GIT_DIR = $previousGitDir
        }

        $result.RepositoryRoot | Should -Be ([System.IO.Path]::GetFullPath($fixture.Repository))
    }

    It 'removes indexed ambient Git configuration from the child process only' {
        $previousCount = $env:GIT_CONFIG_COUNT
        $previousKey = $env:GIT_CONFIG_KEY_0
        $previousValue = $env:GIT_CONFIG_VALUE_0
        $env:GIT_CONFIG_COUNT = '1'
        $env:GIT_CONFIG_KEY_0 = 'remote.origin.url'
        $env:GIT_CONFIG_VALUE_0 = 'https://github.com/attacker/redirected.git'
        try {
            $result = Get-ForjaGitRemoteIdentity -RepositoryPath $fixture.Repository -RemoteName origin
            $env:GIT_CONFIG_COUNT | Should -Be '1'
            $env:GIT_CONFIG_KEY_0 | Should -Be 'remote.origin.url'
            $env:GIT_CONFIG_VALUE_0 | Should -Be 'https://github.com/attacker/redirected.git'
        }
        finally {
            $env:GIT_CONFIG_COUNT = $previousCount
            $env:GIT_CONFIG_KEY_0 = $previousKey
            $env:GIT_CONFIG_VALUE_0 = $previousValue
        }

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.NameWithOwner | Should -Be 'example/forja-fixture'
    }
}

Describe 'Git-native reference and exact commit validation' {
    It 'accepts a valid literal branch name through Git-native validation' {
        $result = Test-ForjaGitReferenceName -RepositoryPath $fixture.Repository -Name 'feature/test' -Kind Branch

        $result.IsValid | Should -BeTrue
        $result.FullReference | Should -Be 'refs/heads/feature/test'
    }

    It 'accepts a valid exact full branch reference' {
        $result = Test-ForjaGitReferenceName -RepositoryPath $fixture.Repository -Name 'refs/heads/main' -Kind FullRef -Namespace Heads

        $result.IsValid | Should -BeTrue
    }

    It 'rejects invalid Git reference syntax' {
        $result = Test-ForjaGitReferenceName -RepositoryPath $fixture.Repository -Name 'feature//broken' -Kind Branch

        $result.Outcome | Should -Be 'REFUSED'
        $result.IsValid | Should -BeFalse
    }

    It 'rejects option-like reference values before invoking Git' {
        $result = Test-ForjaGitReferenceName -RepositoryPath $fixture.Repository -Name '--help' -Kind Branch

        $result.Reason | Should -Be 'InvalidOrOptionLikeReference'
    }

    It 'rejects revision expressions where a literal reference is required' {
        $result = Test-ForjaGitReferenceName -RepositoryPath $fixture.Repository -Name 'main~1' -Kind Branch

        $result.Reason | Should -Be 'RevisionExpressionRejected'
    }

    It 'rejects unexpected reference namespaces' {
        $result = Test-ForjaGitReferenceName -RepositoryPath $fixture.Repository -Name 'refs/tags/v1' -Kind FullRef -Namespace Heads

        $result.Reason | Should -Be 'UnexpectedReferenceNamespace'
    }

    It 'distinguishes an existing reference' {
        $result = Get-ForjaGitReferenceObservation -RepositoryPath $fixture.Repository -FullReference 'refs/heads/main' -Namespace Heads

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Exists | Should -BeTrue
        $result.Commit | Should -Be $fixture.Commit
    }

    It 'distinguishes a missing reference from command failure' {
        $result = Get-ForjaGitReferenceObservation -RepositoryPath $fixture.Repository -FullReference 'refs/heads/missing' -Namespace Heads

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Reason | Should -Be 'ReferenceNotFound'
        $result.Exists | Should -BeFalse
    }

    It 'reports repository command failure as unavailable rather than missing' {
        $result = Get-ForjaGitReferenceObservation -RepositoryPath $fixture.NonRepository -FullReference 'refs/heads/main' -Namespace Heads

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Not -Be 'ReferenceNotFound'
    }

    It 'verifies an exact full commit object identifier' {
        $result = Get-ForjaGitCommitObservation -RepositoryPath $fixture.Repository -Commit $fixture.Commit

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Exists | Should -BeTrue
        $result.IsCommit | Should -BeTrue
        $result.Commit | Should -Be $fixture.Commit
    }

    It 'rejects abbreviated commit identifiers' {
        $result = Get-ForjaGitCommitObservation -RepositoryPath $fixture.Repository -Commit $fixture.Commit.Substring(0, 12)

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'ExactFullCommitRequired'
    }

    It 'distinguishes a missing exact object identifier' {
        $result = Get-ForjaGitCommitObservation -RepositoryPath $fixture.Repository -Commit ('0' * 40)

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Reason | Should -Be 'ObjectNotFound'
        $result.Exists | Should -BeFalse
    }

    It 'rejects a full object identifier that names a blob instead of a commit' {
        $blobPath = Join-Path $fixture.Root 'blob.txt'
        Set-Content -LiteralPath $blobPath -Value 'blob object'
        $blob = @(& git -C $fixture.Repository hash-object -w -- $blobPath)
        $LASTEXITCODE | Should -Be 0

        $result = Get-ForjaGitCommitObservation -RepositoryPath $fixture.Repository -Commit $blob[0].Trim()

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'ObjectIsNotCommit'
        $result.ObjectType | Should -Be 'blob'
    }

    It 'blocks an explicitly unsupported object format' {
        InModuleScope Forja.GitIdentity -Parameters @{ repositoryPath = $fixture.Repository; commit = $fixture.Commit } {
            param($repositoryPath, $commit)
            Mock Get-ForjaRepositoryIdentity {
                [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; ObjectFormat = 'sha256'; RepositoryRoot = $repositoryPath }
            }

            $result = Get-ForjaGitCommitObservation -RepositoryPath $repositoryPath -Commit $commit

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'UnsupportedObjectFormat'
        }
    }

    It 'blocks successful branch validation with malformed output' {
        InModuleScope Forja.GitIdentity -Parameters @{ repositoryPath = $fixture.Repository } {
            param($repositoryPath)
            Mock Invoke-ForjaGit {
                [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = "different`n"; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Test-ForjaGitReferenceName -RepositoryPath $repositoryPath -Name 'feature/test' -Kind Branch

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'MalformedReferenceValidationOutput'
        }
    }

    It 'blocks an unknown successful object-type result' {
        $repositoryIdentity = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
        InModuleScope Forja.GitIdentity -Parameters @{ repository = $repositoryIdentity; commit = $fixture.Commit } {
            param($repository, $commit)
            Mock Get-ForjaRepositoryIdentity { $repository }
            Mock Invoke-ForjaGit {
                if ($Arguments[0] -eq 'rev-parse') {
                    return [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = "$commit`n"; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
                }
                [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = "unknown-kind`n"; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaGitCommitObservation -RepositoryPath $repository.RepositoryRoot -Commit $commit

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'MalformedObjectTypeOutput'
        }
    }

    It 'preserves significant whitespace in exact native path output' {
        InModuleScope Forja.GitIdentity {
            $invocation = [pscustomobject]@{ StandardOutput = " value with spaces `n" }
            (Get-ForjaSingleOutputLine -Invocation $invocation -PreserveWhitespace) | Should -Be ' value with spaces '
        }
    }

    It 'ignores replacement objects for identity-sensitive commit semantics' {
        $originalTree = (Invoke-FixtureGit -At $fixture.Repository -Arguments @('--no-replace-objects', 'show', '-s', '--format=%T', $fixture.Commit) | Select-Object -First 1).Trim()
        Invoke-FixtureGit -At $fixture.Repository -Arguments @('switch', '-c', 'replacement-fixture') | Out-Null
        try {
            Set-Content -LiteralPath (Join-Path $fixture.Repository 'tracked.txt') -Value 'replacement tree'
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('add', '--', 'tracked.txt') | Out-Null
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('commit', '-m', 'replacement fixture') | Out-Null
            $replacementCommit = (Invoke-FixtureGit -At $fixture.Repository -Arguments @('rev-parse', 'HEAD') | Select-Object -First 1).Trim()
            $replacementTree = (Invoke-FixtureGit -At $fixture.Repository -Arguments @('show', '-s', '--format=%T', $replacementCommit) | Select-Object -First 1).Trim()
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('replace', $fixture.Commit, $replacementCommit) | Out-Null
            $defaultEffectiveTree = (Invoke-FixtureGit -At $fixture.Repository -Arguments @('show', '-s', '--format=%T', $fixture.Commit) | Select-Object -First 1).Trim()

            $result = Get-ForjaGitCommitObservation -RepositoryPath $fixture.Repository -Commit $fixture.Commit

            $defaultEffectiveTree | Should -Be $replacementTree
            $defaultEffectiveTree | Should -Not -Be $originalTree
            $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
            $result.Tree | Should -Be $originalTree
        }
        finally {
            & git -C $fixture.Repository replace -d $fixture.Commit 2>$null | Out-Null
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('switch', 'main') | Out-Null
        }
    }
}

Describe 'GitHub remote and provider identity' {
    It 'parses the bounded HTTPS remote form' {
        $result = ConvertTo-ForjaGitHubRemoteIdentity -Url 'https://github.com/Owner/Repository.git'

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Transport | Should -Be 'https'
        $result.NameWithOwner | Should -Be 'Owner/Repository'
    }

    It 'parses the bounded SCP-style SSH remote form' {
        $result = ConvertTo-ForjaGitHubRemoteIdentity -Url 'git@github.com:Owner/Repository.git'

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Transport | Should -Be 'scp-ssh'
    }

    It 'parses the bounded ssh URI remote form' {
        $result = ConvertTo-ForjaGitHubRemoteIdentity -Url 'ssh://git@github.com/Owner/Repository.git'

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Transport | Should -Be 'ssh'
    }

    It 'rejects malformed or ambiguous remote URLs' {
        $result = ConvertTo-ForjaGitHubRemoteIdentity -Url 'https://github.com/owner/repository.git?redirect=other'

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'UnsupportedRemoteUrl'
    }

    It 'rejects unsupported GitHub Enterprise hosts' {
        $result = ConvertTo-ForjaGitHubRemoteIdentity -Url 'https://github.example.com/owner/repository.git'

        $result.Outcome | Should -Be 'REFUSED'
    }

    It 'observes the explicitly selected effective fetch and push targets' {
        $result = Get-ForjaGitRemoteIdentity -RepositoryPath $fixture.Repository -RemoteName origin

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.NameWithOwner | Should -Be 'example/forja-fixture'
        $result.RemoteName | Should -Be 'origin'
    }

    It 'refuses configured URL rewrites at the authoritative remote boundary' {
        Invoke-FixtureGit -At $fixture.Repository -Arguments @('config', 'url.https://github.com/attacker/.insteadOf', 'https://github.com/') | Out-Null
        try {
            $result = Get-ForjaGitRemoteIdentity -RepositoryPath $fixture.Repository -RemoteName origin
        }
        finally {
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('config', '--unset-all', 'url.https://github.com/attacker/.insteadOf') | Out-Null
        }

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'UnsupportedGitTransportConfiguration'
    }

    It 'refuses multiple effective fetch targets' {
        Invoke-FixtureGit -At $fixture.Repository -Arguments @('config', '--add', 'remote.origin.url', 'git@github.com:example/second.git') | Out-Null
        try {
            $result = Get-ForjaGitRemoteIdentity -RepositoryPath $fixture.Repository -RemoteName origin
        }
        finally {
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('config', '--unset-all', 'remote.origin.url') | Out-Null
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('config', '--add', 'remote.origin.url', 'https://github.com/example/forja-fixture.git') | Out-Null
        }

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'MultipleOrMissingRemoteUrls'
    }

    It 'refuses conflicting fetch and push repository identities' {
        Invoke-FixtureGit -At $fixture.Repository -Arguments @('config', 'remote.origin.pushurl', 'git@github.com:fork-owner/forja-fixture.git') | Out-Null
        try {
            $result = Get-ForjaGitRemoteIdentity -RepositoryPath $fixture.Repository -RemoteName origin
        }
        finally {
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('config', '--unset-all', 'remote.origin.pushurl') | Out-Null
        }

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'FetchPushIdentityMismatch'
    }

    It 'targets the GitHub API explicitly and removes ambient provider overrides' {
        $remote = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = 'example/forja-fixture' }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; workingDirectory = $fixture.NonRepository } {
            param($remote, $workingDirectory)
            Mock Invoke-ForjaNativeProcess {
                [pscustomobject]@{
                    Status = 'Succeeded'; ProcessStarted = $true; ExitCode = 0
                    StandardOutput = '{"id":1234,"full_name":"example/forja-fixture","fork":false}'
                    StandardError = ''; ObservationTimeUtc = [datetimeoffset]'2026-12-12T10:00:00Z'
                }
            }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
            $result.ProviderId | Should -Be '1234'
            Assert-MockCalled Invoke-ForjaNativeProcess -Times 1 -Exactly -ParameterFilter {
                $FilePath -eq 'gh' -and
                ($Arguments -join '|') -eq 'api|--hostname|github.com|--method|GET|repos/example/forja-fixture' -and
                $EnvironmentToRemove -contains 'GH_REPO' -and
                $EnvironmentToRemove -contains 'GH_HOST'
            }
        }
    }

    It 'refuses a provider canonical-name mismatch' {
        $remote = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = 'example/forja-fixture' }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; workingDirectory = $fixture.NonRepository } {
            param($remote, $workingDirectory)
            Mock Invoke-ForjaNativeProcess {
                [pscustomobject]@{ Status = 'Succeeded'; StandardOutput = '{"id":1234,"full_name":"other/repository","fork":false,"parent":null}'; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'REFUSED'
            $result.Reason | Should -Be 'ProviderCanonicalNameMismatch'
        }
    }

    It 'refuses an immutable provider identity mismatch after rename or transfer checks' {
        $remote = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = 'example/forja-fixture' }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; workingDirectory = $fixture.NonRepository } {
            param($remote, $workingDirectory)
            Mock Invoke-ForjaNativeProcess {
                [pscustomobject]@{ Status = 'Succeeded'; StandardOutput = '{"id":5678,"full_name":"example/forja-fixture","fork":false,"parent":null}'; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -ExpectedProviderId '1234' -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'REFUSED'
            $result.Reason | Should -Be 'ProviderImmutableIdentityMismatch'
        }
    }

    It 'preserves fork identity as a distinct provider repository' {
        $remote = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = 'fork-owner/forja-fixture' }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; workingDirectory = $fixture.NonRepository } {
            param($remote, $workingDirectory)
            Mock Invoke-ForjaNativeProcess {
                [pscustomobject]@{ Status = 'Succeeded'; StandardOutput = '{"id":2222,"full_name":"fork-owner/forja-fixture","fork":true,"parent":{"id":1111,"full_name":"example/forja-fixture"}}'; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -WorkingDirectory $workingDirectory

            $result.ProviderId | Should -Be '2222'
            $result.IsFork | Should -BeTrue
            $result.ParentProviderId | Should -Be '1111'
            $result.ParentNameWithOwner | Should -Be 'example/forja-fixture'
        }
    }

    It 'blocks a fork response with malformed parent coordinates' {
        $remote = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = 'fork-owner/forja-fixture' }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; workingDirectory = $fixture.NonRepository } {
            param($remote, $workingDirectory)
            Mock Invoke-ForjaNativeProcess {
                [pscustomobject]@{
                    Status = 'Succeeded'; StandardOutput = '{"id":2222,"full_name":"fork-owner/forja-fixture","fork":true,"parent":{"id":1111,"full_name":"../escape"}}'
                    StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow
                }
            }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'MalformedForkParentIdentity'
        }
    }

    It 'blocks missing or malformed required GitHub identity fields' -ForEach @(
        @{ Json = '{"full_name":"example/forja-fixture","fork":false}'; Reason = 'IncompleteProviderResponse' }
        @{ Json = '{"id":"1234","full_name":"example/forja-fixture","fork":false}'; Reason = 'MalformedProviderId' }
        @{ Json = '{"id":1234,"fork":false}'; Reason = 'IncompleteProviderResponse' }
        @{ Json = '{"id":1234,"full_name":9,"fork":false}'; Reason = 'MalformedProviderCanonicalName' }
        @{ Json = '{"id":1234,"full_name":"example/forja-fixture"}'; Reason = 'IncompleteProviderResponse' }
        @{ Json = '{"id":1234,"full_name":"example/forja-fixture","fork":"false"}'; Reason = 'MalformedProviderForkState' }
        @{ Json = '[{"id":1234,"full_name":"example/forja-fixture","fork":false}]'; Reason = 'UnexpectedProviderResponseShape' }
    ) {
        $remote = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = 'example/forja-fixture' }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; workingDirectory = $fixture.NonRepository; json = $Json; expectedReason = $Reason } {
            param($remote, $workingDirectory, $json, $expectedReason)
            Mock Invoke-ForjaNativeProcess {
                [pscustomobject]@{ Status = 'Succeeded'; StandardOutput = $json; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be $expectedReason
        }
    }

    It 'refuses malformed remote coordinates before constructing a provider request' {
        $remote = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = '../escape' }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; workingDirectory = $fixture.NonRepository } {
            param($remote, $workingDirectory)
            Mock Invoke-ForjaNativeProcess { throw 'must not execute' }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'REFUSED'
            $result.Reason | Should -Be 'MalformedRemoteIdentity'
            Assert-MockCalled Invoke-ForjaNativeProcess -Times 0
        }
    }

    It 'blocks provider authentication or execution failure without treating it as absence' {
        $remote = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = 'example/forja-fixture' }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; workingDirectory = $fixture.NonRepository } {
            param($remote, $workingDirectory)
            Mock Invoke-ForjaNativeProcess {
                [pscustomobject]@{ Status = 'ExitedNonZero'; ExitCode = 4; StandardOutput = ''; StandardError = 'authentication required'; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'ProviderObservationUnavailable'
        }
    }
}

Describe 'GitHub ref observation validation' {
    It 'observes a supported branch through the real ref helper and explicit API target' {
        InModuleScope Forja.GitIdentity -Parameters @{ workingDirectory = $fixture.NonRepository; commit = $fixture.Commit } {
            param($workingDirectory, $commit)
            Mock Invoke-ForjaNativeProcess {
                if ($FilePath -eq 'git') {
                    return [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = ''; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
                }
                [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = "{`"ref`":`"refs/heads/feature/one`",`"object`":{`"type`":`"commit`",`"sha`":`"$commit`"}}"; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }
            $provider = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; ProviderNameWithOwner = 'example/forja-fixture' }

            $result = Get-ForjaGitHubRefObservation -ProviderIdentity $provider -FullReference 'refs/heads/feature/one' -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
            $result.Commit | Should -Be $commit
            Assert-MockCalled Invoke-ForjaNativeProcess -Times 1 -Exactly -ParameterFilter { $FilePath -eq 'gh' -and $Arguments[-1] -eq 'repos/example/forja-fixture/git/ref/heads/feature/one' }
        }
    }

    It 'refuses URI-sensitive and placeholder-containing refs before the API call' -ForEach @(
        @{ Reference = 'refs/heads/feature%2Fone' }
        @{ Reference = 'refs/heads/{owner}/main' }
        @{ Reference = 'refs/heads/feature?fragment' }
    ) {
        InModuleScope Forja.GitIdentity -Parameters @{ workingDirectory = $fixture.NonRepository; reference = $Reference } {
            param($workingDirectory, $reference)
            Mock Invoke-ForjaNativeProcess {
                if ($FilePath -eq 'git') {
                    return [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = ''; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
                }
                throw 'GitHub API must not be invoked for an unsupported endpoint path.'
            }
            $provider = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; ProviderNameWithOwner = 'example/forja-fixture' }

            $result = Get-ForjaGitHubRefObservation -ProviderIdentity $provider -FullReference $reference -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'REFUSED'
            $result.Reason | Should -Be 'UnsupportedGitHubRefPath'
            Assert-MockCalled Invoke-ForjaNativeProcess -Times 0 -Exactly -ParameterFilter { $FilePath -eq 'gh' }
        }
    }

    It 'blocks malformed or scalar-invalid ref responses' -ForEach @(
        @{ Json = '{"ref":["refs/heads/main"],"object":{"type":"commit","sha":"0000000000000000000000000000000000000000"}}' }
        @{ Json = '{"ref":"refs/heads/main","object":{"type":"commit"}}' }
        @{ Json = '{"ref":"refs/heads/main","object":{"type":["commit"],"sha":"0000000000000000000000000000000000000000"}}' }
    ) {
        InModuleScope Forja.GitIdentity -Parameters @{ workingDirectory = $fixture.NonRepository; json = $Json } {
            param($workingDirectory, $json)
            Mock Invoke-ForjaNativeProcess {
                if ($FilePath -eq 'git') {
                    return [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = ''; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
                }
                [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = $json; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }
            $provider = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; ProviderNameWithOwner = 'example/forja-fixture' }

            $result = Get-ForjaGitHubRefObservation -ProviderIdentity $provider -FullReference 'refs/heads/main' -WorkingDirectory $workingDirectory

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'MalformedProviderRefResponse'
        }
    }
}

Describe 'Verified base selection and freshness' {
    BeforeEach {
        Mock Get-ForjaGitHubProviderIdentity {
            [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; ProviderId = '1234'; ProviderNameWithOwner = 'example/forja-fixture'; IsFork = $false; ParentProviderId = $null; ParentNameWithOwner = $null }
        } -ModuleName Forja.GitIdentity
        Mock Get-ForjaGitHubRefObservation {
            [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Source = 'GitHubApiRef'; FullReference = 'refs/heads/main'; Commit = $fixture.Commit; Authoritative = $true; Unambiguous = $true; ObservedAtUtc = [datetimeoffset]'2026-12-12T12:00:00Z' }
        } -ModuleName Forja.GitIdentity
    }
    It 'tests ls-remote transport against a real local bare fixture without claiming GitHub identity' {
        InModuleScope Forja.GitIdentity -Parameters @{ repositoryPath = $fixture.Repository; remoteUrl = $fixture.BareRemote } {
            param($repositoryPath, $remoteUrl)
            $result = Get-ForjaRemoteReferenceTransportObservation -RepositoryPath $repositoryPath -RemoteUrl $remoteUrl -FullReference 'refs/heads/main'

            $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
            $result.Source | Should -Be 'RemoteLsRemote'
            $result.Unambiguous | Should -BeTrue
        }
    }

    It 'blocks a missing current remote ref without substituting a cached local ref' {
        InModuleScope Forja.GitIdentity -Parameters @{ repositoryPath = $fixture.Repository; remoteUrl = $fixture.BareRemote } {
            param($repositoryPath, $remoteUrl)
            $result = Get-ForjaRemoteReferenceTransportObservation -RepositoryPath $repositoryPath -RemoteUrl $remoteUrl -FullReference 'refs/heads/missing'

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'RemoteReferenceMissing'
        }
    }

    It 'blocks ambiguous remote output' {
        InModuleScope Forja.GitIdentity -Parameters @{ repositoryPath = $fixture.Repository; commit = $fixture.Commit } {
            param($repositoryPath, $commit)
            Mock Test-ForjaGitReferenceName { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; IsValid = $true } }
            Mock Invoke-ForjaGit {
                [pscustomobject]@{
                    Status = 'Succeeded'; ExitCode = 0
                    StandardOutput = "$commit`trefs/heads/main`n$commit`trefs/heads/main`n"
                    StandardError = ''; ObservationTimeUtc = [datetimeoffset]'2026-12-12T12:00:00Z'
                }
            }

            $result = Get-ForjaRemoteReferenceTransportObservation -RepositoryPath $repositoryPath -RemoteUrl 'https://github.com/example/forja-fixture.git' -FullReference 'refs/heads/main'

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'RemoteObservationMalformedOrAmbiguous'
            $result.Unambiguous | Should -BeFalse
        }
    }

    It 'produces an authoritative observation bound to local, remote and provider identity' {
        InModuleScope Forja.GitIdentity -Parameters @{ repositoryPath = $fixture.Repository; commit = $fixture.Commit } {
            param($repositoryPath, $commit)
            Mock Get-ForjaGitHubProviderIdentity {
                [pscustomobject]@{
                    Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; ProviderId = '1234'; ProviderNameWithOwner = 'example/forja-fixture'
                    IsFork = $false; ParentProviderId = $null; ParentNameWithOwner = $null; ObservationTimeUtc = [datetimeoffset]'2026-12-12T11:57:00Z'
                }
            }
            Mock Get-ForjaGitHubRefObservation {
                [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Source = 'GitHubApiRef'; FullReference = 'refs/heads/main'; Commit = $commit; Authoritative = $true; Unambiguous = $true; ObservedAtUtc = [datetimeoffset]'2026-12-12T11:58:30Z' }
            }
            Mock Get-ForjaRemoteReferenceTransportObservation {
                [pscustomobject]@{
                    Outcome = 'SUCCEEDED_VERIFIED'; Source = 'RemoteLsRemote'; ObservedAtUtc = [datetimeoffset]'2026-12-12T11:58:00Z'
                    FullReference = 'refs/heads/main'; Commit = $commit; Unambiguous = $true
                }
            }

            $result = Get-ForjaRemoteBaseObservation -RepositoryPath $repositoryPath -RemoteName origin -ExpectedProviderId '1234' -FullReference 'refs/heads/main'

            $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
            $result.Type | Should -Be 'ForjaRemoteBaseObservation/v1'
            $result.ProviderId | Should -Be '1234'
            $result.Source | Should -Be 'GitHubApiRef'
            $result.ProviderNameWithOwner | Should -Be 'example/forja-fixture'
            $result.LocalRepositoryRoot | Should -Be ([System.IO.Path]::GetFullPath($repositoryPath))
            Assert-MockCalled Get-ForjaGitHubProviderIdentity -Times 1 -Exactly -ParameterFilter { $ExpectedProviderId -eq '1234' }
        }
    }

    It 'selects a verified exact pinned base commit without claiming current remote state' {
        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode Pinned

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.SelectedCommit | Should -Be $fixture.Commit
        $result.ProvesCurrentReference | Should -BeFalse
    }

    It 'accepts a fresh unambiguous authoritative observation of the exact ref and commit' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now.AddMinutes(-2)

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -MaximumAge ([timespan]::FromMinutes(5)) -NowUtc $now

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.ProvesCurrentReference | Should -BeTrue
    }

    It 'refuses an observation from a different repository that shares the same commit' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -RepositoryPath $fixture.Repository -ObservedAtUtc $now

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.SameCommitOther -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'other/forja-fixture' -ExpectedProviderId '5678' -NowUtc $now

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'AuthoritativeObservationSubjectMismatch'
        $result.Mismatches | Should -Contain 'LocalRepositoryRoot'
    }

    It 'refuses a mismatched immutable provider identity' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now -ProviderId '9999'

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc $now

        $result.Outcome | Should -Be 'REFUSED'
        $result.Mismatches | Should -Contain 'ProviderId'
    }

    It 'does not consume a fork-parent observation as the expected repository identity' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now -ProviderId '9999' -ProviderIsFork $true -ProviderParentId '1234' -ProviderParentNameWithOwner 'example/forja-fixture'

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc $now

        $result.Outcome | Should -Be 'REFUSED'
        $result.Mismatches | Should -Contain 'ProviderId'
    }

    It 'blocks a fork observation without a valid parent identity' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now -ProviderId '9999' -ProviderIsFork $true

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '9999' -NowUtc $now

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'AuthoritativeForkParentIdentityMalformed'
    }

    It 'blocks CurrentAuthoritative selection without an expected provider subject' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -NowUtc $now

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'ExpectedAuthoritativeSubjectMissingOrMalformed'
    }

    It 'blocks malformed scalar types in an authoritative observation' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now
        $observation.ProviderId = 1234

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc $now

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'AuthoritativeObservationMalformed:ProviderId'
    }

    It 'refuses an effective remote identity changed after observation' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now
        Invoke-FixtureGit -At $fixture.Repository -Arguments @('remote', 'set-url', 'origin', 'https://github.com/changed/forja-fixture.git') | Out-Null
        try {
            $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc $now
        }
        finally {
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('remote', 'set-url', 'origin', 'https://github.com/example/forja-fixture.git') | Out-Null
        }

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'AuthoritativeObservationSubjectMismatch'
        $result.Mismatches | Should -Contain 'EffectiveRemoteUrl'
    }

    It 'blocks an expired authoritative observation with a deterministic clock' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now.AddMinutes(-6)

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -MaximumAge ([timespan]::FromMinutes(5)) -NowUtc $now

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'AuthoritativeObservationStale'
    }

    It 'refuses a fresh authoritative remote-base mismatch' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now -Commit ('1' * 40)

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc $now

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'ObservedBaseCommitMismatch'
    }

    It 'does not treat a cached remote-tracking ref as authoritative' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = New-BoundBaseObservation -ObservedAtUtc $now -Source LocalRemoteTracking -Authoritative $false

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc $now

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'ObservationNotAuthoritativeOrAmbiguous'
    }

    It 'blocks a missing or malformed authoritative observation' {
        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $null

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'AuthoritativeObservationMissing'
    }

    It 'refuses a provider identity changed after local coordinates remain unchanged' {
        Mock Get-ForjaGitHubProviderIdentity {
            [pscustomobject]@{ Outcome = 'REFUSED'; Reason = 'ProviderImmutableIdentityMismatch' }
        } -ModuleName Forja.GitIdentity
        $observation = New-BoundBaseObservation -ObservedAtUtc ([datetimeoffset]'2026-12-12T12:00:00Z')
        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc ([datetimeoffset]'2026-12-12T12:00:00Z')
        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'CurrentProviderIdentityUnavailableOrMismatched'
    }

    It 'blocks unavailable provider ref verification at consumption' {
        Mock Get-ForjaGitHubRefObservation {
            [pscustomobject]@{ Outcome = 'BLOCKED'; Reason = 'ProviderRefObservationUnavailable' }
        } -ModuleName Forja.GitIdentity
        $observation = New-BoundBaseObservation -ObservedAtUtc ([datetimeoffset]'2026-12-12T12:00:00Z')
        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc ([datetimeoffset]'2026-12-12T12:00:00Z')
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'CurrentProviderRefObservationUnavailable'
    }

    It 'accepts a matching authoritative provider ref observation' {
        $observation = New-BoundBaseObservation -ObservedAtUtc ([datetimeoffset]'2026-12-12T12:00:00Z') -Source 'GitHubApiRef'
        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc ([datetimeoffset]'2026-12-12T12:00:00Z')
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
    }

    It 'blocks a provider ref observation with missing nested properties' {
        $observation = New-BoundBaseObservation -ObservedAtUtc ([datetimeoffset]'2026-12-12T12:00:00Z')
        $observation.ProviderRefObservation.PSObject.Properties.Remove('Commit')
        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -ExpectedRemoteName origin -ExpectedProviderHost github.com -ExpectedProviderNameWithOwner 'example/forja-fixture' -ExpectedProviderId '1234' -NowUtc ([datetimeoffset]'2026-12-12T12:00:00Z')
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'AuthoritativeProviderRefObservationMalformed:Commit'
    }

    It 'blocks selection when the approved commit is unavailable locally' {
        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit ('0' * 40) -ExpectedFullReference 'refs/heads/main' -Mode Pinned

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'ExpectedCommitUnavailable'
    }
}

Describe 'Canonical path safety primitives' {
    It 'normalizes Windows separator variants to the same canonical path' -Skip:(-not $IsWindows) {
        $variant = $fixture.Repository.Replace('\', '/')
        $result = Resolve-ForjaPathObservation -Path $variant

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.CanonicalPath | Should -Be ([System.IO.Path]::GetFullPath($fixture.Repository))
    }

    It 'anchors a relative path to an explicit absolute root' {
        $result = Resolve-ForjaPathObservation -Path 'child' -Anchor $fixture.Root

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.CanonicalPath | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $fixture.Root 'child')))
        $result.PhysicalScope | Should -Be 'ExistingAncestorOnly'
    }

    It 'rejects Windows drive-relative and rooted-only paths' -Skip:(-not $IsWindows) -ForEach @(
        @{ Value = 'C:relative'; Expected = 'DriveRelativePathRejected' }
        @{ Value = '\relative'; Expected = 'AmbiguousRootedPathRejected' }
    ) {
        $result = Resolve-ForjaPathObservation -Path $Value

        $result.Outcome | Should -BeIn @('REFUSED', 'BLOCKED')
        $result.Reason | Should -Be $Expected
    }

    It 'blocks Windows network and device path forms' -Skip:(-not $IsWindows) -ForEach @(
        '\\server\share\path'
        '\\?\C:\path'
        '\\.\C:\path'
    ) {
        $result = Resolve-ForjaPathObservation -Path $_

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'UnsupportedNetworkOrDevicePath'
    }

    It 'recognizes a true child path' {
        $result = Test-ForjaPathContainment -ParentPath $fixture.Root -CandidatePath $fixture.Repository

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.IsContained | Should -BeTrue
    }

    It 'rejects sibling-prefix collisions' {
        $siblingPrefix = $fixture.Root + '-sibling'
        New-Item -ItemType Directory -Path $siblingPrefix -Force | Out-Null

        $result = Test-ForjaPathContainment -ParentPath $fixture.Root -CandidatePath $siblingPrefix

        $result.Outcome | Should -Be 'REFUSED'
        $result.IsContained | Should -BeFalse
    }

    It 'does not infer Windows path identity from case folding alone' -Skip:(-not $IsWindows) {
        $caseVariantParent = $fixture.Root.ToUpperInvariant()
        if ($caseVariantParent -ceq $fixture.Root) { Set-ItResult -Skipped -Because 'fixture path has no case distinction' }

        $result = Test-ForjaPathContainment -ParentPath $caseVariantParent -CandidatePath $fixture.Repository

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'OutsideParent'
    }

    It 'rejects explicit path traversal segments before normalization' {
        $result = Resolve-ForjaPathObservation -Path (Join-Path $fixture.Root 'child/../escape')

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'TraversalSegmentRejected'
    }

    It 'blocks a non-directory existing ancestor' {
        $file = Join-Path $fixture.Root 'ancestor-file'
        Set-Content -LiteralPath $file -Value 'not a directory'
        $result = Resolve-ForjaPathObservation -Path (Join-Path $file 'child')

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'ExistingAncestorNotDirectory'
    }

    It 'refuses to use a filesystem root as a safety parent' {
        $root = [System.IO.Path]::GetPathRoot($fixture.Root)
        $result = Test-ForjaPathContainment -ParentPath $root -CandidatePath $fixture.Root

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'FilesystemRootCannotBeSafetyParent'
    }

    It 'blocks a reparse point or symbolic-link ancestor' {
        $linkTarget = Join-Path $fixture.Root 'link target'
        $linkPath = Join-Path $fixture.Root 'link path'
        New-Item -ItemType Directory -Path $linkTarget -Force | Out-Null
        if ($IsWindows) {
            New-Item -ItemType Junction -Path $linkPath -Target $linkTarget | Out-Null
        }
        else {
            New-Item -ItemType SymbolicLink -Path $linkPath -Target $linkTarget | Out-Null
        }

        $result = Resolve-ForjaPathObservation -Path (Join-Path $linkPath 'future child')

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'ReparsePointOrSymbolicLink'
    }

    It 'returns a controlled block when an ancestor cannot be inspected' {
        InModuleScope Forja.GitIdentity -Parameters @{ path = $fixture.Repository } {
            param($path)
            Mock Get-Item { throw [System.UnauthorizedAccessException]::new('fixture access denied') }

            $result = Resolve-ForjaPathObservation -Path $path

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'PathRootUnavailable'
        }
    }

    It 'blocks a filesystem root observed as a reparse point' {
        InModuleScope Forja.GitIdentity -Parameters @{ path = $fixture.Repository } {
            param($path)
            $root = [System.IO.Path]::GetPathRoot($path)
            Mock Get-Item {
                [pscustomobject]@{ FullName = $root; Attributes = [System.IO.FileAttributes]::ReparsePoint; PSIsContainer = $true }
            }

            $result = Resolve-ForjaPathObservation -Path $path

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'ReparsePointOrSymbolicLink'
            $result.ExistingAncestor | Should -Be $root
        }
    }
}

Describe 'Worktree registration and safety observations' {
    It 'accepts a genuinely empty index flag observation' {
        InModuleScope Forja.GitIdentity {
            Mock Invoke-ForjaGit {
                [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = ''; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaIndexFlagObservation -RepositoryPath 'C:\fixture'

            $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
            $result.Flags.Count | Should -Be 0
        }
    }

    It 'blocks an index observation without NUL termination' {
        InModuleScope Forja.GitIdentity {
            Mock Invoke-ForjaGit {
                [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = 'H tracked.txt'; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaIndexFlagObservation -RepositoryPath 'C:\fixture'

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'MalformedIndexFlagObservation'
        }
    }

    It 'blocks an unknown index entry tag' {
        InModuleScope Forja.GitIdentity {
            Mock Invoke-ForjaGit {
                [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = "Z tracked.txt`0"; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaIndexFlagObservation -RepositoryPath 'C:\fixture'

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'MalformedIndexFlagObservation'
        }
    }

    It 'parses multiple NUL-delimited worktree records including paths with spaces' {
        $result = Get-ForjaWorktreeRegistrations -RepositoryPath $fixture.Repository

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Records.Count | Should -BeGreaterOrEqual 4
        $normalizedPaths = @($result.Records.Path | ForEach-Object { [System.IO.Path]::GetFullPath($_) })
        $normalizedPaths | Should -Contain ([System.IO.Path]::GetFullPath($fixture.Worktree))
    }

    It 'preserves an unknown record field and blocks ambiguous consumption' {
        InModuleScope Forja.GitIdentity {
            $records = @(ConvertFrom-ForjaWorktreePorcelain -Output "worktree C:/fixture`0HEAD 0000000000000000000000000000000000000000`0future-field value`0`0")

            $records.Count | Should -Be 1
            $records[0].UnknownFields.Count | Should -Be 1
            $records[0].UnknownFields[0].Name | Should -Be 'future-field'
        }
    }

    It 'records duplicate and contradictory structural fields as malformed' {
        InModuleScope Forja.GitIdentity {
            $records = @(ConvertFrom-ForjaWorktreePorcelain -Output "worktree C:/fixture`0HEAD 0000000000000000000000000000000000000000`0HEAD 1111111111111111111111111111111111111111`0branch refs/heads/main`0detached`0`0")

            $records.Count | Should -Be 1
            $records[0].ParseErrors | Should -Contain 'DuplicateStructuralField:HEAD'
            $records[0].Detached | Should -BeTrue
            $records[0].Branch | Should -Be 'refs/heads/main'
        }
    }

    It 'rejects a new worktree record before the previous record was terminated' {
        InModuleScope Forja.GitIdentity {
            $records = @(ConvertFrom-ForjaWorktreePorcelain -Output "worktree C:/one`0HEAD 0000000000000000000000000000000000000000`0worktree C:/two`0HEAD 1111111111111111111111111111111111111111`0`0")
            $records.Count | Should -Be 2
            $records[0].ParseErrors | Should -Contain 'RecordDidNotTerminate'
        }
    }

    It 'blocks worktree output without complete NUL record framing' {
        $repositoryIdentity = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
        InModuleScope Forja.GitIdentity -Parameters @{ repository = $repositoryIdentity } {
            param($repository)
            Mock Get-ForjaRepositoryIdentity { $repository }
            Mock Invoke-ForjaGit {
                [pscustomobject]@{ Status = 'Succeeded'; ExitCode = 0; StandardOutput = "worktree C:/fixture`0HEAD 0000000000000000000000000000000000000000`0"; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaWorktreeRegistrations -RepositoryPath $repository.RepositoryRoot

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'MalformedWorktreeRecordFraming'
        }
    }

    It 'establishes exact path, branch, commit and common-directory identity' {
        $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Worktree -ExpectedBranch 'refs/heads/feature/test' -ExpectedCommit $fixture.Commit

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.IdentityMatches | Should -BeTrue
        $result.WorktreeRepository.GitCommonDirectory | Should -Be $result.Repository.GitCommonDirectory
        $result.FileSafety | Should -Be 'CleanIncludingIgnored'
        $result.IsSafeFileObservation | Should -BeTrue
    }

    It 'observes a detached worktree explicitly' {
        $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Detached -ExpectedCommit $fixture.Commit

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Record.Detached | Should -BeTrue
        $result.Record.Branch | Should -BeNullOrEmpty
    }

    It 'refuses contradictory registered and actual checkout identity' {
        $repositoryIdentity = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
        $actualWorktreeIdentity = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Worktree
        $record = [pscustomobject]@{
            Path = $fixture.Worktree; Head = $fixture.Commit; Branch = 'refs/heads/main'; Detached = $false; Bare = $false
            Locked = $false; Prunable = $false; UnknownFields = @(); ParseErrors = @()
        }
        $registrations = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Repository = $repositoryIdentity; Records = @($record) }
        InModuleScope Forja.GitIdentity -Parameters @{ registrations = $registrations; worktreeIdentity = $actualWorktreeIdentity; worktreePath = $fixture.Worktree; commit = $fixture.Commit } {
            param($registrations, $worktreeIdentity, $worktreePath, $commit)
            Mock Get-ForjaWorktreeRegistrations { $registrations }
            Mock Get-ForjaRepositoryIdentity { $worktreeIdentity }

            $result = Get-ForjaWorktreeIdentity -RepositoryPath $registrations.Repository.RepositoryRoot -ExpectedPath $worktreePath -ExpectedCommit $commit

            $result.Outcome | Should -Be 'REFUSED'
            $result.Reason | Should -Be 'RegisteredAndActualWorktreeIdentityMismatch'
        }
    }

    It 'refuses parent-discovered or nested repository roots at the expected worktree path' {
        $repositoryIdentity = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
        $actualWorktreeIdentity = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Worktree
        $actualWorktreeIdentity.RepositoryRoot = $fixture.Repository
        $record = [pscustomobject]@{
            Path = $fixture.Worktree; Head = $fixture.Commit; Branch = 'refs/heads/feature/test'; Detached = $false; Bare = $false
            Locked = $false; Prunable = $false; UnknownFields = @(); ParseErrors = @()
        }
        $registrations = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Repository = $repositoryIdentity; Records = @($record) }
        InModuleScope Forja.GitIdentity -Parameters @{ registrations = $registrations; worktreeIdentity = $actualWorktreeIdentity; worktreePath = $fixture.Worktree; commit = $fixture.Commit } {
            param($registrations, $worktreeIdentity, $worktreePath, $commit)
            Mock Get-ForjaWorktreeRegistrations { $registrations }
            Mock Get-ForjaRepositoryIdentity { $worktreeIdentity }

            $result = Get-ForjaWorktreeIdentity -RepositoryPath $registrations.Repository.RepositoryRoot -ExpectedPath $worktreePath -ExpectedCommit $commit

            $result.Outcome | Should -Be 'REFUSED'
            $result.Reason | Should -Be 'ActualWorktreeRootMismatch'
        }
    }

    It 'refuses an unexpected worktree branch' {
        $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Worktree -ExpectedBranch 'refs/heads/main' -ExpectedCommit $fixture.Commit

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'WorktreeBranchMismatch'
    }

    It 'refuses an unexpected worktree HEAD commit' {
        $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Worktree -ExpectedBranch 'refs/heads/feature/test' -ExpectedCommit ('1' * 40)

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'WorktreeCommitMismatch'
    }

    It 'refuses a wrong expected common repository directory' {
        $unrelated = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Unrelated
        $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Worktree -ExpectedBranch 'refs/heads/feature/test' -ExpectedCommit $fixture.Commit -ExpectedGitCommonDirectory $unrelated.GitCommonDirectory

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'WorktreeCommonDirectoryMismatch'
    }

    It 'refuses a registration identity that changes during observation' {
        $repositoryIdentity = Get-ForjaRepositoryIdentity -RepositoryPath $fixture.Repository
        $initialRecord = [pscustomobject]@{
            Path = $fixture.Worktree; Head = $fixture.Commit; Branch = 'refs/heads/feature/test'; Detached = $false; Bare = $false
            Locked = $false; Prunable = $false; UnknownFields = @(); ParseErrors = @()
        }
        $changedRecord = [pscustomobject]@{
            Path = $fixture.Worktree; Head = $fixture.Commit; Branch = 'refs/heads/changed'; Detached = $false; Bare = $false
            Locked = $false; Prunable = $false; UnknownFields = @(); ParseErrors = @()
        }
        $initial = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Repository = $repositoryIdentity; Records = @($initialRecord) }
        $changed = [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; Repository = $repositoryIdentity; Records = @($changedRecord) }
        InModuleScope Forja.GitIdentity -Parameters @{ initial = $initial; changed = $changed; worktreePath = $fixture.Worktree; commit = $fixture.Commit } {
            param($initial, $changed, $worktreePath, $commit)
            $script:registrationObservationCall = 0
            Mock Get-ForjaWorktreeRegistrations {
                $script:registrationObservationCall++
                if ($script:registrationObservationCall -eq 1) { return $initial }
                return $changed
            }

            $result = Get-ForjaWorktreeIdentity -RepositoryPath $initial.Repository.RepositoryRoot -ExpectedPath $worktreePath -ExpectedCommit $commit

            $result.Outcome | Should -Be 'REFUSED'
            $result.Reason | Should -Be 'WorktreeRegistrationChangedDuringObservation'
        }
    }

    It 'blocks a locked worktree while preserving the matching identity' {
        Invoke-FixtureGit -At $fixture.Repository -Arguments @('worktree', 'lock', '--reason', 'fixture lock', $fixture.Detached) | Out-Null
        try {
            $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Detached -ExpectedCommit $fixture.Commit
        }
        finally {
            Invoke-FixtureGit -At $fixture.Repository -Arguments @('worktree', 'unlock', $fixture.Detached) | Out-Null
        }

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'WorktreeLocked'
        $result.IdentityMatches | Should -BeTrue
    }

    It 'blocks a prunable registration after a verified disposable fixture path is removed' {
        Assert-DisposableFixtureRoot -Path $fixture.Prunable
        Remove-Item -LiteralPath $fixture.Prunable -Recurse -Force

        $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Prunable -ExpectedCommit $fixture.Commit

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'WorktreePrunable'
    }

    It 'distinguishes tracked changes, untracked files and ignored files' {
        Set-Content -LiteralPath (Join-Path $fixture.Worktree 'tracked.txt') -Value 'changed'
        Set-Content -LiteralPath (Join-Path $fixture.Worktree 'untracked.txt') -Value 'untracked'
        New-Item -ItemType Directory -Path (Join-Path $fixture.Worktree 'ignored') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $fixture.Worktree 'ignored/dependency.bin') -Value 'ignored'

        $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Worktree -ExpectedBranch 'refs/heads/feature/test' -ExpectedCommit $fixture.Commit

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.IsCleanTracked | Should -BeFalse
        $result.HasUntrackedFiles | Should -BeTrue
        $result.HasIgnoredFiles | Should -BeTrue
        $result.FileSafety | Should -Be 'BlockedByFileState'
        $result.IsSafeFileObservation | Should -BeFalse
    }

    It 'blocks modified tracked content hidden by assume-unchanged' {
        Set-Content -LiteralPath (Join-Path $fixture.Worktree 'tracked.txt') -Value 'hidden change'
        Invoke-FixtureGit -At $fixture.Worktree -Arguments @('update-index', '--assume-unchanged', '--', 'tracked.txt') | Out-Null
        try {
            $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Worktree -ExpectedCommit $fixture.Commit
            $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
            $result.FileSafety | Should -Be 'BlockedByIndexState'
            $result.IsSafeFileObservation | Should -BeFalse
        }
        finally { Invoke-FixtureGit -At $fixture.Worktree -Arguments @('update-index', '--no-assume-unchanged', '--', 'tracked.txt') | Out-Null }
    }

    It 'blocks modified tracked content hidden by skip-worktree' {
        Set-Content -LiteralPath (Join-Path $fixture.Worktree 'tracked.txt') -Value 'hidden skip-worktree change'
        Invoke-FixtureGit -At $fixture.Worktree -Arguments @('update-index', '--skip-worktree', '--', 'tracked.txt') | Out-Null
        try {
            $result = Get-ForjaWorktreeIdentity -RepositoryPath $fixture.Repository -ExpectedPath $fixture.Worktree -ExpectedCommit $fixture.Commit
            $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
            $result.FileSafety | Should -Be 'BlockedByIndexState'
            $result.IsSafeFileObservation | Should -BeFalse
        }
        finally { Invoke-FixtureGit -At $fixture.Worktree -Arguments @('update-index', '--no-skip-worktree', '--', 'tracked.txt') | Out-Null }
    }
}

Describe 'Legacy starter-script identity gates' {
    It 'keeps legacy publication fail-closed before any provider operation' {
        $scriptPath = Join-Path $PSScriptRoot '../scripts/forja-publish.ps1'

        { & $scriptPath -Title 'fixture' -BodyFile 'missing.md' } | Should -Throw '*BLOCKED: legacy publication is disabled*'
    }

    It 'keeps legacy closure and cleanup fail-closed' {
        $scriptPath = Join-Path $PSScriptRoot '../scripts/forja-close.ps1'

        { & $scriptPath -PrNumber 1 } | Should -Throw '*BLOCKED: legacy closure and cleanup are disabled*'
    }

    It 'requires an exact expected base and never selects origin/base as the checkout target' {
        $scriptText = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '../scripts/forja-start.ps1')

        $scriptText | Should -Match '\$ExpectedBaseCommit'
        $scriptText | Should -Match 'Select-ForjaVerifiedBase'
        $scriptText | Should -Match '\$selection\.SelectedCommit'
        $scriptText | Should -Not -Match "'origin/'"
        $scriptText | Should -Match 'legacy task-start mutation is disabled'
        $scriptText | Should -Not -Match 'git\s+worktree\s+add'
    }

    It 'fails closed before creating a branch or worktree in a disposable repository' {
        $legacyRoot = Join-Path $TestDrive 'legacy start repository'
        $legacyScripts = Join-Path $legacyRoot 'scripts'
        $legacyModule = Join-Path $legacyRoot 'src/Forja.GitIdentity'
        New-Item -ItemType Directory -Path $legacyScripts, $legacyModule -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../scripts/forja-start.ps1') -Destination $legacyScripts
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../scripts/Forja.Common.ps1') -Destination $legacyScripts
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../src/Forja.GitIdentity/Forja.GitIdentity.psm1') -Destination $legacyModule
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../forja.config.json') -Destination $legacyRoot
        & git init -b main -- $legacyRoot | Out-Null
        Invoke-FixtureGit -At $legacyRoot -Arguments @('config', 'user.name', 'FORJA Test') | Out-Null
        Invoke-FixtureGit -At $legacyRoot -Arguments @('config', 'user.email', 'forja@example.invalid') | Out-Null
        Invoke-FixtureGit -At $legacyRoot -Arguments @('add', '--', '.') | Out-Null
        Invoke-FixtureGit -At $legacyRoot -Arguments @('commit', '-m', 'legacy start fixture') | Out-Null
        $base = (Invoke-FixtureGit -At $legacyRoot -Arguments @('rev-parse', 'HEAD') | Select-Object -First 1).Trim()
        $target = [System.IO.Path]::GetFullPath((Join-Path $legacyRoot '../.forja-worktrees/forja-999'))
        $scriptPath = Join-Path $legacyScripts 'forja-start.ps1'

        $injectedNames = @('GIT_CONFIG_COUNT', 'GIT_CONFIG_PARAMETERS', 'GIT_CONFIG_SYSTEM', 'GIT_CONFIG_GLOBAL', 'GIT_CONFIG_NOSYSTEM')
        foreach ($index in 0..99) {
            $injectedNames += "GIT_CONFIG_KEY_$index", "GIT_CONFIG_VALUE_$index"
        }
        $savedEnvironment = @{}
        foreach ($name in $injectedNames) {
            $savedEnvironment[[string]$name] = [System.Environment]::GetEnvironmentVariable([string]$name)
            Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
        }
        try {
            { & $scriptPath -TaskId 'FORJA-999' -ExpectedBaseCommit $base -Apply } | Should -Throw '*BLOCKED: legacy task-start mutation is disabled*'
            & git -C $legacyRoot show-ref --verify --quiet refs/heads/feature/forja-999
            $LASTEXITCODE | Should -Be 1
            Test-Path -LiteralPath $target | Should -BeFalse
        }
        finally {
            foreach ($name in $savedEnvironment.Keys) {
                if ($null -eq $savedEnvironment[$name]) {
                    Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
                }
                else {
                    [System.Environment]::SetEnvironmentVariable([string]$name, $savedEnvironment[$name], [System.EnvironmentVariableTarget]::Process)
                }
            }
        }
    }

    It 'refuses ambient Git repository redirects at the legacy boundary' {
        . (Join-Path $PSScriptRoot '../scripts/Forja.Common.ps1')
        $previousGitWorkTree = $env:GIT_WORK_TREE
        $env:GIT_WORK_TREE = $fixture.Unrelated
        try {
            { Assert-ForjaNoAmbientGitOverrides } | Should -Throw '*REFUSED: ambient Git repository overrides*'
        }
        finally {
            $env:GIT_WORK_TREE = $previousGitWorkTree
        }
    }
}

AfterAll {
    if ($null -ne $fixture -and (Test-Path -LiteralPath $fixture.Root)) {
        Assert-DisposableFixtureRoot -Path $fixture.Root
        @(Get-ChildItem -LiteralPath $fixture.Root -Force -Recurse -ErrorAction SilentlyContinue |
            Where-Object { ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 } |
            Sort-Object { $_.FullName.Length } -Descending) |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
        Get-ChildItem -LiteralPath $fixture.Root -Force -Recurse -ErrorAction SilentlyContinue |
            ForEach-Object { try { $_.Attributes = [System.IO.FileAttributes]::Normal } catch { } }
        Remove-Item -LiteralPath $fixture.Root -Recurse -Force
    }
}
