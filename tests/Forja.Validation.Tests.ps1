BeforeAll {
    $script:RepositoryRoot = Split-Path -Parent $PSScriptRoot
    $script:ValidationModule = Join-Path $script:RepositoryRoot 'src/Forja.Validation/Forja.Validation.psm1'
    Import-Module $script:ValidationModule -Force
    Import-Module (Join-Path $script:RepositoryRoot 'src/Forja.Validation/Forja.Evidence.psm1') -Force
    Import-Module (Join-Path $script:RepositoryRoot 'src/Forja.Configuration/Forja.Configuration.psm1') -Force
    Import-Module (Join-Path $script:RepositoryRoot 'src/Forja.Configuration/Forja.Identity.psm1') -Force
    Import-Module (Join-Path $script:RepositoryRoot 'src/Forja.Configuration/Forja.Plan.psm1') -Force
    Import-Module (Join-Path $script:RepositoryRoot 'src/Forja.Configuration/Forja.Trust.psm1') -Force
    Import-Module (Join-Path $script:RepositoryRoot 'src/Forja.GitIdentity/Forja.GitIdentity.psm1') -Force
    $script:PowerShellPath = (Get-Process -Id $PID).Path

    function Invoke-TestGit {
        param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string[]]$Arguments)
        $output = & git -C $Root @Arguments 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { throw "Git failed: $($Arguments -join ' ')`n$output" }
        return $output.Trim()
    }

    function Write-TestV2Configuration {
        param([Parameter(Mandatory)][string]$Path, [object[]]$Code = @())
        $document = [ordered]@{
            schemaVersion = 2
            projectName = 'Validation fixture'
            task = [ordered]@{ idPattern = '^[A-Z]+-[0-9]+$'; branchPrefix = 'feature/' }
            repository = [ordered]@{ baseBranch = 'main'; worktreeDirectory = '../.forja-worktrees' }
            checks = [ordered]@{ Code = @($Code); Docs = @() }
        }
        $document | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $Path -NoNewline
    }

    function New-TestCommand {
        param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string[]]$Arguments)
        [ordered]@{
            id = $Id
            executable = [ordered]@{ name = $script:PowerShellPath; resolution = 'absolute' }
            arguments = @($Arguments)
            workingDirectory = 'repositoryRoot'
            environment = [ordered]@{ inherit = $false; variables = @() }
        }
    }

    function New-ValidationFixture {
        param([object[]]$Commands = @((New-TestCommand -Id 'version' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '--version'))))
        $root = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
        Invoke-TestGit $root @('init', '-b', 'main') | Out-Null
        Invoke-TestGit $root @('config', 'user.email', 'forja-tests@example.invalid') | Out-Null
        Invoke-TestGit $root @('config', 'user.name', 'FORJA Tests') | Out-Null
        $configPath = Join-Path $root 'forja.config.json'
        Write-TestV2Configuration -Path $configPath -Code $Commands
        Set-Content -LiteralPath (Join-Path $root 'tracked.txt') -Value 'original' -NoNewline
        Invoke-TestGit $root @('add', '--', 'forja.config.json', 'tracked.txt') | Out-Null
        Invoke-TestGit $root @('commit', '-m', 'fixture') | Out-Null
        Invoke-TestGit $root @('switch', '-c', 'feature/forja-005') | Out-Null
        $repository = Get-ForjaRepositoryIdentity -RepositoryPath $root
        $commit = Get-ForjaGitCommitObservation -RepositoryPath $root -Commit (Invoke-TestGit $root @('rev-parse', 'HEAD'))
        $record = Import-ForjaConfiguration -Path $configPath
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $record -RepositoryRoot $root -Category Code
        $requiredChecks = @($plan.Commands | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Order = [array]::IndexOf($plan.Commands, $_); SuccessCondition = 'exitCode == 0' } })
        $authorization = New-ForjaPlanAuthorization -Decision Approved -PlanDigest $plan.PlanDigest -ConfigurationDigest $record.ConfigurationDigest -Grantor 'fixture-owner'
        $subject = [pscustomobject]@{
            RepositoryRoot = $repository.RepositoryRoot
            CommonGitDirectory = $repository.GitCommonDirectory
            WorktreePath = $root
            BranchRef = 'refs/heads/feature/forja-005'
            CandidateCommit = $commit.Commit
            CommitTree = $commit.Tree
            TaskId = 'FORJA-005'
            Owner = 'fixture-owner'
            ScopeRevision = 'scope-1'
            ConfigurationDigest = $record.ConfigurationDigest
            PlanDigest = $plan.PlanDigest
            Category = 'Code'
            RequiredChecks = $requiredChecks
            AuthorizationReference = [pscustomobject]@{ AuthorizationId = $authorization.AuthorizationId; Action = 'ExecuteValidationPlan'; PlanDigest = $plan.PlanDigest }
            Dependencies = @()
        }
        [pscustomobject]@{ Root = $root; ConfigPath = $configPath; Repository = $repository; Commit = $commit; Record = $record; Plan = $plan; Authorization = $authorization; Subject = $subject }
    }
}

Describe 'FORJA candidate-bound validation and evidence' {
    It 'validates an explicit subject and completes an authorized nonempty run' {
        $fixture = New-ValidationFixture
        $evidencePath = Join-Path $TestDrive 'evidence-success.json'
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization -EvidencePath $evidencePath
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.VerificationStatus | Should -Be 'PASS'
        $result.DurableEvidence | Should -BeTrue
        $result.Evidence.checks.Count | Should -Be 1
        $result.Evidence.checks[0].outcome | Should -Be 'PASS'
        (Test-Path -LiteralPath $evidencePath) | Should -BeTrue
        $roundTrip = ConvertFrom-ForjaEvidenceJson -Json (Get-Content -Raw -LiteralPath $evidencePath)
        (Test-ForjaEvidence -Evidence $roundTrip).IsValid | Should -BeTrue
    }

    It 'preserves a failed check separately from operation outcome' {
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'fail' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '-Command', 'exit 7')), (New-TestCommand -Id 'unreached' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '--version')))
        $fixture.Authorization = New-ForjaPlanAuthorization -Decision Approved -PlanDigest $fixture.Plan.PlanDigest -ConfigurationDigest $fixture.Record.ConfigurationDigest -Grantor 'fixture-owner'
        $fixture.Subject.AuthorizationReference.AuthorizationId = $fixture.Authorization.AuthorizationId
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Evidence.checks[0].outcome | Should -Be 'FAIL'
        $result.Evidence.checks[1].outcome | Should -Be 'NOT RUN'
        $result.Outcome | Should -Be 'UNKNOWN'
        $result.VerificationStatus | Should -Not -Be 'PASS'
    }

    It 'blocks missing and denied authorization without starting a check' {
        $fixture = New-ValidationFixture
        $missing = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject
        $missing.Outcome | Should -Be 'BLOCKED'
        $missing.Evidence.checks[0].outcome | Should -Be 'NOT RUN'
        $denied = New-ForjaPlanAuthorization -Decision Denied -PlanDigest $fixture.Plan.PlanDigest -ConfigurationDigest $fixture.Record.ConfigurationDigest -Grantor 'fixture-owner'
        $deniedResult = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $denied
        $deniedResult.Outcome | Should -Be 'REFUSED'
        $deniedResult.VerificationStatus | Should -Not -Be 'PASS'
    }

    It 'blocks a structurally valid empty category at the plan boundary' {
        $fixture = New-ValidationFixture -Commands @()
        $fixture.Subject.RequiredChecks = @([pscustomobject]@{ Id = 'missing'; Order = 0; SuccessCondition = 'exitCode == 0' })
        $fixture.Subject.PlanDigest = ('0' * 64)
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'EmptyRequiredCheckSet'
        $result.VerificationStatus | Should -Not -Be 'PASS'
    }

    It 'stops and invalidates evidence when a check mutates tracked state' {
        $mutation = Join-Path $TestDrive 'mutate.ps1'
        Set-Content -LiteralPath $mutation -Value "Set-Content -LiteralPath (Join-Path (Get-Location) 'tracked.txt') -Value 'changed' -NoNewline" -NoNewline
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'mutate' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $mutation)))
        $fixture.Authorization = New-ForjaPlanAuthorization -Decision Approved -PlanDigest $fixture.Plan.PlanDigest -ConfigurationDigest $fixture.Record.ConfigurationDigest -Grantor 'fixture-owner'
        $fixture.Subject.AuthorizationReference.AuthorizationId = $fixture.Authorization.AuthorizationId
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Evidence.checks[0].outcome | Should -Be 'PASS'
        $result.Evidence.aggregate.evidenceValidity | Should -Be 'STALE'
        $result.VerificationStatus | Should -Not -Be 'PASS'
        $result.Outcome | Should -Be 'UNKNOWN'
    }

    It 'blocks an explicit supported dependency that changed before execution' {
        $dependency = Join-Path $TestDrive 'external-dependency.txt'
        Set-Content -LiteralPath $dependency -Value 'one' -NoNewline
        $fixture = New-ValidationFixture
        $fixture.Subject.Dependencies = @([pscustomobject]@{ Path = $dependency; Sha256 = (Get-ForjaSha256 -Path $dependency); Kind = 'ExternalFile' })
        Set-Content -LiteralPath $dependency -Value 'two' -NoNewline
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'SupportedDependencyIdentityChanged'
        $result.VerificationStatus | Should -Not -Be 'PASS'
    }

    It 'blocks dirty worktrees before the first check' {
        $fixture = New-ValidationFixture
        Set-Content -LiteralPath (Join-Path $fixture.Root 'untracked.txt') -Value 'preserve' -NoNewline
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Evidence.checks[0].outcome | Should -Be 'NOT RUN'
        $result.VerificationStatus | Should -Not -Be 'PASS'
        (Test-Path -LiteralPath (Join-Path $fixture.Root 'untracked.txt')) | Should -BeTrue
    }

    It 'rejects malformed, tampered, and undisclosed evidence representations' {
        $fixture = New-ValidationFixture
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $tampered = ConvertFrom-ForjaEvidenceJson -Json (ConvertTo-ForjaEvidenceJson -Evidence $result.Evidence)
        $tampered.aggregate.verification = 'FAIL'
        (Test-ForjaEvidence -Evidence $tampered).IsValid | Should -BeFalse
        { ConvertFrom-ForjaEvidenceJson -Json '{"schemaVersion":1,"schemaVersion":1}' } | Should -Throw
        $summaryJson = Get-ForjaEvidenceShareableSummary -Evidence $result.Evidence | ConvertTo-Json -Depth 20
        $summaryJson | Should -Not -Match [regex]::Escape($fixture.Subject.ConfigurationDigest)
        $summaryJson | Should -Not -Match 'NoLogo'
    }

    It 'marks evidence stale for an expired or changed subject and preserves history on storage collision' {
        $fixture = New-ValidationFixture
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $currentSubject = $result.Evidence.validationSubject
        $currentEnvironment = $result.Evidence.environment
        (Test-ForjaEvidenceApplicability -Evidence $result.Evidence -CurrentSubject $currentSubject -CurrentEnvironment $currentEnvironment -NowUtc ([datetimeoffset]::Parse($result.Evidence.timestamps.endedAtUtc).AddDays(2)) -MaximumAge ([timespan]::FromHours(1))).State | Should -Be 'STALE'
        $collision = Join-Path $TestDrive 'collision.json'
        Set-Content -LiteralPath $collision -Value 'preserve' -NoNewline
        $saved = Save-ForjaEvidence -Evidence $result.Evidence -Path $collision
        $saved.Persisted | Should -BeFalse
        $saved.Reason | Should -Be 'EvidencePathAlreadyExists'
        (Get-Content -Raw -LiteralPath $collision) | Should -Be 'preserve'
    }
}
