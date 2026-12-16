BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\Forja.GitIdentity\Forja.GitIdentity.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot '..\src\Forja.Publication\Forja.Publication.psm1') -Force
    $script:fixtureRoot = [System.IO.Path]::GetFullPath((Join-Path $TestDrive 'conditional-push-fixture'))
    $safeRoot = [System.IO.Path]::GetFullPath($TestDrive).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
    if (-not ($script:fixtureRoot + [System.IO.Path]::DirectorySeparatorChar).StartsWith($safeRoot,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'Fixture escaped TestDrive' }
    New-Item -ItemType Directory -Path $script:fixtureRoot | Out-Null
    $script:originalTemp = $env:TEMP
    $script:originalTmp = $env:TMP
    $env:TEMP = $script:fixtureRoot
    $env:TMP = $script:fixtureRoot
    if (-not ([System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar).StartsWith($script:fixtureRoot.TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'Temporary push context escaped disposable fixture' }
    $script:bare = Join-Path $script:fixtureRoot 'remote.git'
    $script:uncheckedBare = Join-Path $script:fixtureRoot 'unchecked.git'
    $script:work = Join-Path $script:fixtureRoot 'work'
    & git init --bare $script:bare | Out-Null
    & git init --bare $script:uncheckedBare | Out-Null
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
        Push = [pscustomobject]@{ Url = $script:bare }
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
    It 'reports native push and successful temporary cleanup independently' {
        $ref = 'refs/heads/cleanup-success'
        $result = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit ''
        $result.Status | Should -Be 'Succeeded'
        $result.Invocation.CleanupStatus | Should -Be 'Succeeded'
        $result.Invocation.ResidualContext | Should -BeNullOrEmpty
        (& git --git-dir=$script:bare for-each-ref --format='%(objectname)' $ref).Trim() | Should -Be $script:first
    }
    It 'preserves a successful remote push when temporary context deletion fails' {
        $ref = 'refs/heads/cleanup-failed-successful-push'
        $script:failedContext = $null
        Mock -ModuleName Forja.GitIdentity Remove-Item {
            $script:failedContext = $LiteralPath
            throw 'injected deletion failure'
        } -ParameterFilter { $LiteralPath -like '*forja-publication-push-*' }
        $result = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit ''
        try {
            $result.Status | Should -Be 'Succeeded'
            $result.Outcome | Should -Be 'PARTIAL'
            $result.CleanupStatus | Should -Be 'Failed'
            $result.ResidualContext | Should -Be $script:failedContext
            $result.Invocation.CleanupDiagnostic | Should -Be 'injected deletion failure'
            (& git --git-dir=$script:bare for-each-ref --format='%(objectname)' $ref).Trim() | Should -Be $script:first
            Should -Invoke -ModuleName Forja.GitIdentity Remove-Item -Exactly -Times 1
        }
        finally {
            $safe = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
            if (-not $script:failedContext.StartsWith($safe) -or (Split-Path -Leaf $script:failedContext) -cnotmatch '^forja-publication-push-[0-9a-f]{32}$') { throw 'Residual context identity unsafe' }
            Microsoft.PowerShell.Management\Remove-Item -LiteralPath $script:failedContext -Recurse -ErrorAction Stop
        }
    }
    It 'preserves uncertainty and residual context when native push fails and deletion fails' {
        $ref = 'refs/heads/cleanup-failed-uncertain-push'
        $script:failedContext = $null
        Mock -ModuleName Forja.GitIdentity Invoke-ForjaNativeProcess { [pscustomobject]@{ Status = 'ExitedNonZero'; ProcessStarted = $true; ExitCode = 1 } } -ParameterFilter { $Arguments -contains 'push' }
        Mock -ModuleName Forja.GitIdentity Remove-Item { $script:failedContext = $LiteralPath; throw 'injected deletion failure' } -ParameterFilter { $LiteralPath -like '*forja-publication-push-*' }
        $result = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit ''
        try {
            $result.Invocation.Status | Should -Be 'ExitedNonZero'
            $result.Outcome | Should -Be 'UNKNOWN'
            $result.CleanupStatus | Should -Be 'Failed'
            $result.ResidualContext | Should -Be $script:failedContext
            (& git --git-dir=$script:bare for-each-ref --format='%(objectname)' $ref) | Should -BeNullOrEmpty
            Should -Invoke -ModuleName Forja.GitIdentity Invoke-ForjaNativeProcess -Exactly -Times 1 -ParameterFilter { $Arguments -contains 'push' }
        }
        finally {
            $safe = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
            if (-not $script:failedContext.StartsWith($safe) -or (Split-Path -Leaf $script:failedContext) -cnotmatch '^forja-publication-push-[0-9a-f]{32}$') { throw 'Residual context identity unsafe' }
            Microsoft.PowerShell.Management\Remove-Item -LiteralPath $script:failedContext -Recurse -ErrorAction Stop
        }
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
    It 'keeps the approved destination when pushurl changes after remote verification' {
        $ref = 'refs/heads/destination-race'
        & git -C $script:work config remote.origin.pushurl $script:bare
        Mock -ModuleName Forja.GitIdentity Invoke-ForjaGit {
            & git -C $script:work config remote.origin.pushurl $script:uncheckedBare
            [pscustomobject]@{ Status = 'ExitedNonZero'; ExitCode = 1 }
        } -ParameterFilter { $Arguments.Count -ge 4 -and $Arguments[0] -eq 'config' -and $Arguments[-1] -eq 'remote.origin.mirror' }
        try {
            $result = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit ''
            $result.Status | Should -BeIn @('Succeeded','NotStarted')
            (& git --git-dir=$script:uncheckedBare for-each-ref --format='%(refname)' $ref) | Should -BeNullOrEmpty
            $approved = & git --git-dir=$script:bare for-each-ref --format='%(objectname)' $ref
            if ($result.Status -eq 'Succeeded') { $approved.Trim() | Should -Be $script:first }
        }
        finally { & git -C $script:work config --unset remote.origin.pushurl }
    }
    It 'ignores a URL rewrite added after remote verification' {
        $ref = 'refs/heads/rewrite-race'
        $script:rewriteKey = "url.$($script:uncheckedBare).insteadOf"
        Mock -ModuleName Forja.GitIdentity Invoke-ForjaGit {
            & git -C $script:work config $script:rewriteKey $script:bare
            [pscustomobject]@{ Status = 'ExitedNonZero'; ExitCode = 1 }
        } -ParameterFilter { $Arguments.Count -ge 4 -and $Arguments[0] -eq 'config' -and $Arguments[-1] -eq 'remote.origin.mirror' }
        try {
            $result = Invoke-DevelopmentConditionalRef -RepositoryPath $script:work -RemoteName origin -ProviderNameWithOwner owner/repo -FullReference $ref -CandidateCommit $script:first -ExpectedPreviousCommit ''
            $result.Status | Should -BeIn @('Succeeded','NotStarted')
            (& git -C $script:work remote get-url --push origin).Trim() | Should -Be $script:uncheckedBare
            (& git --git-dir=$script:uncheckedBare for-each-ref --format='%(refname)' $ref) | Should -BeNullOrEmpty
            if ($result.Status -eq 'Succeeded') { (& git --git-dir=$script:bare rev-parse $ref).Trim() | Should -Be $script:first }
        }
        finally { & git -C $script:work config --unset-all $script:rewriteKey }
    }
    It 'pins GitHub HTTPS transport with explicit CLI credentials in isolated configuration' {
        $script:capturedPush = $null
        Mock -ModuleName Forja.GitIdentity Resolve-ForjaNativeExecutable { 'gh' } -ParameterFilter { $Name -eq 'gh' }
        Mock -ModuleName Forja.GitIdentity Invoke-ForjaNativeProcess {
            if ($Arguments[0] -eq 'init') {
                New-Item -ItemType Directory -Path (Join-Path $Arguments[-1] 'objects/info') -Force | Out-Null
                return [pscustomobject]@{ Status = 'Succeeded'; ProcessStarted = $true }
            }
            $script:capturedPush = [pscustomobject]@{ Arguments = @($Arguments); EnvironmentToRemove = @($EnvironmentToRemove); EnvironmentToSet = $EnvironmentToSet }
            [pscustomobject]@{ Status = 'Succeeded'; ProcessStarted = $true }
        }
        $result = InModuleScope Forja.GitIdentity -Parameters @{ common = $script:remoteIdentity.Repository.GitCommonDirectory; candidate = $script:first } {
            param($common,$candidate)
            Invoke-ForjaPinnedPublicationPush -GitCommonDirectory $common -VerifiedPushUrl 'https://github.com/owner/repo.git' -Lease '--force-with-lease=refs/heads/task:' -CandidateCommit $candidate -FullReference 'refs/heads/task'
        }
        $result.Status | Should -Be 'Succeeded'
        $script:capturedPush.Arguments | Should -Contain 'https://github.com/owner/repo.git'
        $script:capturedPush.Arguments | Should -Contain 'credential.helper=!gh auth git-credential'
        $script:capturedPush.Arguments | Should -Contain 'http.followRedirects=false'
        $script:capturedPush.Arguments | Should -Not -Contain 'origin'
        $script:capturedPush.EnvironmentToSet.GIT_CONFIG_NOSYSTEM | Should -Be '1'
        $script:capturedPush.EnvironmentToRemove | Should -Contain 'GH_HOST'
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
    $env:TEMP = $script:originalTemp
    $env:TMP = $script:originalTmp
    $safeRoot = [System.IO.Path]::GetFullPath($TestDrive).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
    $target = [System.IO.Path]::GetFullPath($script:fixtureRoot)
    if (-not ($target + [System.IO.Path]::DirectorySeparatorChar).StartsWith($safeRoot,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'Fixture cleanup target escaped TestDrive' }
    if (Test-Path -LiteralPath $target) {
        $blockedAttributes = [System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System
        Get-ChildItem -LiteralPath $target -Recurse -Force | ForEach-Object { $_.Attributes = $_.Attributes -band (-bnot $blockedAttributes) }
        Remove-Item -LiteralPath $target -Recurse -ErrorAction Stop
    }
}
