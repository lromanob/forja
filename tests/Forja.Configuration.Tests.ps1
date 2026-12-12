BeforeAll {
    $script:RepositoryRoot = Split-Path -Parent $PSScriptRoot
    $script:ModuleRoot = Join-Path $script:RepositoryRoot 'src/Forja.Configuration'
    Import-Module (Join-Path $script:ModuleRoot 'Forja.Configuration.psm1') -Force
    Import-Module (Join-Path $script:ModuleRoot 'Forja.Identity.psm1') -Force
    Import-Module (Join-Path $script:ModuleRoot 'Forja.Plan.psm1') -Force
    Import-Module (Join-Path $script:ModuleRoot 'Forja.Trust.psm1') -Force
    Import-Module (Join-Path $script:ModuleRoot 'Forja.Execution.psm1') -Force

    $script:PowerShellPath = (Get-Process -Id $PID).Path
    $script:WriterFixture = Join-Path $PSScriptRoot 'fixtures/write-arguments.ps1'
    $script:FailureFixture = Join-Path $PSScriptRoot 'fixtures/exit-with-code.ps1'
    $script:ReplaceFixture = Join-Path $PSScriptRoot 'fixtures/replace-file.ps1'
    $script:SchemaPath = Join-Path $script:RepositoryRoot 'schemas/forja-config-v2.schema.json'

    function New-TestCommand {
        param(
            [string]$Id = 'test-command',
            [string[]]$Arguments = @('--version'),
            [string]$Executable = $script:PowerShellPath,
            [ValidateSet('absolute', 'path')][string]$Resolution = 'absolute',
            [object[]]$Variables = @()
        )
        [ordered]@{
            id = $Id
            executable = [ordered]@{ name = $Executable; resolution = $Resolution }
            arguments = @($Arguments)
            workingDirectory = 'repositoryRoot'
            environment = [ordered]@{ inherit = $false; variables = @($Variables) }
        }
    }

    function New-TestConfiguration {
        param([object[]]$Code = @((New-TestCommand)), [object[]]$Docs = @())
        [ordered]@{
            schemaVersion = 2
            projectName = 'Test Project'
            task = [ordered]@{
                idPattern = '^[A-Z]+-[0-9]+$'
                branchPrefix = 'feature/'
            }
            repository = [ordered]@{
                baseBranch = 'main'
                worktreeDirectory = '../.forja-worktrees'
            }
            checks = [ordered]@{ Code = @($Code); Docs = @($Docs) }
        }
    }

    function Write-TestConfiguration {
        param($Configuration, [string]$Path)
        $Configuration | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $Path -NoNewline
    }

    function New-TestPlanAndGrant {
        param([string]$ConfigurationPath, [string]$Root, [ValidateSet('Approved', 'Denied')][string]$Decision = 'Approved')
        $record = Import-ForjaConfiguration -Path $ConfigurationPath
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $record -RepositoryRoot $Root -Category Code
        $grant = New-ForjaPlanAuthorization -Decision $Decision -PlanDigest $plan.PlanDigest -ConfigurationDigest $plan.ConfigurationDigest -Grantor 'test-owner'
        return [pscustomobject]@{ Record = $record; Plan = $plan; Grant = $grant }
    }
}

Describe 'FORJA configuration v2 validation' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
    }

    It 'loads a valid configuration' {
        Write-TestConfiguration -Configuration (New-TestConfiguration) -Path $script:ConfigPath
        $record = Import-ForjaConfiguration -Path $script:ConfigPath
        $record.SchemaVersion | Should -Be 2
        $record.ConfigurationDigest | Should -Match '^[0-9a-f]{64}$'
    }

    It 'rejects malformed JSON' {
        '{"schemaVersion":2' | Set-Content -LiteralPath $script:ConfigPath -NoNewline
        { Import-ForjaConfiguration -Path $script:ConfigPath } | Should -Throw '*Malformed JSON*'
    }

    It 'rejects an unsupported schema version' {
        $configuration = New-TestConfiguration
        $configuration.schemaVersion = 1
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*Unsupported schemaVersion*'
    }

    It 'rejects a missing required field' {
        $configuration = New-TestConfiguration
        $configuration.Remove('projectName')
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*Missing required field*'
    }

    It 'rejects an invalid field type without coercion' {
        $configuration = New-TestConfiguration
        $configuration.projectName = 42
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*Expected a string*'
    }

    It 'rejects null and empty required strings' -ForEach @($null, '') {
        param($Value)
        $configuration = New-TestConfiguration
        $configuration.projectName = $Value
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw
    }

    It 'rejects unknown fields' {
        $configuration = New-TestConfiguration
        $configuration.unexpected = $true
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*Unexpected field*'
    }

    It 'rejects duplicate or case-ambiguous keys' {
        $json = (New-TestConfiguration | ConvertTo-Json -Depth 30)
        $json = $json -replace '"projectName": "Test Project",', '"projectName": "Test Project", "ProjectName": "Other",'
        $json | Set-Content -LiteralPath $script:ConfigPath -NoNewline
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*Duplicate or ambiguous JSON key*'
    }

    It 'rejects an invalid executable representation' {
        $configuration = New-TestConfiguration
        $configuration.checks.Code[0].executable = 'pwsh'
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*executable*'
    }

    It 'rejects a non-string argument' {
        $configuration = New-TestConfiguration
        $configuration.checks.Code[0].arguments = @('--version', 7)
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*Expected a string*'
    }

    It 'rejects legacy executable command strings' {
        $configuration = New-TestConfiguration
        $configuration.checks.Code = @('pwsh --version')
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*legacy command strings*'
    }

    It 'rejects self-authorizing configuration' {
        $configuration = New-TestConfiguration
        $configuration.authorization = [ordered]@{ trusted = $true }
        Write-TestConfiguration $configuration $script:ConfigPath
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*Unexpected field*'
    }

    It 'agrees with the published schema for representative valid and invalid documents' {
        $valid = New-TestConfiguration
        Write-TestConfiguration $valid $script:ConfigPath
        (Test-Json -Path $script:ConfigPath -SchemaFile $script:SchemaPath) | Should -BeTrue
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Not -Throw

        $invalid = New-TestConfiguration
        $invalid.checks.Code[0].arguments = @('ok', 3)
        Write-TestConfiguration $invalid $script:ConfigPath
        (Test-Json -Path $script:ConfigPath -SchemaFile $script:SchemaPath -ErrorAction SilentlyContinue) | Should -BeFalse
        { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw
    }
}

Describe 'Configuration and execution-plan identity' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
        Write-TestConfiguration -Configuration (New-TestConfiguration) -Path $script:ConfigPath
    }

    It 'produces a stable known identity for canonical content' {
        $identity = Get-ForjaObjectIdentity -InputObject ([ordered]@{ b = 2; a = 'one' })
        $identity | Should -Be '7a9a3db4467bcafabfe99a3c0e019a28f3c3bc979bc884887d8d76fccdc60e08'
    }

    It 'produces the same plan identity for the same effective input' {
        $first = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $second = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $second.Plan.PlanDigest | Should -BeExactly $first.Plan.PlanDigest
    }

    It 'changes plan identity when executable selection changes' {
        $first = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $configuration = New-TestConfiguration -Code @((New-TestCommand -Executable 'pwsh' -Resolution path))
        Write-TestConfiguration $configuration $script:ConfigPath
        $second = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $second.Plan.PlanDigest | Should -Not -BeExactly $first.Plan.PlanDigest
    }

    It 'changes plan identity when arguments change' {
        $first = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $configuration = New-TestConfiguration -Code @((New-TestCommand -Arguments @('-NoLogo', '--version')))
        Write-TestConfiguration $configuration $script:ConfigPath
        $second = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $second.Plan.PlanDigest | Should -Not -BeExactly $first.Plan.PlanDigest
    }

    It 'changes plan identity when the relevant working context changes' {
        $otherRoot = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'other-root')
        $first = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $second = New-TestPlanAndGrant $script:ConfigPath $otherRoot.FullName
        $second.Plan.PlanDigest | Should -Not -BeExactly $first.Plan.PlanDigest
    }

    It 'changes configuration identity when reviewed configuration changes' {
        $first = Import-ForjaConfiguration $script:ConfigPath
        $configuration = New-TestConfiguration
        $configuration.projectName = 'Changed project'
        Write-TestConfiguration $configuration $script:ConfigPath
        $second = Import-ForjaConfiguration $script:ConfigPath
        $second.ConfigurationDigest | Should -Not -BeExactly $first.ConfigurationDigest
    }

    It 'redacts environment values in plan preview' {
        $configuration = New-TestConfiguration -Code @((New-TestCommand -Variables @([ordered]@{ name = 'FIXTURE_SECRET'; value = 'do-not-display' })))
        Write-TestConfiguration $configuration $script:ConfigPath
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $previewJson = Get-ForjaExecutionPlanPreview $subject.Plan | ConvertTo-Json -Depth 20
        $previewJson | Should -Not -Match 'do-not-display'
        $previewJson | Should -Match '<redacted>'
    }
}

Describe 'Authorization and guarded native execution' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
        $script:SideEffectPath = Join-Path $TestDrive 'arguments.txt'
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $script:SideEffectPath, 'one two', 'three&four')
        Write-TestConfiguration -Configuration (New-TestConfiguration -Code @((New-TestCommand -Arguments $arguments))) -Path $script:ConfigPath
    }

    It 'does not execute while previewing' {
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $null = Get-ForjaExecutionPlanPreview $subject.Plan
        $script:SideEffectPath | Should -Not -Exist
    }

    It 'blocks missing authorization without side effects' {
        $result = Invoke-ForjaAuthorizedPlan -ConfigurationPath $script:ConfigPath -RepositoryRoot $TestDrive -Category Code -Authorization $null
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'MissingAuthorization'
        $script:SideEffectPath | Should -Not -Exist
    }

    It 'refuses explicit denial without side effects' {
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive -Decision Denied
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'ExplicitDenial'
        $script:SideEffectPath | Should -Not -Exist
    }

    It 'refuses authorization for a different plan' {
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $subject.Grant.PlanDigest = ('0' * 64)
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'AuthorizationSubjectMismatch'
        $script:SideEffectPath | Should -Not -Exist
    }

    It 'refuses changed configuration between preview and invocation' {
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $configuration = New-TestConfiguration -Code @((New-TestCommand -Arguments @('--version')))
        Write-TestConfiguration $configuration $script:ConfigPath
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'AuthorizationSubjectMismatch'
        $script:SideEffectPath | Should -Not -Exist
    }

    It 'stops before the next command when configuration changes during execution' {
        $replacementPath = Join-Path $TestDrive 'replacement.config.json'
        $replaceArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:ReplaceFixture, $replacementPath, $script:ConfigPath)
        $writeArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $script:SideEffectPath, 'must-not-run')
        $commands = @(
            (New-TestCommand -Id 'replace-configuration' -Arguments $replaceArguments),
            (New-TestCommand -Id 'write-side-effect' -Arguments $writeArguments)
        )
        $configuration = New-TestConfiguration -Code $commands
        Write-TestConfiguration $configuration $script:ConfigPath
        $replacement = New-TestConfiguration -Code $commands
        $replacement.projectName = 'Changed during execution'
        Write-TestConfiguration $replacement $replacementPath

        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'PARTIAL'
        $result.Reason | Should -Be 'PlanChangedAfterInvocation'
        $result.CommandResults.Count | Should -Be 1
        $script:SideEffectPath | Should -Not -Exist
    }

    It 'blocks unknown executable resolution' {
        $configuration = New-TestConfiguration -Code @((New-TestCommand -Executable 'forja-command-that-does-not-exist' -Resolution path))
        Write-TestConfiguration $configuration $script:ConfigPath
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $null
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'PlanUnavailable'
        $result.Diagnostic | Should -Match 'Executable could not be resolved'
        $script:SideEffectPath | Should -Not -Exist
    }

    It 'executes the exact authorized harmless fixture' {
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.CommandResults[0].ExitCode | Should -Be 0
        $script:SideEffectPath | Should -Exist
    }

    It 'preserves native argument boundaries' {
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        @(Get-Content -LiteralPath $script:SideEffectPath) | Should -Be @('one two', 'three&four')
    }

    It 'refuses reuse of a consumed authorization in the current module instance' {
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $first = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        [System.IO.File]::Delete($script:SideEffectPath)
        $second = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $first.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $second.Outcome | Should -Be 'REFUSED'
        $second.Reason | Should -Be 'AuthorizationAlreadyConsumed'
        $script:SideEffectPath | Should -Not -Exist
    }

    It 'reports native execution failure and the actual exit code' {
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:FailureFixture, '23')
        Write-TestConfiguration -Configuration (New-TestConfiguration -Code @((New-TestCommand -Arguments $arguments))) -Path $script:ConfigPath
        $subject = New-TestPlanAndGrant $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'UNKNOWN'
        $result.Reason | Should -Be 'NativeProcessExitedNonZero'
        $result.CommandResults[0].ExitCode | Should -Be 23
    }

    It 'leaves the legacy unrestricted execution path unavailable' {
        $legacyScript = Join-Path $script:RepositoryRoot 'scripts/forja-validate.ps1'
        { & $legacyScript -Mode Code } | Should -Throw '*legacy validation script is disabled*'
        (Get-Content -Raw -LiteralPath $legacyScript) | Should -Not -Match 'ScriptBlock.*Create|Invoke-Expression'
    }
}
