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
    $script:ReadFileFixture = Join-Path $script:RepositoryRoot 'tests/fixtures/read-file-and-write.ps1'
    $script:FailureFixture = Join-Path $script:RepositoryRoot 'tests/fixtures/exit-with-code.ps1'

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
        param(
            [object[]]$Commands = @((New-TestCommand -Id 'version' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '--version'))),
            [scriptblock]$CommandsForRoot
        )
        $root = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
        Invoke-TestGit $root @('init', '-b', 'main') | Out-Null
        Invoke-TestGit $root @('config', 'user.email', 'forja-tests@example.invalid') | Out-Null
        Invoke-TestGit $root @('config', 'user.name', 'FORJA Tests') | Out-Null
        if ($null -ne $CommandsForRoot) { $Commands = @(& $CommandsForRoot $root) }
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
        $declaredDependencies = [System.Collections.Generic.List[object]]::new()
        foreach ($command in $plan.Commands) {
            for ($argumentIndex = 0; $argumentIndex -lt $command.Arguments.Count; $argumentIndex++) {
                if ($command.Arguments[$argumentIndex] -in @('-File','-f') -and $argumentIndex + 1 -lt $command.Arguments.Count) {
                    $inputPath = [System.IO.Path]::GetFullPath($command.Arguments[$argumentIndex + 1])
                    if (Test-Path -LiteralPath $inputPath -PathType Leaf) { $declaredDependencies.Add([pscustomobject]@{ Path = $inputPath; Sha256 = Get-ForjaSha256 -Path $inputPath; Kind = 'ExternalFile' }) }
                }
            }
        }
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
            Dependencies = @($declaredDependencies)
        }
        [pscustomobject]@{ Root = $root; ConfigPath = $configPath; Repository = $repository; Commit = $commit; Record = $record; Plan = $plan; Authorization = $authorization; Subject = $subject }
    }

    function Update-TestEvidenceDigests {
        param([Parameter(Mandatory)]$Evidence)
        foreach ($observation in @($Evidence.finalObservation) + @($Evidence.checks | ForEach-Object { @($_.preObservation, $_.postObservation) })) {
            if ($null -eq $observation) { continue }
            $observation.subjectDigest = $null
            $observation.subjectDigest = Get-ForjaObjectIdentity -InputObject $observation
        }
        $evidenceModule = Get-Module Forja.Evidence
        & $evidenceModule { param($value) $value.integrity.evidenceDigest = Get-ForjaEvidenceDigest -Evidence $value } $Evidence
    }

    function New-TestValidEvidence {
        $fixtureRoot = 'C:\fixture'
        $shaA = 'a' * 40
        $shaB = 'b' * 40
        $configurationDigest = 'c' * 64
        $planDigest = 'd' * 64
        $definition = [ordered]@{ id = 'check'; order = 0; successCondition = 'exitCode == 0' }
        $gitDirectory = 'C:\fixture\.git'
        $subject = [ordered]@{
            repository = [ordered]@{ repositoryRoot = $fixtureRoot; commonGitDirectory = $gitDirectory; objectFormat = 'sha1'; observationSource = 'LocalGit' }
            worktree = [ordered]@{ path = $fixtureRoot; branchRef = 'refs/heads/feature/example'; registeredPath = $fixtureRoot; actualPath = $fixtureRoot; fileSafety = 'CleanIncludingIgnored' }
            task = [ordered]@{ id = 'FORJA-005'; owner = 'fixture-owner'; scopeRevision = 'scope-1' }
            candidate = [ordered]@{ commit = $shaA; tree = $shaB }
            configuration = [ordered]@{ path = 'C:\fixture\forja.config.json'; digest = $configurationDigest }
            plan = [ordered]@{ digest = $planDigest; identity = 'ForjaExecutionPlan/v1' }
            dependencies = @(); category = 'Code'
            requiredChecks = @([ordered]@{ id = 'check'; order = 0; successCondition = 'exitCode == 0'; definitionDigest = (Get-ForjaObjectIdentity -InputObject $definition) })
            authorizationReference = [ordered]@{ authorizationId = [guid]::NewGuid().ToString('D'); action = 'ExecuteValidationPlan'; planDigest = $planDigest }
        }
        $now = [datetimeoffset]::UtcNow.ToString('o')
        $observation = [ordered]@{
            status = 'Current'; reason = 'ValidationSubjectCurrent'; observedAtUtc = $now; subjectDigest = $null
            repository = [ordered]@{ status = 'SUCCEEDED_VERIFIED'; repositoryRoot = $fixtureRoot; commonGitDirectory = $gitDirectory; objectFormat = 'sha1' }
            worktree = [ordered]@{ status = 'SUCCEEDED_VERIFIED'; identityMatches = $true; branchRef = 'refs/heads/feature/example'; head = $shaA; fileSafety = 'CleanIncludingIgnored'; trackedCount = 0; untrackedCount = 0; ignoredCount = 0; indexFlagCount = 0 }
            candidate = [ordered]@{ status = 'SUCCEEDED_VERIFIED'; commit = $shaA; tree = $shaB; isCommit = $true }
            configurationDigest = $configurationDigest; planDigest = $planDigest; dependencyDigest = (Get-ForjaObjectIdentity -InputObject @())
        }
        $observation.subjectDigest = Get-ForjaObjectIdentity -InputObject $observation
        $check = [ordered]@{
            id = 'check'; order = 0; successCondition = 'exitCode == 0'; outcome = 'PASS'; reason = 'ExitCodeZero'
            preObservation = $observation
            execution = [ordered]@{ processStarted = $true; executionStatus = 'Exited'; exitCode = 0; startedAtUtc = $now; endedAtUtc = $now; diagnosticReference = $null }
            postObservation = $observation
        }
        New-ForjaEvidence -ValidationSubject $subject -Environment ([ordered]@{ powershellVersion = '7.5'; osDescription = 'Windows'; gitPath = 'C:\git.exe'; gitSha256 = ('e' * 64); gitVersion = 'git version' }) -FinalObservation $observation -Timestamps ([ordered]@{ startedAtUtc = $now; endedAtUtc = $now }) -Checks @($check) -Aggregate ([ordered]@{ verification = 'PASS'; operationOutcome = 'SUCCEEDED_VERIFIED'; evidenceValidity = 'CURRENT'; applicable = $true; reason = 'AllRequiredChecksPassedAgainstCurrentSubject' })
    }
}

Describe 'FORJA candidate-bound validation and evidence' {
    It 'refuses a brace-wrapped authorization reference before native process start' -Tag 'GUID-REGRESSION' {
        $marker = Join-Path $TestDrive 'guid-process-marker.txt'
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'mark-start' -Arguments @('-NoProfile','-File',(Join-Path $script:RepositoryRoot 'tests/fixtures/write-marker-and-exit.ps1'),$marker,'0')))
        $fixture.Subject.AuthorizationReference.AuthorizationId = ([guid]$fixture.Authorization.AuthorizationId).ToString('B')
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'MalformedExpectedSubject'
        $result.Evidence | Should -BeNullOrEmpty
        $marker | Should -Not -Exist
    }

    It 'executes with a hyphenated reference and emits runtime and schema valid evidence' -Tag 'GUID-REGRESSION' {
        $marker = Join-Path $TestDrive 'valid-guid-process-marker.txt'
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'mark-start' -Arguments @('-NoProfile','-File',(Join-Path $script:RepositoryRoot 'tests/fixtures/write-marker-and-exit.ps1'),$marker,'0')))
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $marker | Should -Exist
        (Test-ForjaEvidence -Evidence $result.Evidence).IsValid | Should -BeTrue
        $schemaPath = Join-Path $script:RepositoryRoot 'schemas/forja-evidence-v1.schema.json'
        (Test-Json -Json (ConvertTo-ForjaEvidenceJson -Evidence $result.Evidence) -SchemaFile $schemaPath) | Should -BeTrue
    }

    It 'rejects digest-consistent invalid <Form> for <Field> in runtime and schema' -Tag 'GUID-REGRESSION' -ForEach @(
        foreach ($field in @('evidenceId','runId','authorizationId')) {
            foreach ($form in @('braces','parentheses','nonhyphenated','surrounding whitespace','trailing newline','nonhexadecimal')) {
                @{ Field = $field; Form = $form }
            }
        }
    ) {
        $evidence = ConvertFrom-ForjaEvidenceJson -Json (ConvertTo-ForjaEvidenceJson -Evidence (New-TestValidEvidence))
        $identifier = if ($Field -eq 'authorizationId') { $evidence.validationSubject.authorizationReference.authorizationId } else { $evidence[$Field] }
        $malformed = switch ($Form) {
            'braces' { '{' + $identifier + '}' }
            'parentheses' { '(' + $identifier + ')' }
            'nonhyphenated' { $identifier.Replace('-', '') }
            'surrounding whitespace' { ' ' + $identifier + ' ' }
            'trailing newline' { $identifier + "`n" }
            'nonhexadecimal' { 'g' + $identifier.Substring(1) }
        }
        if ($Field -eq 'authorizationId') { $evidence.validationSubject.authorizationReference.authorizationId = $malformed }
        else { $evidence[$Field] = $malformed }
        Update-TestEvidenceDigests -Evidence $evidence
        (Test-ForjaEvidence -Evidence $evidence).IsValid | Should -BeFalse
        $schemaPath = Join-Path $script:RepositoryRoot 'schemas/forja-evidence-v1.schema.json'
        (Test-Json -Json (ConvertTo-ForjaCanonicalJson -InputObject $evidence) -SchemaFile $schemaPath -ErrorAction SilentlyContinue) | Should -BeFalse
    }

    It 'accepts digest-consistent <Case> hyphenated identifiers in runtime and schema' -Tag 'GUID-REGRESSION' -ForEach @(
        @{ Case = 'uppercase' }, @{ Case = 'lowercase' }
    ) {
        $evidence = ConvertFrom-ForjaEvidenceJson -Json (ConvertTo-ForjaEvidenceJson -Evidence (New-TestValidEvidence))
        foreach ($field in @('evidenceId','runId')) {
            $evidence[$field] = if ($Case -eq 'uppercase') { $evidence[$field].ToUpperInvariant() } else { $evidence[$field].ToLowerInvariant() }
        }
        $auth = $evidence.validationSubject.authorizationReference
        $auth.authorizationId = if ($Case -eq 'uppercase') { $auth.authorizationId.ToUpperInvariant() } else { $auth.authorizationId.ToLowerInvariant() }
        Update-TestEvidenceDigests -Evidence $evidence
        (Test-ForjaEvidence -Evidence $evidence).IsValid | Should -BeTrue
        $schemaPath = Join-Path $script:RepositoryRoot 'schemas/forja-evidence-v1.schema.json'
        (Test-Json -Json (ConvertTo-ForjaCanonicalJson -InputObject $evidence) -SchemaFile $schemaPath) | Should -BeTrue
    }

    It 'preserves null authorization reference in non-PASS evidence and rejects malformed nonnull values' -Tag 'GUID-REGRESSION' {
        $evidence = ConvertFrom-ForjaEvidenceJson -Json (ConvertTo-ForjaEvidenceJson -Evidence (New-TestValidEvidence))
        $evidence.aggregate.verification = 'BLOCKED'
        $evidence.aggregate.operationOutcome = 'BLOCKED'
        $evidence.aggregate.applicable = $false
        $evidence.validationSubject.authorizationReference.authorizationId = $null
        $evidence.validationSubject.authorizationReference.planDigest = $null
        Update-TestEvidenceDigests -Evidence $evidence
        $schemaPath = Join-Path $script:RepositoryRoot 'schemas/forja-evidence-v1.schema.json'
        (Test-ForjaEvidence -Evidence $evidence).IsValid | Should -BeTrue
        (Test-Json -Json (ConvertTo-ForjaCanonicalJson -InputObject $evidence) -SchemaFile $schemaPath) | Should -BeTrue
        $evidence.validationSubject.authorizationReference.authorizationId = '{12345678-1234-1234-1234-123456789abc}'
        Update-TestEvidenceDigests -Evidence $evidence
        (Test-ForjaEvidence -Evidence $evidence).IsValid | Should -BeFalse
        (Test-Json -Json (ConvertTo-ForjaCanonicalJson -InputObject $evidence) -SchemaFile $schemaPath -ErrorAction SilentlyContinue) | Should -BeFalse
        $evidence.validationSubject.authorizationReference.authorizationId = $null
        $evidence.validationSubject.authorizationReference.planDigest = 'invalid'
        Update-TestEvidenceDigests -Evidence $evidence
        (Test-ForjaEvidence -Evidence $evidence).IsValid | Should -BeFalse
        (Test-Json -Json (ConvertTo-ForjaCanonicalJson -InputObject $evidence) -SchemaFile $schemaPath -ErrorAction SilentlyContinue) | Should -BeFalse
    }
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
        $schemaPath = Join-Path $PSScriptRoot '..\schemas\forja-evidence-v1.schema.json'
        (Test-Json -Json (ConvertTo-ForjaEvidenceJson -Evidence $result.Evidence) -SchemaFile $schemaPath) | Should -BeTrue
    }

    It 'binds execution to the exact registered linked worktree and refuses a sibling checkout' {
        $fixture = New-ValidationFixture
        $linked = Join-Path $TestDrive 'linked-task-checkout'
        $command = New-TestCommand -Id 'read-task-content' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-File',$script:ReadFileFixture,(Join-Path $linked 'tracked.txt'),(Join-Path $linked 'task-marker.txt'))
        Write-TestV2Configuration -Path $fixture.ConfigPath -Code @($command)
        Invoke-TestGit $fixture.Root @('add','--','forja.config.json') | Out-Null
        Invoke-TestGit $fixture.Root @('commit','-m','configure linked fixture') | Out-Null
        Invoke-TestGit $fixture.Root @('worktree','add','-b','feature/forja-006',$linked,'HEAD') | Out-Null
        Set-Content -LiteralPath (Join-Path $linked 'tracked.txt') -Value 'task checkout content' -NoNewline
        Invoke-TestGit $linked @('add','--','tracked.txt') | Out-Null
        Invoke-TestGit $linked @('commit','-m','distinct linked candidate') | Out-Null
        $repository = Get-ForjaRepositoryIdentity -RepositoryPath $linked
        $commit = Get-ForjaGitCommitObservation -RepositoryPath $linked -Commit (Invoke-TestGit $linked @('rev-parse','HEAD'))
        $record = Import-ForjaConfiguration -Path (Join-Path $linked 'forja.config.json')
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $record -RepositoryRoot $linked -Category Code
        $grant = New-ForjaPlanAuthorization -Decision Approved -PlanDigest $plan.PlanDigest -ConfigurationDigest $record.ConfigurationDigest -Grantor 'fixture-owner'
        $subject = [pscustomobject]@{
            RepositoryRoot = $repository.RepositoryRoot; CommonGitDirectory = $repository.GitCommonDirectory; WorktreePath = $linked
            BranchRef = 'refs/heads/feature/forja-006'; CandidateCommit = $commit.Commit; CommitTree = $commit.Tree
            TaskId = 'FORJA-005'; Owner = 'fixture-owner'; ScopeRevision = 'linked-worktree-test'
            ConfigurationDigest = $record.ConfigurationDigest; PlanDigest = $plan.PlanDigest; Category = 'Code'
            RequiredChecks = @($plan.Commands | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Order = [array]::IndexOf($plan.Commands,$_); SuccessCondition = 'exitCode == 0' } })
            AuthorizationReference = [pscustomobject]@{ AuthorizationId = $grant.AuthorizationId; Action = 'ExecuteValidationPlan'; PlanDigest = $plan.PlanDigest }
            Dependencies = @([pscustomobject]@{ Path = $script:ReadFileFixture; Sha256 = (Get-ForjaSha256 -Path $script:ReadFileFixture); Kind = 'ExternalFile' })
        }
        $wrong = Invoke-ForjaValidation -ConfigurationPath (Join-Path $linked 'forja.config.json') -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $subject -Authorization $grant
        $wrong.Outcome | Should -BeIn @('BLOCKED','REFUSED')
        (Test-Path -LiteralPath (Join-Path $linked 'task-marker.txt')) | Should -BeFalse
        $right = Invoke-ForjaValidation -ConfigurationPath (Join-Path $linked 'forja.config.json') -RepositoryRoot $linked -Category Code -ExpectedSubject $subject -Authorization $grant
        (Get-Content -Raw -LiteralPath (Join-Path $linked 'task-marker.txt')).Trim() | Should -Be 'task checkout content'
        (Test-Path -LiteralPath (Join-Path $fixture.Root 'task-marker.txt')) | Should -BeFalse
        $right.VerificationStatus | Should -Not -Be 'PASS'
        $worktreeMetadata = Get-ChildItem -LiteralPath (Join-Path $repository.GitCommonDirectory 'worktrees') -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $worktreeMetadata) {
            (Save-ForjaEvidence -Evidence $right.Evidence -Path (Join-Path $worktreeMetadata.FullName 'forja-test-evidence.json')).Reason | Should -Be 'StorageInsideValidatedRepository'
        }
    }

    It 'preserves a failed check separately from operation outcome' {
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'fail' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:FailureFixture, '7')), (New-TestCommand -Id 'unreached' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '--version')))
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

    It 'refuses a grant that does not match the subject authorization reference' {
        $marker = Join-Path $TestDrive 'mismatched-authorization.txt'
        $scriptPath = Join-Path $TestDrive 'auth-marker.ps1'
        Set-Content -LiteralPath $scriptPath -Value "Set-Content -LiteralPath '$marker' -Value 'started' -NoNewline" -NoNewline
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'authorization-check' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-File',$scriptPath)))
        $fixture.Subject.AuthorizationReference.AuthorizationId = [guid]::NewGuid().ToString('D')
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'AuthorizationReferenceMismatch'
        $marker | Should -Not -Exist
    }

    It 'blocks a structurally valid empty category at the plan boundary' {
        $fixture = New-ValidationFixture
        $emptyConfiguration = Import-ForjaConfiguration -Path $fixture.ConfigPath
        $emptyConfiguration.Configuration.checks.Code = @()
        { New-ForjaExecutionPlan -ConfigurationRecord $emptyConfiguration -RepositoryRoot $fixture.Root -Category Code } | Should -Throw '*at least one check*'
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
        $contradictory = ConvertFrom-ForjaEvidenceJson -Json (ConvertTo-ForjaEvidenceJson -Evidence $result.Evidence)
        $contradictory.finalObservation.status = 'Changed'
        $evidenceModule = Get-Module Forja.Evidence
        & $evidenceModule { param($value) $value.integrity.evidenceDigest = Get-ForjaEvidenceDigest -Evidence $value } $contradictory
        (Test-ForjaEvidence -Evidence $contradictory).IsValid | Should -BeFalse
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
        $metadataTarget = Join-Path $fixture.Subject.CommonGitDirectory 'forja-test-evidence.json'
        (Save-ForjaEvidence -Evidence $result.Evidence -Path $metadataTarget).Reason | Should -Be 'StorageInsideValidatedRepository'
        $worktreeTarget = Join-Path $fixture.Subject.WorktreePath 'forja-test-evidence.json'
        (Save-ForjaEvidence -Evidence $result.Evidence -Path $worktreeTarget).Reason | Should -Be 'StorageInsideValidatedRepository'
        $writeFailureParent = Join-Path $TestDrive 'evidence-parent-file'
        Set-Content -LiteralPath $writeFailureParent -Value 'not-a-directory' -NoNewline
        (Save-ForjaEvidence -Evidence $result.Evidence -Path (Join-Path $writeFailureParent 'evidence.json')).Reason | Should -Be 'StorageDirectoryUnavailable'
    }

    It 'refuses a reparse-point storage ancestor when the disposable fixture supports links' {
        $fixture = New-ValidationFixture
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $targetRoot = Join-Path $TestDrive 'reparse-target'
        $linkRoot = Join-Path $TestDrive 'reparse-link'
        New-Item -ItemType Directory -Path $targetRoot | Out-Null
        try { New-Item -ItemType SymbolicLink -Path $linkRoot -Target $targetRoot -ErrorAction Stop | Out-Null }
        catch {
            try { New-Item -ItemType Junction -Path $linkRoot -Target $targetRoot -ErrorAction Stop | Out-Null }
            catch { Set-ItResult -Skipped -Because 'Reparse-point creation is unavailable in this disposable test context.'; return }
        }
        $save = Save-ForjaEvidence -Evidence $result.Evidence -Path (Join-Path $linkRoot 'evidence.json')
        $save.Reason | Should -Be 'StoragePathHasReparsePoint'
    }

    It 'refuses evidence storage in the main and sibling linked worktrees of a disposable repository' -Tag 'CR-FINAL-004' {
        $fixture = New-ValidationFixture
        $linkedA = Join-Path $TestDrive 'storage-linked-a'
        $linkedB = Join-Path $TestDrive 'storage-linked-b'
        Invoke-TestGit $fixture.Root @('worktree','add','-b','feature/storage-a',$linkedA,'HEAD') | Out-Null
        Invoke-TestGit $fixture.Root @('worktree','add','-b','feature/storage-b',$linkedB,'HEAD') | Out-Null
        $repository = Get-ForjaRepositoryIdentity -RepositoryPath $linkedA
        $commit = Get-ForjaGitCommitObservation -RepositoryPath $linkedA -Commit (Invoke-TestGit $linkedA @('rev-parse','HEAD'))
        $record = Import-ForjaConfiguration -Path (Join-Path $linkedA 'forja.config.json')
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $record -RepositoryRoot $linkedA -Category Code
        $grant = New-ForjaPlanAuthorization -Decision Approved -PlanDigest $plan.PlanDigest -ConfigurationDigest $record.ConfigurationDigest -Grantor 'fixture-owner'
        $subject = [pscustomobject]@{
            RepositoryRoot = $repository.RepositoryRoot; CommonGitDirectory = $repository.GitCommonDirectory; WorktreePath = $linkedA
            BranchRef = 'refs/heads/feature/storage-a'; CandidateCommit = $commit.Commit; CommitTree = $commit.Tree
            TaskId = 'FORJA-005'; Owner = 'fixture-owner'; ScopeRevision = 'storage-test'
            ConfigurationDigest = $record.ConfigurationDigest; PlanDigest = $plan.PlanDigest; Category = 'Code'
            RequiredChecks = @([pscustomobject]@{ Id = $plan.Commands[0].Id; Order = 0; SuccessCondition = 'exitCode == 0' })
            AuthorizationReference = [pscustomobject]@{ AuthorizationId = $grant.AuthorizationId; Action = 'ExecuteValidationPlan'; PlanDigest = $plan.PlanDigest }
            Dependencies = @()
        }
        $result = Invoke-ForjaValidation -ConfigurationPath (Join-Path $linkedA 'forja.config.json') -RepositoryRoot $linkedA -Category Code -ExpectedSubject $subject -Authorization $grant
        $result.VerificationStatus | Should -Be 'PASS'
        foreach ($checkout in @($fixture.Root,$linkedA,$linkedB)) {
            $destination = Join-Path $checkout 'forja-evidence-probe.json'
            (Save-ForjaEvidence -Evidence $result.Evidence -Path $destination).Reason | Should -Be 'StorageInsideValidatedRepository'
            $destination | Should -Not -Exist
        }
    }

    It 'refuses arbitrary PowerShell command strings before native start' {
        $marker = Join-Path $TestDrive 'unsupported-command-marker.txt'
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'unsupported-command' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '-Command', "Set-Content -LiteralPath '$marker' -Value started")))
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'UnsupportedInterpreterCommandInput'
        $marker | Should -Not -Exist
        $result.Evidence.checks[0].outcome | Should -Be 'NOT RUN'
    }

    It 'rejects a repository file declared as an external dependency' {
        $fixture = New-ValidationFixture -CommandsForRoot { param($root) New-TestCommand -Id 'wrong-kind' -Arguments @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', (Join-Path $root 'tracked.txt')) }
        $fixture.Subject.Dependencies = @([pscustomobject]@{ Path = (Join-Path $fixture.Root 'tracked.txt'); Sha256 = (Get-ForjaSha256 -Path (Join-Path $fixture.Root 'tracked.txt')); Kind = 'ExternalFile' })
        $fixture.Subject.RequiredChecks[0].Id | Should -Be 'wrong-kind'
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'DependencyKindMismatch'
        $result.VerificationStatus | Should -Not -Be 'PASS'
        $result.Evidence | Should -BeNullOrEmpty
    }

    It 'rejects digest-consistent aggregate PASS with <_>' -Tag 'CR-FINAL-001' -ForEach @('repository refusal', 'worktree refusal', 'identity mismatch', 'unsafe files', 'subject unsafe file safety', 'tracked changes', 'untracked files', 'ignored files', 'index flags', 'candidate refusal', 'noncommit candidate', 'missing authorization ID', 'missing authorization plan', 'registered path mismatch', 'actual path mismatch', 'branch mismatch', 'head mismatch', 'tree mismatch', 'configuration mismatch') {
        $case = $_
        $valid = New-TestValidEvidence
        $evidence = ConvertFrom-ForjaEvidenceJson -Json (ConvertTo-ForjaEvidenceJson -Evidence $valid)
        $observations = @($evidence.finalObservation, $evidence.checks[0].preObservation, $evidence.checks[0].postObservation)
        switch ($case) {
            'repository refusal' { foreach ($observation in $observations) { $observation.repository.status = 'REFUSED' } }
            'worktree refusal' { foreach ($observation in $observations) { $observation.worktree.status = 'REFUSED' } }
            'identity mismatch' { foreach ($observation in $observations) { $observation.worktree.identityMatches = $false } }
            'unsafe files' { foreach ($observation in $observations) { $observation.worktree.fileSafety = 'BlockedByFileState' } }
            'subject unsafe file safety' { $evidence.validationSubject.worktree.fileSafety = 'BlockedByFileState' }
            'tracked changes' { foreach ($observation in $observations) { $observation.worktree.trackedCount = 1 } }
            'untracked files' { foreach ($observation in $observations) { $observation.worktree.untrackedCount = 1 } }
            'ignored files' { foreach ($observation in $observations) { $observation.worktree.ignoredCount = 1 } }
            'index flags' { foreach ($observation in $observations) { $observation.worktree.indexFlagCount = 1 } }
            'candidate refusal' { foreach ($observation in $observations) { $observation.candidate.status = 'REFUSED' } }
            'noncommit candidate' { foreach ($observation in $observations) { $observation.candidate.isCommit = $false } }
            'missing authorization ID' { $evidence.validationSubject.authorizationReference.authorizationId = $null }
            'missing authorization plan' { $evidence.validationSubject.authorizationReference.planDigest = $null }
            'registered path mismatch' { $evidence.validationSubject.worktree.registeredPath = 'C:\other' }
            'actual path mismatch' { $evidence.validationSubject.worktree.actualPath = 'C:\other' }
            'branch mismatch' { foreach ($observation in $observations) { $observation.worktree.branchRef = 'refs/heads/feature/other' } }
            'head mismatch' { foreach ($observation in $observations) { $observation.worktree.head = ('f' * 40) } }
            'tree mismatch' { foreach ($observation in $observations) { $observation.candidate.tree = ('f' * 40) } }
            'configuration mismatch' { foreach ($observation in $observations) { $observation.configurationDigest = ('f' * 64) } }
        }
        Update-TestEvidenceDigests -Evidence $evidence
        (Test-ForjaEvidence -Evidence $evidence).IsValid | Should -BeFalse
        if ($case -notin @('registered path mismatch','actual path mismatch','branch mismatch','head mismatch','tree mismatch','configuration mismatch')) {
            $schemaPath = Join-Path $PSScriptRoot '..\schemas\forja-evidence-v1.schema.json'
            (Test-Json -Json (ConvertTo-ForjaCanonicalJson -InputObject $evidence) -SchemaFile $schemaPath) | Should -BeFalse
        }
    }

    It 'rejects PASS when the <_> observation alone records a refused worktree' -Tag 'CR-FINAL-001' -ForEach @('pre','post','final') {
        $valid = New-TestValidEvidence
        $evidence = ConvertFrom-ForjaEvidenceJson -Json (ConvertTo-ForjaEvidenceJson -Evidence $valid)
        $observation = switch ($_) {
            'pre' { $evidence.checks[0].preObservation }
            'post' { $evidence.checks[0].postObservation }
            'final' { $evidence.finalObservation }
        }
        $observation.worktree.status = 'REFUSED'
        Update-TestEvidenceDigests -Evidence $evidence
        (Test-ForjaEvidence -Evidence $evidence).IsValid | Should -BeFalse
        $schemaPath = Join-Path $PSScriptRoot '..\schemas\forja-evidence-v1.schema.json'
        (Test-Json -Json (ConvertTo-ForjaCanonicalJson -InputObject $evidence) -SchemaFile $schemaPath) | Should -BeFalse
    }

    It 'refuses inline PowerShell input hidden behind a declared file argument' -Tag 'CR-FINAL-003' {
        $marker = Join-Path $TestDrive 'inline-command-marker.txt'
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'inline-input' -Arguments @('-NoProfile','-NonInteractive','-CommandWithArgs',"Set-Content -LiteralPath '$marker' -Value started",'-File',$script:FailureFixture)))
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Evidence.checks[0].outcome | Should -Be 'NOT RUN'
        $marker | Should -Not -Exist
    }

    It 'refuses a relative PowerShell file operand before process start' -Tag 'CR-FINAL-003' {
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'relative-file' -Arguments @('-NoProfile','-File','forja.config.json')))
        $fixture.Subject.Dependencies = @([pscustomobject]@{ Path = $fixture.ConfigPath; Sha256 = (Get-ForjaSha256 -Path $fixture.ConfigPath); Kind = 'RepositoryFile' })
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Evidence.checks[0].outcome | Should -Be 'NOT RUN'
    }

    It 'refuses an undeclared absolute PowerShell file before process start' -Tag 'CR-FINAL-003' {
        $marker = Join-Path $TestDrive 'undeclared-file-marker.txt'
        $scriptPath = Join-Path $TestDrive 'undeclared-input.ps1'
        Set-Content -LiteralPath $scriptPath -Value "Set-Content -LiteralPath '$marker' -Value started" -NoNewline
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'undeclared-file' -Arguments @('-NoProfile','-File',$scriptPath)))
        $fixture.Subject.Dependencies = @()
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Evidence.checks[0].outcome | Should -Be 'NOT RUN'
        $result.Evidence.checks[0].execution.processStarted | Should -BeFalse
        $marker | Should -Not -Exist
    }

    It 'refuses unsupported PowerShell startup grammar: <Name>' -Tag 'CR-FINAL-003' -ForEach @(
        @{ Name = 'abbreviated inline command'; Invocation = @('-NoProfile','-C','Write-Output hidden','--version') },
        @{ Name = 'version with trailing input'; Invocation = @('--version','-File',(Join-Path $PSScriptRoot 'fixtures/exit-with-code.ps1')) },
        @{ Name = 'unsupported startup switch'; Invocation = @('-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'fixtures/exit-with-code.ps1'),'0') },
        @{ Name = 'duplicate startup switch'; Invocation = @('-NoProfile','-NoProfile','--version') },
        @{ Name = 'missing file operand'; Invocation = @('-NoProfile','-File') }
    ) {
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'unsupported-startup' -Arguments $Invocation))
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Evidence.checks[0].outcome | Should -Be 'NOT RUN'
        $result.Evidence.checks[0].execution.processStarted | Should -BeFalse
    }

    It 'supports the exact -f form and treats arguments after its operand as script arguments' -Tag 'CR-FINAL-003' {
        $scriptPath = Join-Path $TestDrive 'supported-input.ps1'
        Set-Content -LiteralPath $scriptPath -Value "Write-Output 'supported'" -NoNewline
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'supported-file' -Arguments @('-NoProfile','-NonInteractive','-f',$scriptPath,'-CommandWithArgs')))
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.VerificationStatus | Should -Be 'PASS'
    }

    It 'preserves ordered NOT RUN evidence when a declared dependency is unavailable' -Tag 'CR-FINAL-005' {
        $fixture = New-ValidationFixture
        $missing = Join-Path $TestDrive 'missing-dependency.ps1'
        $fixture.Subject.Dependencies = @([pscustomobject]@{ Path = $missing; Sha256 = ('a' * 64); Kind = 'ExternalFile' })
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Evidence | Should -Not -BeNullOrEmpty
        $result.Evidence.validationSubject.dependencies[0].sha256 | Should -Be ('a' * 64)
        $result.Evidence.checks[0].outcome | Should -Be 'NOT RUN'
        $result.Evidence.checks[0].execution.processStarted | Should -BeFalse
        $result.Evidence.unavailableDependencies | Should -Contain 'SupportedDependencyUnavailable'
    }

    It 'preserves an uncertain first check and unreached second check after a dependency disappears' -Tag 'CR-FINAL-005' {
        $dependency = Join-Path $TestDrive 'disappearing-dependency.txt'
        Set-Content -LiteralPath $dependency -Value 'present' -NoNewline
        $remover = Join-Path $TestDrive 'remove-disposable-dependency.ps1'
        Set-Content -LiteralPath $remover -Value 'param([string]$Path) Remove-Item -LiteralPath $Path' -NoNewline
        $commands = @(
            (New-TestCommand -Id 'remove-dependency' -Arguments @('-NoProfile','-File',$remover,$dependency)),
            (New-TestCommand -Id 'unreached' -Arguments @('--version'))
        )
        $fixture = New-ValidationFixture -Commands $commands
        $fixture.Subject.Dependencies += [pscustomobject]@{ Path = $dependency; Sha256 = (Get-ForjaSha256 -Path $dependency); Kind = 'ExternalFile' }
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'UNKNOWN'
        $result.VerificationStatus | Should -Be 'BLOCKED'
        $result.Evidence.checks[0].outcome | Should -Be 'PASS'
        $result.Evidence.checks[1].outcome | Should -Be 'NOT RUN'
        $result.Evidence.checks[1].execution.processStarted | Should -BeFalse
        $result.Evidence.unavailableDependencies | Should -Contain 'SupportedDependencyUnavailable'
    }

    It 'refuses an unsupported expected success condition before starting a process' -Tag 'CR-FINAL-005' {
        $marker = Join-Path $TestDrive 'unsupported-condition-marker.txt'
        $fixture = New-ValidationFixture -Commands @((New-TestCommand -Id 'condition' -Arguments @('-NoProfile','-File',$script:ReadFileFixture,(Join-Path $TestDrive 'input.txt'),$marker)))
        $fixture.Subject.RequiredChecks[0].SuccessCondition = 'always'
        $result = Invoke-ForjaValidation -ConfigurationPath $fixture.ConfigPath -RepositoryRoot $fixture.Root -Category Code -ExpectedSubject $fixture.Subject -Authorization $fixture.Authorization
        $result.Outcome | Should -Be 'REFUSED'
        $result.VerificationStatus | Should -Be 'BLOCKED'
        $marker | Should -Not -Exist
    }
}
