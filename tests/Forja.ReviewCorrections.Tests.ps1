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
    $script:JsonWriterFixture = Join-Path $PSScriptRoot 'fixtures/write-arguments-json.ps1'
    $script:FailureFixture = Join-Path $PSScriptRoot 'fixtures/exit-with-code.ps1'
    $script:MarkerFailureFixture = Join-Path $PSScriptRoot 'fixtures/write-marker-and-exit.ps1'
    $script:OutputFixture = Join-Path $PSScriptRoot 'fixtures/write-output.ps1'
    $script:ReplaceFixture = Join-Path $PSScriptRoot 'fixtures/replace-file.ps1'
    $script:SchemaPath = Join-Path $script:RepositoryRoot 'schemas/forja-config-v2.schema.json'

    function New-CorrectionCommand {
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

    function New-CorrectionConfiguration {
        param([object[]]$Code = @((New-CorrectionCommand)), [object[]]$Docs = @())
        [ordered]@{
            schemaVersion = 2
            projectName = 'Correction Test Project'
            task = [ordered]@{ idPattern = '^[A-Z]+-[0-9]+$'; branchPrefix = 'feature/' }
            repository = [ordered]@{ baseBranch = 'main'; worktreeDirectory = '../.forja-worktrees' }
            checks = [ordered]@{ Code = @($Code); Docs = @($Docs) }
        }
    }

    function Write-CorrectionConfiguration {
        param($Configuration, [string]$Path)
        $Configuration | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $Path -NoNewline
    }

    function New-CorrectionSubject {
        param(
            [string]$ConfigurationPath,
            [string]$Root,
            [datetimeoffset]$GrantedAtUtc = [datetimeoffset]::UtcNow,
            [datetimeoffset]$ExpiresAtUtc = ([datetimeoffset]::UtcNow.AddMinutes(15))
        )
        $record = Import-ForjaConfiguration -Path $ConfigurationPath
        $plan = New-ForjaExecutionPlan -ConfigurationRecord $record -RepositoryRoot $Root -Category Code
        $grant = New-ForjaPlanAuthorization -Decision Approved -PlanDigest $plan.PlanDigest -ConfigurationDigest $plan.ConfigurationDigest -Grantor 'correction-test-owner' -GrantedAtUtc $GrantedAtUtc -ExpiresAtUtc $ExpiresAtUtc
        [pscustomobject]@{ Record = $record; Plan = $plan; Grant = $grant }
    }

    function Copy-CorrectionAuthorization {
        param($Authorization)
        [pscustomobject][ordered]@{
            Type = $Authorization.Type
            AuthorizationId = $Authorization.AuthorizationId
            Action = $Authorization.Action
            Decision = $Authorization.Decision
            PlanDigest = $Authorization.PlanDigest
            ConfigurationDigest = $Authorization.ConfigurationDigest
            Grantor = $Authorization.Grantor
            GrantedAtUtc = $Authorization.GrantedAtUtc
            ExpiresAtUtc = $Authorization.ExpiresAtUtc
            SingleUse = $Authorization.SingleUse
        }
    }

    function Set-CorrectionClock {
        param([datetimeoffset[]]$Times)
        $queue = [System.Collections.Generic.Queue[datetimeoffset]]::new()
        foreach ($time in $Times) { $queue.Enqueue($time) }
        $last = $Times[-1]
        $provider = { if ($queue.Count -gt 0) { $queue.Dequeue() } else { $last } }.GetNewClosure()
        $module = Get-Module Forja.Execution
        & $module { param([scriptblock]$Provider) $script:ForjaUtcNowProvider = $Provider } $provider
    }

    function Reset-CorrectionClock {
        $module = Get-Module Forja.Execution
        & $module { $script:ForjaUtcNowProvider = { [datetimeoffset]::UtcNow } }
    }
}

Describe 'CFG-CR-001 strict authorization validation' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
        $script:MarkerPath = Join-Path $TestDrive 'must-not-exist.txt'
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $script:MarkerPath, 'executed')
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments $arguments))) $script:ConfigPath
    }

    It 'rejects null, empty collection, and multi-element authorization records without execution' {
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $cases = @(
            @{ Authorization = $null },
            @{ Authorization = [object[]]@() },
            @{ Authorization = [object[]]@($subject.Grant, $subject.Grant) }
        )
        foreach ($case in $cases) {
            $authorization = $case['Authorization']
            $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $authorization
            $result.Outcome | Should -BeIn @('BLOCKED', 'REFUSED')
            $script:MarkerPath | Should -Not -Exist
        }
    }

    It 'strictly rejects malformed scalar fields and extra properties without execution' {
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $cases = @(
            @{ Property = 'Type'; Value = @() },
            @{ Property = 'Type'; Value = @('ForjaPlanAuthorization/v1', 'other') },
            @{ Property = 'Action'; Value = $null },
            @{ Property = 'Decision'; Value = @() },
            @{ Property = 'Decision'; Value = @('Approved', 'Denied') },
            @{ Property = 'PlanDigest'; Value = @($subject.Plan.PlanDigest, $subject.Plan.PlanDigest) },
            @{ Property = 'PlanDigest'; Value = $subject.Plan.PlanDigest.ToUpperInvariant() },
            @{ Property = 'ConfigurationDigest'; Value = 'abc' },
            @{ Property = 'Grantor'; Value = @('owner', 'other') },
            @{ Property = 'GrantedAtUtc'; Value = $subject.Grant.GrantedAtUtc.ToString('O') },
            @{ Property = 'ExpiresAtUtc'; Value = @($subject.Grant.ExpiresAtUtc) },
            @{ Property = 'SingleUse'; Value = 'true' },
            @{ Property = 'SingleUse'; Value = @($true, $false) }
        )
        foreach ($case in $cases) {
            $authorization = Copy-CorrectionAuthorization $subject.Grant
            $authorization.($case.Property) = $case.Value
            $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $authorization
            $result.Outcome | Should -Be 'REFUSED'
            $script:MarkerPath | Should -Not -Exist
        }

        $authorization = Copy-CorrectionAuthorization $subject.Grant
        $authorization | Add-Member -NotePropertyName Unexpected -NotePropertyValue $true
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $authorization
        $result.Outcome | Should -Be 'REFUSED'
        $script:MarkerPath | Should -Not -Exist
    }
}

Describe 'CFG-CR-002 canonical single-use authorization identity' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
        $script:MarkerPath = Join-Path $TestDrive 'replay-marker.txt'
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $script:MarkerPath, 'executed')
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments $arguments))) $script:ConfigPath
    }

    It 'treats equivalent GUID text representations as the same consumed identity' {
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $first = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $first.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        [System.IO.File]::Delete($script:MarkerPath)

        $equivalent = Copy-CorrectionAuthorization $subject.Grant
        $equivalent.AuthorizationId = ([guid]$subject.Grant.AuthorizationId).ToString('B').ToUpperInvariant()
        $second = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $equivalent
        $second.Outcome | Should -Be 'REFUSED'
        $second.Reason | Should -Be 'AuthorizationAlreadyConsumed'
        $script:MarkerPath | Should -Not -Exist
    }

    It 'uses an atomic module-instance authorization store' {
        $module = Get-Module Forja.Trust
        $storeType = & $module { $script:ConsumedAuthorizationIds.GetType().FullName }
        $storeType | Should -Match '^System.Collections.Concurrent.ConcurrentDictionary'
    }
}

Describe 'CFG-CR-003 post-invocation plan verification' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
        $script:ReplacementPath = Join-Path $TestDrive 'replacement.json'
    }

    It 'does not claim success when a single final command changes configuration' {
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:ReplaceFixture, $script:ReplacementPath, $script:ConfigPath)
        $commands = @((New-CorrectionCommand -Id 'replace-final' -Arguments $arguments))
        $configuration = New-CorrectionConfiguration -Code $commands
        Write-CorrectionConfiguration $configuration $script:ConfigPath
        $replacement = New-CorrectionConfiguration -Code $commands
        $replacement.projectName = 'Changed by final command'
        Write-CorrectionConfiguration $replacement $script:ReplacementPath

        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'PARTIAL'
        $result.Reason | Should -Be 'PlanChangedAfterInvocation'
        $result.CommandResults.Count | Should -Be 1
    }

    It 'does not claim success when the last command of a multi-command plan changes configuration' {
        $marker = Join-Path $TestDrive 'first-command.txt'
        $firstArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $marker, 'first')
        $lastArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:ReplaceFixture, $script:ReplacementPath, $script:ConfigPath)
        $commands = @(
            (New-CorrectionCommand -Id 'first-command' -Arguments $firstArguments),
            (New-CorrectionCommand -Id 'replace-last' -Arguments $lastArguments)
        )
        $configuration = New-CorrectionConfiguration -Code $commands
        Write-CorrectionConfiguration $configuration $script:ConfigPath
        $replacement = New-CorrectionConfiguration -Code $commands
        $replacement.projectName = 'Changed by last command'
        Write-CorrectionConfiguration $replacement $script:ReplacementPath

        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'PARTIAL'
        $result.CommandResults.Count | Should -Be 2
        $marker | Should -Exist
    }

    It 'reports UNKNOWN when final plan identity cannot be re-established' {
        '{' | Set-Content -LiteralPath $script:ReplacementPath -NoNewline
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:ReplaceFixture, $script:ReplacementPath, $script:ConfigPath)
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Id 'invalidate-final' -Arguments $arguments))) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'UNKNOWN'
        $result.Reason | Should -Be 'PlanIdentityUnavailableAfterInvocation'
        $result.CommandResults.Count | Should -Be 1
    }

    It 'returns the same result shape for current and confirmed changed identities' {
        Write-CorrectionConfiguration (New-CorrectionConfiguration) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive

        $current = Test-ForjaExecutionPlanCurrent $subject.Plan
        $current.PSObject.Properties.Name | Should -Be @('IsCurrent', 'Reason', 'Detail')
        $current.IsCurrent | Should -BeTrue
        $current.Detail | Should -BeNullOrEmpty

        $originalExecutableSha256 = $subject.Plan.Commands[0].ExecutableSha256
        $subject.Plan.Commands[0].ExecutableSha256 = '0' * 64
        $executableChanged = Test-ForjaExecutionPlanCurrent $subject.Plan
        $executableChanged.PSObject.Properties.Name | Should -Be @('IsCurrent', 'Reason', 'Detail')
        $executableChanged.IsCurrent | Should -BeFalse
        $executableChanged.Reason | Should -Be 'ExecutableIdentityChanged'
        $executableChanged.Detail | Should -BeNullOrEmpty

        $subject.Plan.Commands[0].ExecutableSha256 = $originalExecutableSha256
        $subject.Plan.PlanDigest = '0' * 64
        $planChanged = Test-ForjaExecutionPlanCurrent $subject.Plan
        $planChanged.PSObject.Properties.Name | Should -Be @('IsCurrent', 'Reason', 'Detail')
        $planChanged.IsCurrent | Should -BeFalse
        $planChanged.Reason | Should -Be 'PlanIdentityChanged'
        $planChanged.Detail | Should -BeNullOrEmpty
    }

    It 'returns nullable detail for unavailable working directory and executable observations' {
        $temporaryRoot = Join-Path $TestDrive 'temporary-root'
        [void][System.IO.Directory]::CreateDirectory($temporaryRoot)
        Write-CorrectionConfiguration (New-CorrectionConfiguration) $script:ConfigPath
        $workingDirectorySubject = New-CorrectionSubject $script:ConfigPath $temporaryRoot
        [System.IO.Directory]::Delete($temporaryRoot)

        $workingDirectoryUnavailable = Test-ForjaExecutionPlanCurrent $workingDirectorySubject.Plan
        $workingDirectoryUnavailable.PSObject.Properties.Name | Should -Be @('IsCurrent', 'Reason', 'Detail')
        $workingDirectoryUnavailable.Reason | Should -Be 'WorkingDirectoryUnavailable'
        $workingDirectoryUnavailable.Detail | Should -BeNullOrEmpty

        $temporaryExecutable = Join-Path $TestDrive 'temporary-pwsh.exe'
        Copy-Item -LiteralPath $script:PowerShellPath -Destination $temporaryExecutable
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Executable $temporaryExecutable))) $script:ConfigPath
        $executableSubject = New-CorrectionSubject $script:ConfigPath $TestDrive
        [System.IO.File]::Delete($temporaryExecutable)

        $executableUnavailable = Test-ForjaExecutionPlanCurrent $executableSubject.Plan
        $executableUnavailable.PSObject.Properties.Name | Should -Be @('IsCurrent', 'Reason', 'Detail')
        $executableUnavailable.Reason | Should -Be 'ExecutableResolutionChanged'
        $executableUnavailable.Detail | Should -Match 'Resolved executable is not a file'
    }

    It 'classifies an unavailable working-directory observation as a controlled blocked result' {
        $marker = Join-Path $TestDrive 'unavailable-observation.txt'
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $marker, 'must-not-run')
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments $arguments))) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        Mock -ModuleName Forja.Execution Test-ForjaExecutionPlanCurrent {
            [pscustomobject]@{ IsCurrent = $false; Reason = 'WorkingDirectoryUnavailable'; Detail = $null }
        }

        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'WorkingDirectoryUnavailable'
        $result.Diagnostic | Should -BeNullOrEmpty
        $marker | Should -Not -Exist
    }

    It 'distinguishes a confirmed identity change from an unavailable observation' {
        $marker = Join-Path $TestDrive 'changed-observation.txt'
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $marker, 'must-not-run')
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments $arguments))) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        Mock -ModuleName Forja.Execution Test-ForjaExecutionPlanCurrent {
            [pscustomobject]@{ IsCurrent = $false; Reason = 'ExecutableIdentityChanged'; Detail = $null }
        }

        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'REFUSED'
        $result.Reason | Should -Be 'PlanChangedAfterAuthorization'
        $marker | Should -Not -Exist
    }
}

Describe 'CFG-CR-004 native failure and uncertain effects' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
        $script:MarkerPath = Join-Path $TestDrive 'native-marker.txt'
        [System.IO.File]::Delete($script:MarkerPath)
    }

    It 'reports UNKNOWN when the first started process writes a marker then exits nonzero' {
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:MarkerFailureFixture, $script:MarkerPath, '23')
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments $arguments))) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'UNKNOWN'
        $result.CommandResults[0].ExecutionStatus | Should -Be 'Exited'
        $result.CommandResults[0].ProcessStarted | Should -BeTrue
        $result.CommandResults[0].ExitCode | Should -Be 23
        $script:MarkerPath | Should -Exist
    }

    It 'reports FAILED only when the native process did not start' {
        $notExecutable = Join-Path $TestDrive 'not-an-executable.txt'
        'not executable' | Set-Content -LiteralPath $notExecutable -NoNewline
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Executable $notExecutable -Arguments @()))) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'FAILED'
        $result.CommandResults[0].ExecutionStatus | Should -Be 'NotStarted'
        $result.CommandResults[0].ProcessStarted | Should -BeFalse
        $script:MarkerPath | Should -Not -Exist
    }

    It 'reports PARTIAL when a later started command exits nonzero' {
        $firstArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $script:MarkerPath, 'first')
        $failureArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:FailureFixture, '19')
        $commands = @(
            (New-CorrectionCommand -Id 'completed-first' -Arguments $firstArguments),
            (New-CorrectionCommand -Id 'failed-second' -Arguments $failureArguments)
        )
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code $commands) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'PARTIAL'
        $result.CommandResults.Count | Should -Be 2
        $result.CommandResults[1].ExitCode | Should -Be 19
        $script:MarkerPath | Should -Exist
    }

    It 'reports PARTIAL and retains both results when a later command cannot start' {
        $notExecutable = Join-Path $TestDrive 'second-not-executable.txt'
        'not executable' | Set-Content -LiteralPath $notExecutable -NoNewline
        $firstArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $script:MarkerPath, 'first')
        $commands = @(
            (New-CorrectionCommand -Id 'completed-first' -Arguments $firstArguments),
            (New-CorrectionCommand -Id 'not-started-second' -Executable $notExecutable -Arguments @())
        )
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code $commands) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive

        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'PARTIAL'
        $result.Reason | Should -Be 'NativeProcessNotStarted'
        $result.CommandResults.Count | Should -Be 2
        $result.CommandResults[0].ExecutionStatus | Should -Be 'Exited'
        $result.CommandResults[0].ProcessStarted | Should -BeTrue
        $result.CommandResults[0].ExitCode | Should -Be 0
        $result.CommandResults[1].ExecutionStatus | Should -Be 'NotStarted'
        $result.CommandResults[1].ProcessStarted | Should -BeFalse
        $script:MarkerPath | Should -Exist
    }

    It 'preserves PARTIAL when a changed post-observation follows earlier effects and a no-start' {
        $notExecutable = Join-Path $TestDrive 'changed-second-not-executable.txt'
        'not executable' | Set-Content -LiteralPath $notExecutable -NoNewline
        $firstArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $script:MarkerPath, 'first')
        $commands = @(
            (New-CorrectionCommand -Id 'completed-first' -Arguments $firstArguments),
            (New-CorrectionCommand -Id 'not-started-second' -Executable $notExecutable -Arguments @())
        )
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code $commands) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $script:ObservationCall = 0
        Mock -ModuleName Forja.Execution Get-ForjaPlanObservation {
            $script:ObservationCall++
            if ($script:ObservationCall -eq 5) {
                return [pscustomobject]@{ Status = 'Changed'; Reason = 'PlanIdentityChanged'; Plan = $ExpectedPlan; Diagnostic = $null }
            }
            return [pscustomobject]@{ Status = 'Current'; Reason = 'PlanIdentityCurrent'; Plan = $ExpectedPlan; Diagnostic = $null }
        }

        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'PARTIAL'
        $result.Reason | Should -Be 'PlanChangedAfterInvocation'
        $result.CommandResults.Count | Should -Be 2
        $result.CommandResults[0].ProcessStarted | Should -BeTrue
        $result.CommandResults[1].ProcessStarted | Should -BeFalse
        $script:MarkerPath | Should -Exist
    }
}

Describe 'CFG-CR-005 sensitive diagnostics and preview boundaries' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
    }

    It 'marks exact preview as local-sensitive and redacts arguments from shareable summary' {
        $secret = 'synthetic-argument-secret'
        $configuration = New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments @('--label', $secret) -Variables @([ordered]@{ name = 'SYNTHETIC_SECRET'; value = 'environment-secret' })))
        Write-CorrectionConfiguration $configuration $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $local = Get-ForjaExecutionPlanPreview $subject.Plan
        $shareableJson = Get-ForjaExecutionPlanShareableSummary $subject.Plan | ConvertTo-Json -Depth 10
        $local.Disclosure | Should -Be 'LocalReviewSensitive'
        $local.Commands[0].Arguments | Should -Contain $secret
        $shareableJson | Should -Not -Match $secret
        $shareableJson | Should -Not -Match 'environment-secret'
    }

    It 'keeps native output local-sensitive and excludes it from shareable result summaries' {
        $stdoutSecret = 'synthetic-stdout-secret'
        $stderrSecret = 'synthetic-stderr-secret'
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:OutputFixture, $stdoutSecret, $stderrSecret)
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments $arguments))) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $summaryJson = Get-ForjaExecutionResultShareableSummary $result | ConvertTo-Json -Depth 10
        $result.Disclosure | Should -Be 'LocalSensitive'
        $result.CommandResults[0].StdOut | Should -Match $stdoutSecret
        $result.CommandResults[0].StdErr | Should -Match $stderrSecret
        $summaryJson | Should -Not -Match $stdoutSecret
        $summaryJson | Should -Not -Match $stderrSecret
    }
}

Describe 'CFG-CR-006 exact parsing and native argument compatibility' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
    }

    It 'preserves ISO-like JSON strings as strings' {
        $isoValue = '2026-12-12T10:20:30.1234567Z'
        $configuration = New-CorrectionConfiguration -Code @((New-CorrectionCommand -Variables @([ordered]@{ name = 'ISO_VALUE'; value = $isoValue })))
        Write-CorrectionConfiguration $configuration $script:ConfigPath
        $record = Import-ForjaConfiguration $script:ConfigPath
        $record.Configuration.checks.Code[0].environment.variables[0].value | Should -BeOfType [string]
        $record.Configuration.checks.Code[0].environment.variables[0].value | Should -BeExactly $isoValue
    }

    It 'preserves empty, single-element, and multi-element arrays in canonical JSON' {
        (ConvertTo-ForjaCanonicalJson ([ordered]@{ values = @() })) | Should -BeExactly '{"values":[]}'
        (ConvertTo-ForjaCanonicalJson ([ordered]@{ values = @('one') })) | Should -BeExactly '{"values":["one"]}'
        (ConvertTo-ForjaCanonicalJson ([ordered]@{ values = @('one', 'two') })) | Should -BeExactly '{"values":["one","two"]}'
    }

    It 'retains argument array structure in execution plans' {
        $argumentSets = @(
            @{ Values = [string[]]@() },
            @{ Values = [string[]]@('one') },
            @{ Values = [string[]]@('one', 'two') }
        )
        foreach ($argumentSet in $argumentSets) {
            $arguments = $argumentSet.Values
            $command = New-CorrectionCommand
            $command.arguments = $arguments
            Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @($command)) $script:ConfigPath
            $record = Import-ForjaConfiguration $script:ConfigPath
            $plan = New-ForjaExecutionPlan $record $TestDrive Code
            ,($plan.Commands[0].Arguments) | Should -BeOfType [System.Array]
            $plan.Commands[0].Arguments.Count | Should -Be $arguments.Count
        }
    }

    It 'preserves supported native argument boundaries and values exactly' {
        $outputPath = Join-Path $TestDrive 'arguments.json'
        $values = @('', '   ', '"quoted"', 'snowman ☃', 'back\slash')
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:JsonWriterFixture, $outputPath) + $values
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments $arguments))) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $document = [System.Text.Json.JsonDocument]::Parse((Get-Content -Raw -LiteralPath $outputPath))
        try { $actual = @($document.RootElement.EnumerateArray() | ForEach-Object { $_.GetString() }) }
        finally { $document.Dispose() }
        $actual | Should -Be $values
    }

    It 'rejects embedded NUL in executable, argument, and environment values in schema and runtime' {
        $nul = [string][char]0
        $configurations = @(
            (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Executable ("pw${nul}sh")))),
            (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments @("a${nul}b")))),
            (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Variables @([ordered]@{ name = 'VALUE'; value = "a${nul}b" }))))
        )
        foreach ($configuration in $configurations) {
            Write-CorrectionConfiguration $configuration $script:ConfigPath
            (Test-Json -Path $script:ConfigPath -SchemaFile $script:SchemaPath -ErrorAction SilentlyContinue) | Should -BeFalse
            { Import-ForjaConfiguration $script:ConfigPath } | Should -Throw '*NUL*'
        }
    }

    It 'blocks wildcard executable name expansion without execution' {
        $marker = Join-Path $TestDrive 'wildcard-marker.txt'
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $marker, 'executed')
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Executable 'pwsh*' -Resolution path -Arguments $arguments))) $script:ConfigPath
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $null
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'PlanUnavailable'
        $marker | Should -Not -Exist
    }

    It 'keeps schema and runtime aligned across additional valid argument arrays' {
        $argumentSets = @(
            @{ Values = [string[]]@() },
            @{ Values = [string[]]@('') },
            @{ Values = [string[]]@('one') },
            @{ Values = [string[]]@('one', 'two') },
            @{ Values = [string[]]@('snowman ☃', '"quoted"') }
        )
        foreach ($argumentSet in $argumentSets) {
            $arguments = $argumentSet.Values
            $command = New-CorrectionCommand
            $command.arguments = $arguments
            Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @($command)) $script:ConfigPath
            (Test-Json -Path $script:ConfigPath -SchemaFile $script:SchemaPath) | Should -BeTrue
            { Import-ForjaConfiguration $script:ConfigPath } | Should -Not -Throw
        }
    }
}

Describe 'CFG-CR-007 authorization validity during multi-command plans' {
    BeforeEach {
        Reset-CorrectionClock
        $script:ConfigPath = Join-Path $TestDrive 'forja.config.json'
    }

    AfterEach {
        Reset-CorrectionClock
    }

    It 'blocks authorization already expired before execution without side effects' {
        $marker = Join-Path $TestDrive 'expired-marker.txt'
        $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $marker, 'executed')
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Arguments $arguments))) $script:ConfigPath
        $now = [datetimeoffset]::UtcNow
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive ($now.AddMinutes(-2)) ($now.AddMinutes(-1))
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'ExpiredAuthorization'
        $marker | Should -Not -Exist
    }

    It 'stops before a remaining process when authorization expires between commands' {
        $firstMarker = Join-Path $TestDrive 'first-authorized.txt'
        $secondMarker = Join-Path $TestDrive 'second-expired.txt'
        $firstArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $firstMarker, 'first')
        $secondArguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $script:WriterFixture, $secondMarker, 'second')
        $commands = @(
            (New-CorrectionCommand -Id 'first-authorized' -Arguments $firstArguments),
            (New-CorrectionCommand -Id 'second-expired' -Arguments $secondArguments)
        )
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code $commands) $script:ConfigPath
        $clockStart = [datetimeoffset]'2030-01-01T00:00:00Z'
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive ($clockStart.AddMinutes(-1)) ($clockStart.AddSeconds(10))
        Set-CorrectionClock @($clockStart, $clockStart, $clockStart, $clockStart.AddSeconds(11))

        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant
        $result.Outcome | Should -Be 'PARTIAL'
        $result.Reason | Should -Be 'AuthorizationNoLongerApplicable:ExpiredAuthorization'
        $result.CommandResults.Count | Should -Be 1
        $firstMarker | Should -Exist
        $secondMarker | Should -Not -Exist
    }

    It 'does not expose a mutable command or accept observer command substitution' {
        $marker = Join-Path $TestDrive 'observer-authorized-command.txt'
        $commands = @((New-CorrectionCommand -Id 'authorized-only' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-File',$script:WriterFixture,$marker,'authorized')))
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code $commands) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $capture = [hashtable]::Synchronized(@{})
        $observer = { param($event) $capture.Event = $event; [pscustomobject]@{ Status = 'Current'; Command = [pscustomobject]@{ ResolvedExecutable = 'unauthorized.exe'; Arguments = @(); WorkingDirectory = $TestDrive } } }.GetNewClosure()
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant -BoundaryObserver $observer
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $capture.Event.PSObject.Properties['Command'] | Should -BeNullOrEmpty
        (Get-Content -Raw -LiteralPath $marker).Trim() | Should -Be 'authorized'
    }

    It 'does not expose low-level authorized success as candidate-bound evidence' {
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code @((New-CorrectionCommand -Id 'authorized-only' -Arguments @('--version')))) $script:ConfigPath
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant -BoundaryObserver { param($event) [pscustomobject]@{ Status = 'Current'; Reason = 'AdvisoryOnly' } }
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.PSObject.Properties['Evidence'] | Should -BeNullOrEmpty
        $result.PSObject.Properties['VerificationStatus'] | Should -BeNullOrEmpty
    }

    It 'rechecks authorization after boundary observation and refuses an expired grant before process start' {
        $marker = Join-Path $TestDrive 'observer-expired-command.txt'
        $commands = @((New-CorrectionCommand -Id 'observer-expired' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-File',$script:WriterFixture,$marker,'expired')))
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code $commands) $script:ConfigPath
        $clockStart = [datetimeoffset]'2030-01-01T00:00:00Z'
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive ($clockStart.AddMinutes(-1)) ($clockStart.AddSeconds(10))
        Set-CorrectionClock @($clockStart,$clockStart,$clockStart,$clockStart.AddSeconds(11))
        $observer = { param($event) [pscustomobject]@{ Status = 'Current'; Reason = 'Observed' } }
        $result = Invoke-ForjaAuthorizedPlan $script:ConfigPath $TestDrive Code $subject.Grant -BoundaryObserver $observer
        $result.Outcome | Should -Be 'BLOCKED'
        $result.Reason | Should -Be 'AuthorizationNoLongerApplicable:ExpiredAuthorization'
        $marker | Should -Not -Exist
        Reset-CorrectionClock
    }

    It 'rechecks authorization after the implementation candidate guard before process start' -Tag 'CR-FINAL-002' {
        $marker = Join-Path $TestDrive 'candidate-guard-expired.txt'
        $commands = @((New-CorrectionCommand -Id 'candidate-expired' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-File',$script:WriterFixture,$marker,'expired')))
        Write-CorrectionConfiguration (New-CorrectionConfiguration -Code $commands) $script:ConfigPath
        $clockStart = [datetimeoffset]'2030-01-01T00:00:00Z'
        $subject = New-CorrectionSubject $script:ConfigPath $TestDrive ($clockStart.AddMinutes(-1)) ($clockStart.AddSeconds(10))
        Set-CorrectionClock @($clockStart,$clockStart,$clockStart,$clockStart.AddSeconds(11))
        try {
            $executionModule = Get-Module Forja.Execution
            $guard = { param($event) [pscustomobject]@{ Status = 'Current'; Reason = 'Observed' } }
            $result = & $executionModule {
                param($path,$root,$grant,$candidateGuard)
                Invoke-ForjaCandidateValidationPlan -ConfigurationPath $path -RepositoryRoot $root -Category Code -Authorization $grant -CandidateSubjectGuard $candidateGuard
            } $script:ConfigPath $TestDrive $subject.Grant $guard
            $result.Outcome | Should -Be 'BLOCKED'
            $result.Reason | Should -Be 'AuthorizationNoLongerApplicable:ExpiredAuthorization'
            $result.CommandResults.Count | Should -Be 0
            $marker | Should -Not -Exist
        }
        finally { Reset-CorrectionClock }
    }
}
