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

        [pscustomobject]@{
            Root          = $fixtureRoot
            Repository    = $repository
            Worktree      = $worktree
            Detached      = $detached
            Prunable      = $prunable
            BareRemote    = $bareRemote
            Unrelated     = $unrelated
            NonRepository = $nonRepository
            Commit        = $commit
        }
    }

    $fixture = New-GitIdentityFixture -Name 'primary identity fixture'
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
                    StandardOutput = '{"id":1234,"full_name":"example/forja-fixture","fork":false,"parent":null}'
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
                [pscustomobject]@{ Status = 'Succeeded'; StandardOutput = '{"id":2222,"full_name":"fork-owner/forja-fixture","fork":true,"parent":{"id":1111}}'; StandardError = ''; ObservationTimeUtc = [datetimeoffset]::UtcNow }
            }

            $result = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -WorkingDirectory $workingDirectory

            $result.ProviderId | Should -Be '2222'
            $result.IsFork | Should -BeTrue
            $result.ParentProviderId | Should -Be '1111'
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

Describe 'Verified base selection and freshness' {
    It 'observes the exact current remote ref through an explicit fresh ls-remote target' {
        $remote = [pscustomobject]@{
            Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; RemoteName = 'origin'
            NameWithOwner = 'example/forja-fixture'
            Fetch = [pscustomobject]@{ Url = $fixture.BareRemote }
        }

        $result = Get-ForjaRemoteBaseObservation -RepositoryPath $fixture.Repository -RemoteIdentity $remote -FullReference 'refs/heads/main'

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Source | Should -Be 'RemoteLsRemote'
        $result.Authoritative | Should -BeTrue
        $result.Unambiguous | Should -BeTrue
        $result.Commit | Should -Be $fixture.Commit
    }

    It 'blocks a missing current remote ref without substituting a cached local ref' {
        $remote = [pscustomobject]@{
            Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; RemoteName = 'origin'
            NameWithOwner = 'example/forja-fixture'
            Fetch = [pscustomobject]@{ Url = $fixture.BareRemote }
        }

        $result = Get-ForjaRemoteBaseObservation -RepositoryPath $fixture.Repository -RemoteIdentity $remote -FullReference 'refs/heads/missing'

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'RemoteReferenceMissing'
    }

    It 'blocks ambiguous remote output' {
        $remote = [pscustomobject]@{
            Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; RemoteName = 'origin'
            NameWithOwner = 'example/forja-fixture'; Fetch = [pscustomobject]@{ Url = 'https://github.com/example/forja-fixture.git' }
        }
        InModuleScope Forja.GitIdentity -Parameters @{ remote = $remote; repositoryPath = $fixture.Repository; commit = $fixture.Commit } {
            param($remote, $repositoryPath, $commit)
            Mock Test-ForjaGitReferenceName { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED'; IsValid = $true } }
            Mock Invoke-ForjaGit {
                [pscustomobject]@{
                    Status = 'Succeeded'; ExitCode = 0
                    StandardOutput = "$commit`trefs/heads/main`n$commit`trefs/heads/main`n"
                    StandardError = ''; ObservationTimeUtc = [datetimeoffset]'2026-12-12T12:00:00Z'
                }
            }

            $result = Get-ForjaRemoteBaseObservation -RepositoryPath $repositoryPath -RemoteIdentity $remote -FullReference 'refs/heads/main'

            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'RemoteObservationMalformedOrAmbiguous'
            $result.Unambiguous | Should -BeFalse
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
        $observation = [pscustomobject]@{
            Source = 'GitHubApi'; Authoritative = $true; ObservedAtUtc = $now.AddMinutes(-2)
            FullReference = 'refs/heads/main'; Commit = $fixture.Commit; Unambiguous = $true
        }

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -MaximumAge ([timespan]::FromMinutes(5)) -NowUtc $now

        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.ProvesCurrentReference | Should -BeTrue
    }

    It 'blocks an expired authoritative observation with a deterministic clock' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = [pscustomobject]@{
            Source = 'GitHubApi'; Authoritative = $true; ObservedAtUtc = $now.AddMinutes(-6)
            FullReference = 'refs/heads/main'; Commit = $fixture.Commit; Unambiguous = $true
        }

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -MaximumAge ([timespan]::FromMinutes(5)) -NowUtc $now

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'AuthoritativeObservationStale'
    }

    It 'refuses a fresh authoritative remote-base mismatch' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = [pscustomobject]@{
            Source = 'GitHubApi'; Authoritative = $true; ObservedAtUtc = $now
            FullReference = 'refs/heads/main'; Commit = ('1' * 40); Unambiguous = $true
        }

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -NowUtc $now

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'ObservedBaseCommitMismatch'
    }

    It 'does not treat a cached remote-tracking ref as authoritative' {
        $now = [datetimeoffset]'2026-12-12T12:00:00Z'
        $observation = [pscustomobject]@{
            Source = 'LocalRemoteTracking'; Authoritative = $false; ObservedAtUtc = $now
            FullReference = 'refs/heads/main'; Commit = $fixture.Commit; Unambiguous = $true
        }

        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $observation -NowUtc $now

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'ObservationNotAuthoritativeOrAmbiguous'
    }

    It 'blocks a missing or malformed authoritative observation' {
        $result = Select-ForjaVerifiedBase -RepositoryPath $fixture.Repository -ExpectedCommit $fixture.Commit -ExpectedFullReference 'refs/heads/main' -Mode CurrentAuthoritative -Observation $null

        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'AuthoritativeObservationMissing'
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

    It 'rejects explicit path traversal segments before normalization' {
        $result = Resolve-ForjaPathObservation -Path (Join-Path $fixture.Root 'child/../escape')

        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'TraversalSegmentRejected'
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
}

Describe 'Worktree registration and safety observations' {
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
