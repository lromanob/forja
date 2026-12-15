BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\Forja.GitIdentity\Forja.GitIdentity.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot '..\src\Forja.Publication\Forja.Publication.psm1') -Force
    $script:fixtureRoot = [System.IO.Path]::GetFullPath((Join-Path $TestDrive 'conditional-push-fixture'))
    $safeRoot = [System.IO.Path]::GetFullPath($TestDrive).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
    if (-not ($script:fixtureRoot + [System.IO.Path]::DirectorySeparatorChar).StartsWith($safeRoot,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'Fixture escaped TestDrive' }
    New-Item -ItemType Directory -Path $script:fixtureRoot | Out-Null
    $script:bare = Join-Path $script:fixtureRoot 'remote.git'
    $script:work = Join-Path $script:fixtureRoot 'work'
    & git init --bare $script:bare | Out-Null
    & git init -b main $script:work | Out-Null
    & git -C $script:work config user.name 'FORJA fixture'
    & git -C $script:work config user.email 'fixture@example.invalid'
    Set-Content -LiteralPath (Join-Path $script:work 'tracked.txt') -Value one
    & git -C $script:work add -- tracked.txt
    & git -C $script:work commit -m one | Out-Null
    $script:first = (& git -C $script:work rev-parse HEAD).Trim()
    Set-Content -LiteralPath (Join-Path $script:work 'tracked.txt') -Value two
    & git -C $script:work commit -am two | Out-Null
    $script:second = (& git -C $script:work rev-parse HEAD).Trim()
    Set-Content -LiteralPath (Join-Path $script:work 'tracked.txt') -Value three
    & git -C $script:work commit -am three | Out-Null
    $script:third = (& git -C $script:work rev-parse HEAD).Trim()
    & git -C $script:work remote add origin $script:bare
    & git -C $script:work tag fixture-tag
    $repository = Get-ForjaRepositoryIdentity -RepositoryPath $script:work
    if ($repository.Outcome -ne 'SUCCEEDED_VERIFIED') { throw 'Disposable fixture identity unavailable' }
    $script:remoteIdentity = [pscustomobject]@{
        Outcome = 'SUCCEEDED_VERIFIED'; Host = 'github.com'; NameWithOwner = 'owner/repo'
        Repository = $repository
    }
    function Invoke-DevelopmentConditionalRef {
        param($RepositoryPath,$RemoteName,$ProviderNameWithOwner,$FullReference,$CandidateCommit,$ExpectedPreviousCommit)
        InModuleScope Forja.GitIdentity -Parameters @{
            path = $RepositoryPath; remote = $RemoteName; provider = $ProviderNameWithOwner
            ref = $FullReference; candidate = $CandidateCommit; previous = $ExpectedPreviousCommit
        } {
            param($path,$remote,$provider,$ref,$candidate,$previous)
            Invoke-ForjaConditionalPublicationRef -RepositoryPath $path -RemoteName $remote -ProviderNameWithOwner $provider -FullReference $ref -CandidateCommit $candidate -ExpectedPreviousCommit $previous
        }
    }
}

Describe 'FORJA-006 exact-head native conditional push in a disposable bare remote' {
    BeforeEach {
        Mock -ModuleName Forja.GitIdentity Get-ForjaGitRemoteIdentity { $script:remoteIdentity }
    }
    It 'creates one ref with an empty lease and refuses concurrent creation' {
        $ref = 'refs/heads/create-test'
        $created = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit ''
        $created.Status | Should -Be 'Succeeded'
        (& git --git-dir=$script:bare rev-parse $ref).Trim() | Should -Be $script:first
        $secondCreate = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:second -ExpectedPreviousCommit ''
        $secondCreate.Status | Should -Be 'Unknown'
        (& git --git-dir=$script:bare rev-parse $ref).Trim() | Should -Be $script:first
    }
    It 'updates strictly forward and rejects a stale expected head even when normal push would advance' {
        $ref = 'refs/heads/update-test'
        (Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit '').Status | Should -Be 'Succeeded'
        (Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:second -ExpectedPreviousCommit $script:first).Status | Should -Be 'Succeeded'
        (& git --git-dir=$script:bare rev-parse $ref).Trim() | Should -Be $script:second
        $stale = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:third -ExpectedPreviousCommit $script:first
        $stale.Status | Should -Be 'Unknown'
        (& git --git-dir=$script:bare rev-parse $ref).Trim() | Should -Be $script:second
    }
    It 'refuses behind, divergent and missing ancestry before any push' {
        $ref = 'refs/heads/ancestry-test'
        (Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:second -ExpectedPreviousCommit '').Status | Should -Be 'Succeeded'
        $behind = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit $script:second
        $behind.Outcome | Should -Be 'REFUSED'
        $behind.Invocation | Should -BeNullOrEmpty
        & git -C $script:work branch divergent $script:first
        & git -C $script:work checkout divergent | Out-Null
        Set-Content -LiteralPath (Join-Path $script:work 'tracked.txt') -Value divergent
        & git -C $script:work commit -am divergent | Out-Null
        $divergent = (& git -C $script:work rev-parse HEAD).Trim()
        & git -C $script:work checkout main | Out-Null
        $diverged = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $divergent -ExpectedPreviousCommit $script:second
        $diverged.Outcome | Should -Be 'REFUSED'
        $missing = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:third -ExpectedPreviousCommit ('f' * 40)
        $missing.Outcome | Should -Be 'BLOCKED'
        (& git --git-dir=$script:bare rev-parse $ref).Trim() | Should -Be $script:second
    }
    It 'pushes only the explicit ref despite configured extra push refs and tags' {
        $ref = 'refs/heads/single-test'
        & git -C $script:work config remote.origin.push 'refs/heads/main:refs/heads/unwanted'
        & git -C $script:work config push.followTags true
        (Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:third -ExpectedPreviousCommit '').Status | Should -Be 'Succeeded'
        (& git --git-dir=$script:bare for-each-ref --format='%(refname)' refs/heads/single-test).Trim() | Should -Be $ref
        (& git --git-dir=$script:bare for-each-ref --format='%(refname)' refs/heads/unwanted) | Should -BeNullOrEmpty
        (& git --git-dir=$script:bare for-each-ref --format='%(refname)' refs/tags) | Should -BeNullOrEmpty
    }
    It 'blocks a grafted history before transmitting an update' {
        $ref = 'refs/heads/graft-test'
        (Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit '').Status | Should -Be 'Succeeded'
        $grafts = Join-Path $script:remoteIdentity.Repository.GitCommonDirectory 'info/grafts'
        $resolvedGrafts = [System.IO.Path]::GetFullPath($grafts)
        if (-not $resolvedGrafts.StartsWith([System.IO.Path]::GetFullPath($script:fixtureRoot).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'Graft fixture escaped TestDrive' }
        Set-Content -LiteralPath $grafts -Value ''
        try {
            $blocked = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:second -ExpectedPreviousCommit $script:first
            $blocked.Outcome | Should -Be 'BLOCKED'
            $blocked.Invocation | Should -BeNullOrEmpty
            (& git --git-dir=$script:bare rev-parse $ref).Trim() | Should -Be $script:first
        }
        finally { Remove-Item -LiteralPath $grafts -ErrorAction Stop }
    }
    It 'keeps attempt storage outside registered checkouts and Git internals' {
        $request = @{
            RepositoryRoot = $script:remoteIdentity.Repository.RepositoryRoot
            GitCommonDirectory = $script:remoteIdentity.Repository.GitCommonDirectory
            WorktreePath = $script:work
        }
        $outside = Join-Path $script:fixtureRoot 'attempts'
        $inside = Join-Path $script:work 'attempts'
        New-Item -ItemType Directory -Path $outside,$inside | Out-Null
        $outsideSafe = & (Get-Module Forja.Publication) { param($r,$d) Test-ForjaPublicationStore -Request $r -Directory $d } $request $outside
        $insideSafe = & (Get-Module Forja.Publication) { param($r,$d) Test-ForjaPublicationStore -Request $r -Directory $d } $request $inside
        $outsideSafe | Should -BeTrue
        $insideSafe | Should -BeFalse
    }
}

AfterAll {
    $safeRoot = [System.IO.Path]::GetFullPath($TestDrive).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
    $target = [System.IO.Path]::GetFullPath($script:fixtureRoot)
    if (-not ($target + [System.IO.Path]::DirectorySeparatorChar).StartsWith($safeRoot,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'Fixture cleanup target escaped TestDrive' }
    if (Test-Path -LiteralPath $target) {
        $blockedAttributes = [System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System
        Get-ChildItem -LiteralPath $target -Recurse -Force | ForEach-Object { $_.Attributes = $_.Attributes -band (-bnot $blockedAttributes) }
        Remove-Item -LiteralPath $target -Recurse -ErrorAction Stop
    }
}
