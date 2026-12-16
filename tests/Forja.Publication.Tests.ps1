BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\src\Forja.Publication\Forja.Publication.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot '..\src\Forja.GitIdentity\Forja.GitIdentity.psm1') -Force
    function Get-DevelopmentPublicationMode {
        param($Request,$Observation)
        InModuleScope Forja.Publication -Parameters @{ request = $Request; observation = $Observation } {
            param($request,$observation)
            Get-ForjaPublicationModeCore -Request $request -Observation $observation
        }
    }
    # Development callbacks are reachable only through the private core.
    function Invoke-DevelopmentPublication {
        param($Request,$Evidence,$CurrentValidationSubject,$CurrentEnvironment,$Authorization,$Adapter)
        InModuleScope Forja.Publication -Parameters @{ request = $Request; evidence = $Evidence; subject = $CurrentValidationSubject; environment = $CurrentEnvironment; authorization = $Authorization; adapter = $Adapter } {
            param($request,$evidence,$subject,$environment,$authorization,$adapter)
            Invoke-ForjaPublicationCore -Request $request -Evidence $evidence -CurrentValidationSubject $subject -CurrentEnvironment $environment -Authorization $authorization -Adapter $adapter
        }
    }
    function Resolve-DevelopmentPublicationAttempt {
        param($Request,$PriorHistory,$Adapter)
        InModuleScope Forja.Publication -Parameters @{ request = $Request; history = $PriorHistory; adapter = $Adapter } {
            param($request,$history,$adapter)
            Resolve-ForjaPublicationAttemptCore -Request $request -PriorHistory $history -Adapter $adapter
        }
    }
    function New-Request {
        @{
            RepositoryRoot = 'C:\fixture\repo'; GitCommonDirectory = 'C:\fixture\repo\.git'; WorktreePath = 'C:\fixture\task'; AttemptDirectory = 'C:\fixture\attempts'; RemoteName = 'origin'; Owner = 'owner'
            ProviderId = '123'; ProviderNameWithOwner = 'owner/repo'; ProviderIsFork = $false; BranchRef = 'refs/heads/task'; BaseRef = 'refs/heads/main'
            CandidateCommit = ('b' * 40); CandidateTree = ('c' * 40); BaseCommit = ('a' * 40)
            TaskId = 'FORJA-006'; ScopeRevision = '1'; DisclosureScope = 'Public draft review'
            PreviousCommit = $null; Title = 'Review task'; Body = 'Bounded description'; Draft = $true
        }
    }
    function New-Observation {
        param($Request)
        @{
            Source = 'ProviderAuthoritative'; ObservedAtUtc = [datetimeoffset]::UtcNow.ToString('o')
            ProviderId = $Request.ProviderId; ProviderNameWithOwner = $Request.ProviderNameWithOwner; ProviderIsFork = $false
            BaseRef = $Request.BaseRef; BaseCommit = $Request.BaseCommit; BranchRef = $Request.BranchRef
            BranchCommit = $null; PrQueryComplete = $true; PendingRequestState = 'None'; PullRequests = @()
        }
    }
    function New-Pr {
        param($Request, [string]$HeadCommit = $Request.CandidateCommit)
        @{
            Id = '42'; RepositoryId = $Request.ProviderId; HeadRepositoryId = $Request.ProviderId
            HeadRef = $Request.BranchRef; HeadCommit = $HeadCommit
            BaseRepositoryId = $Request.ProviderId; BaseRef = $Request.BaseRef; BaseCommit = $Request.BaseCommit
            State = 'OPEN'; Draft = $true; Title = $Request.Title; Body = $Request.Body
        }
    }
}

Describe 'FORJA-006 publication mode selection' {
    It 'selects initial creation only after authoritative branch and PR absence' {
        $request = New-Request; $observation = New-Observation $request
        $result = Get-DevelopmentPublicationMode -Request $request -Observation $observation
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $result.Mode | Should -Be 'Initial'
        $result.Plan.Effects | Should -Be @('CreateRef','CreatePr')
    }
    It 'selects PR-only continuation without ref update' {
        $request = New-Request; $observation = New-Observation $request
        $observation.BranchCommit = $request.CandidateCommit
        $result = Get-DevelopmentPublicationMode -Request $request -Observation $observation
        $result.Mode | Should -Be 'PrOnly'
        $result.Plan.Effects | Should -Be @('CreatePr')
    }
    It 'verifies an exact already published candidate without effects' {
        $request = New-Request; $observation = New-Observation $request
        $observation.BranchCommit = $request.CandidateCommit
        $observation.PullRequests = @(New-Pr $request)
        $result = Get-DevelopmentPublicationMode -Request $request -Observation $observation
        $result.Mode | Should -Be 'AlreadyPublished'
        $result.Plan.Effects.Count | Should -Be 0
    }
    It 'identifies a prior candidate update but requires a conditional update capability' {
        $request = New-Request; $request.PreviousCommit = 'd' * 40
        $observation = New-Observation $request
        $observation.BranchCommit = $request.PreviousCommit
        $observation.PullRequests = @(New-Pr $request $request.PreviousCommit)
        $result = Get-DevelopmentPublicationMode -Request $request -Observation $observation
        $result.Mode | Should -Be 'Update'
    }
    It 'refuses a confirmed provider repository mismatch' {
        $request = New-Request; $observation = New-Observation $request
        $observation.ProviderId = '999'
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Outcome | Should -Be 'REFUSED'
    }
    It 'refuses multiple matching PRs and wrong head repository' {
        $request = New-Request; $observation = New-Observation $request
        $observation.BranchCommit = $request.CandidateCommit
        $observation.PullRequests = @((New-Pr $request), (New-Pr $request))
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Reason | Should -Be 'AmbiguousPullRequests'
        $observation.PullRequests = @(New-Pr $request)
        $observation.PullRequests[0].HeadRepositoryId = '999'
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Outcome | Should -Be 'REFUSED'
    }
    It 'blocks incomplete, stale and pending observations' {
        $request = New-Request; $observation = New-Observation $request
        $observation.PrQueryComplete = $false
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Outcome | Should -Be 'BLOCKED'
        $observation.PrQueryComplete = $true; $observation.ObservedAtUtc = [datetimeoffset]::UtcNow.AddMinutes(-3).ToString('o')
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Outcome | Should -Be 'BLOCKED'
        $observation.ObservedAtUtc = [datetimeoffset]::UtcNow.ToString('o'); $observation.PendingRequestState = 'Unknown'
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Outcome | Should -Be 'BLOCKED'
    }
    It 'refuses unexpected remote head and wrong PR base or state' {
        $request = New-Request; $observation = New-Observation $request
        $observation.BranchCommit = 'e' * 40
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Outcome | Should -Be 'REFUSED'
        $observation.BranchCommit = $request.CandidateCommit
        $observation.PullRequests = @(New-Pr $request)
        $observation.PullRequests[0].BaseRef = 'refs/heads/other'
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Outcome | Should -Be 'REFUSED'
        $observation.PullRequests[0].BaseRef = $request.BaseRef; $observation.PullRequests[0].State = 'CLOSED'
        (Get-DevelopmentPublicationMode -Request $request -Observation $observation).Outcome | Should -Be 'REFUSED'
    }
}

Describe 'FORJA-006 publication authorization' {
    It 'requires an exact human grant and separate effects' {
        $request = New-Request; $plan = (Get-DevelopmentPublicationMode -Request $request -Observation (New-Observation $request)).Plan
        $grant = @{ Authority = 'owner'; Verified = $true; GrantedAtUtc = [datetimeoffset]::UtcNow.AddMinutes(-1).ToString('o'); ExpiresAtUtc = [datetimeoffset]::UtcNow.AddMinutes(10).ToString('o'); TargetDigest = $plan.TargetDigest; Mode = $plan.Mode; Effects = @($plan.Effects); Revoked = $false }
        (Test-ForjaPublicationAuthorization -Authorization $grant -Plan $plan).Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $grant.Effects = @('CreatePr')
        (Test-ForjaPublicationAuthorization -Authorization $grant -Plan $plan).Outcome | Should -Be 'REFUSED'
        $grant.Effects = @($plan.Effects); $grant.ExpiresAtUtc = [datetimeoffset]::UtcNow.AddMinutes(-1).ToString('o')
        (Test-ForjaPublicationAuthorization -Authorization $grant -Plan $plan).Outcome | Should -Be 'BLOCKED'
        $grant.Denied = $true
        (Test-ForjaPublicationAuthorization -Authorization $grant -Plan $plan).Outcome | Should -Be 'REFUSED'
    }
}

Describe 'FORJA-006 mocked publication execution' {
    BeforeEach {
        Mock -ModuleName Forja.Publication Test-ForjaPublicationLocal { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED' } }
        Mock -ModuleName Forja.Publication Test-ForjaEvidenceApplicability { [pscustomobject]@{ Applicable = $true } }
        $script:request = New-Request
        $script:state = New-Observation $script:request
        $script:subject = @{ candidate = @{ commit = $script:request.CandidateCommit; tree = $script:request.CandidateTree }; repository = @{ repositoryRoot = $script:request.RepositoryRoot }; worktree = @{ path = $script:request.WorktreePath; branchRef = $script:request.BranchRef }; task = @{ id = $script:request.TaskId; scopeRevision = $script:request.ScopeRevision } }
        $script:evidence = @{ aggregate = @{ verification = 'PASS'; operationOutcome = 'SUCCEEDED_VERIFIED' } }
        $script:environment = @{}
        $script:writes = [System.Collections.Generic.List[string]]::new()
        $script:observeCount = 0
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant = @{ Authority = 'owner'; Verified = $true; GrantedAtUtc = [datetimeoffset]::UtcNow.AddMinutes(-1).ToString('o'); ExpiresAtUtc = [datetimeoffset]::UtcNow.AddMinutes(10).ToString('o'); TargetDigest = $plan.TargetDigest; Mode = $plan.Mode; Effects = @($plan.Effects); Revoked = $false }
    }
    It 'creates a ref and draft PR, then independently verifies both' {
        $adapter = @{
            Observe = { param($r) $script:state }
            CreateRef = { param($r,$p) $script:writes.Add('CreateRef'); $script:state.BranchCommit = $r.CandidateCommit; [pscustomobject]@{ Status = 'Succeeded' } }
            CreatePr = { param($r,$p) $script:writes.Add('CreatePr'); $script:state.PullRequests = @(New-Pr $r); [pscustomobject]@{ Status = 'Succeeded' } }
        }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $script:writes.ToArray() | Should -Be @('CreateRef','CreatePr')
        $result.History.Stage | Should -Contain 'AfterPr'
    }
    It 'performs no writes after a concurrent remote change' {
        $adapter = @{
            Observe = { param($r) $script:observeCount++; if ($script:observeCount -eq 2) { $script:state.BranchCommit = 'e' * 40 }; $script:state }
            CreateRef = { param($r,$p) $script:writes.Add('CreateRef'); [pscustomobject]@{ Status = 'Succeeded' } }
            CreatePr = { param($r,$p) $script:writes.Add('CreatePr'); [pscustomobject]@{ Status = 'Succeeded' } }
        }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'REFUSED'
        $script:writes.Count | Should -Be 0
    }
    It 'performs no writes when authorization expires during the final provider observation' {
        $adapter = @{
            Observe = { param($r) $script:observeCount++; if ($script:observeCount -eq 2) { $script:grant.ExpiresAtUtc = [datetimeoffset]::UtcNow.AddSeconds(-1).ToString('o') }; $script:state }
            CreateRef = { $script:writes.Add('CreateRef') }
            CreatePr = { $script:writes.Add('CreatePr') }
        }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
    It 'preserves a partial result when PR creation fails after ref creation' {
        $adapter = @{
            Observe = { param($r) $script:state }
            CreateRef = { param($r,$p) $script:writes.Add('CreateRef'); $script:state.BranchCommit = $r.CandidateCommit; [pscustomobject]@{ Status = 'Succeeded' } }
            CreatePr = { param($r,$p) $script:writes.Add('CreatePr'); [pscustomobject]@{ Status = 'FailedWithoutEffect' } }
        }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'PARTIAL'
        $script:writes.ToArray() | Should -Be @('CreateRef','CreatePr')
    }
    It 'returns UNKNOWN for indeterminate PR creation without retry' {
        $adapter = @{
            Observe = { param($r) $script:state }
            CreateRef = { param($r,$p) $script:writes.Add('CreateRef'); $script:state.BranchCommit = $r.CandidateCommit; [pscustomobject]@{ Status = 'Succeeded' } }
            CreatePr = { param($r,$p) $script:writes.Add('CreatePr'); [pscustomobject]@{ Status = 'Unknown' } }
        }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'UNKNOWN'
        $script:writes.Count | Should -Be 2
    }
    It 'blocks missing authorization before provider writes' {
        $adapter = @{ Observe = { param($r) $script:state }; CreateRef = { $script:writes.Add('CreateRef') }; CreatePr = { $script:writes.Add('CreatePr') } }
        $script:grant.ExpiresAtUtc = [datetimeoffset]::UtcNow.AddMinutes(-1).ToString('o')
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
    It 'updates the exact candidate and verifies the PR head without another PR write' {
        $script:request.PreviousCommit = 'd' * 40
        $script:state.BranchCommit = $script:request.PreviousCommit
        $script:state.PullRequests = @(New-Pr $script:request $script:request.PreviousCommit)
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $adapter = @{ Observe = { param($r) $script:state }; UpdateRef = { param($r,$p) $script:writes.Add('UpdateRef'); $script:state.BranchCommit = $r.CandidateCommit; $script:state.PullRequests[0].HeadCommit = $r.CandidateCommit; [pscustomobject]@{ Status = 'Succeeded' } } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $script:writes.ToArray() | Should -Be @('UpdateRef')
    }
    It 'does not repeat the ref for a PR-only continuation' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $adapter = @{
            Observe = { param($r) $script:state }
            CreateRef = { $script:writes.Add('CreateRef') }
            CreatePr = { param($r,$p) $script:writes.Add('CreatePr'); $script:state.PullRequests = @(New-Pr $r); [pscustomobject]@{ Status = 'Succeeded' } }
        }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $script:writes.ToArray() | Should -Be @('CreatePr')
    }
    It 'verifies an existing exact PR without writes' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $script:state.PullRequests = @(New-Pr $script:request)
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $adapter = @{ Observe = { param($r) $script:state } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $script:writes.Count | Should -Be 0
    }
    It 'blocks already-published verification when local identity changes during observation' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $script:state.PullRequests = @(New-Pr $script:request)
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $script:localChanged = $false
        Mock -ModuleName Forja.Publication Test-ForjaPublicationLocal { if ($script:localChanged) { [pscustomobject]@{ Outcome = 'BLOCKED'; Reason = 'LocalSubjectChanged' } } else { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED' } } }
        $adapter = @{ Observe = { param($r) $script:observeCount++; if ($script:observeCount -eq 2) { $script:localChanged = $true }; $script:state } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
    It 'blocks already-published verification when candidate or configuration evidence identity changes' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $script:state.PullRequests = @(New-Pr $script:request)
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        Mock -ModuleName Forja.Publication Test-ForjaEvidenceApplicability { [pscustomobject]@{ Applicable = ($script:subject.candidate.tree -ceq $script:request.CandidateTree -and $script:environment.config -ceq 'approved') } }
        $script:environment.config = 'approved'
        $adapter = @{ Observe = { param($r) $script:observeCount++; if ($script:observeCount -eq 2) { $script:subject.candidate.tree = 'e' * 40; $script:environment.config = 'changed' }; $script:state } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
    It 'blocks already-published verification when evidence becomes unavailable' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $script:state.PullRequests = @(New-Pr $script:request)
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $script:evidenceAvailable = $true
        Mock -ModuleName Forja.Publication Test-ForjaEvidenceApplicability { [pscustomobject]@{ Applicable = $script:evidenceAvailable } }
        $adapter = @{ Observe = { param($r) $script:observeCount++; if ($script:observeCount -eq 2) { $script:evidenceAvailable = $false }; $script:state } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
    It 'blocks already-published verification when the final evidence check cannot run' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $script:state.PullRequests = @(New-Pr $script:request)
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $script:evidenceCheckUnavailable = $false
        Mock -ModuleName Forja.Publication Test-ForjaEvidenceApplicability { if ($script:evidenceCheckUnavailable) { throw 'evidence store unavailable' }; [pscustomobject]@{ Applicable = $true } }
        $adapter = @{ Observe = { param($r) $script:observeCount++; if ($script:observeCount -eq 2) { $script:evidenceCheckUnavailable = $true }; $script:state } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
    It 'blocks already-published verification when authorization expires during observation' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $script:state.PullRequests = @(New-Pr $script:request)
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $adapter = @{ Observe = { param($r) $script:observeCount++; if ($script:observeCount -eq 2) { $script:grant.ExpiresAtUtc = [datetimeoffset]::UtcNow.AddSeconds(-1).ToString('o') }; $script:state } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
    It 'classifies a PR-only local failure before any effect as blocked' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $script:localChecks = 0
        Mock -ModuleName Forja.Publication Test-ForjaPublicationLocal { $script:localChecks++; if ($script:localChecks -eq 4) { [pscustomobject]@{ Outcome = 'BLOCKED'; Reason = 'LocalSubjectChanged' } } else { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED' } } }
        $adapter = @{ Observe = { param($r) $script:state }; CreatePr = { $script:writes.Add('CreatePr'); [pscustomobject]@{ Status = 'Succeeded' } } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
    It 'keeps PARTIAL after a created ref when the later local check fails' {
        $script:localChecks = 0
        Mock -ModuleName Forja.Publication Test-ForjaPublicationLocal { $script:localChecks++; if ($script:localChecks -eq 4) { [pscustomobject]@{ Outcome = 'BLOCKED'; Reason = 'LocalSubjectChanged' } } else { [pscustomobject]@{ Outcome = 'SUCCEEDED_VERIFIED' } } }
        $adapter = @{ Observe = { param($r) $script:state }; CreateRef = { param($r,$p) $script:writes.Add('CreateRef'); $script:state.BranchCommit = $r.CandidateCommit; [pscustomobject]@{ Status = 'Succeeded' } }; CreatePr = { $script:writes.Add('CreatePr') } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'PARTIAL'
        $script:writes.ToArray() | Should -Be @('CreateRef')
    }
    It 'keeps UNKNOWN after an indeterminate PR-only effect' {
        $script:state.BranchCommit = $script:request.CandidateCommit
        $plan = (Get-DevelopmentPublicationMode -Request $script:request -Observation $script:state).Plan
        $script:grant.TargetDigest = $plan.TargetDigest; $script:grant.Mode = $plan.Mode; $script:grant.Effects = @($plan.Effects)
        $adapter = @{ Observe = { param($r) $script:state }; CreatePr = { $script:writes.Add('CreatePr'); throw 'response lost' } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'UNKNOWN'
        $script:writes.ToArray() | Should -Be @('CreatePr')
    }
    It 'treats a wrong PR postcondition as UNKNOWN' {
        $adapter = @{
            Observe = { param($r) $script:state }
            CreateRef = { param($r,$p) $script:state.BranchCommit = $r.CandidateCommit; [pscustomobject]@{ Status = 'Succeeded' } }
            CreatePr = { param($r,$p) $script:state.PullRequests = @(New-Pr $r); $script:state.PullRequests[0].HeadCommit = 'e' * 40; [pscustomobject]@{ Status = 'Succeeded' } }
        }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'UNKNOWN'
    }
    It 'blocks invalid validation evidence before any provider observation or write' {
        Mock -ModuleName Forja.Publication Test-ForjaEvidenceApplicability { [pscustomobject]@{ Applicable = $false } }
        $adapter = @{ Observe = { throw 'must not observe' }; CreateRef = { $script:writes.Add('CreateRef') }; CreatePr = { $script:writes.Add('CreatePr') } }
        $result = Invoke-DevelopmentPublication -Request $script:request -Evidence $script:evidence -CurrentValidationSubject $script:subject -CurrentEnvironment $script:environment -Authorization $script:grant -Adapter $adapter
        $result.Outcome | Should -Be 'BLOCKED'
        $script:writes.Count | Should -Be 0
    }
}

Describe 'FORJA-006 read-only reconciliation' {
    It 'recognizes matching, partial, absent and unresolved publication without mutations' {
        $request = New-Request; $state = New-Observation $request
        $adapter = @{ Observe = { param($r) $state }.GetNewClosure() }
        $history = @([pscustomobject]@{ Stage = 'OriginalAttempt'; Outcome = 'UNKNOWN' })
        (Resolve-DevelopmentPublicationAttempt -Request $request -PriorHistory $history -Adapter $adapter).Outcome | Should -Be 'FAILED'
        $state.BranchCommit = $request.CandidateCommit
        (Resolve-DevelopmentPublicationAttempt -Request $request -PriorHistory $history -Adapter $adapter).Outcome | Should -Be 'PARTIAL'
        $state.PullRequests = @(New-Pr $request)
        (Resolve-DevelopmentPublicationAttempt -Request $request -PriorHistory $history -Adapter $adapter).Outcome | Should -Be 'SUCCEEDED_VERIFIED'
        $state.PendingRequestState = 'Unknown'
        (Resolve-DevelopmentPublicationAttempt -Request $request -PriorHistory $history -Adapter $adapter).Outcome | Should -Be 'UNKNOWN'
    }
}

Describe 'FORJA-006 local identity in a disposable Git fixture' {
    It 'uses the explicit repository and worktree despite an unrelated caller directory' {
        $fixtureRoot = Join-Path $TestDrive 'publication-fixture'
        $safeRoot = [System.IO.Path]::GetFullPath($TestDrive).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
        $resolvedFixture = [System.IO.Path]::GetFullPath($fixtureRoot).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
        if (-not $resolvedFixture.StartsWith($safeRoot,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'Fixture escaped TestDrive' }
        $repoPath = Join-Path $fixtureRoot 'repo'
        $taskPath = Join-Path $fixtureRoot 'task'
        $unrelatedPath = Join-Path $fixtureRoot 'unrelated'
        New-Item -ItemType Directory -Path $repoPath,$unrelatedPath | Out-Null
        & git -C $repoPath init -b main | Out-Null
        & git -C $repoPath config user.name 'FORJA fixture'
        & git -C $repoPath config user.email 'fixture@example.invalid'
        Set-Content -LiteralPath (Join-Path $repoPath 'tracked.txt') -Value 'fixture'
        & git -C $repoPath add -- tracked.txt
        & git -C $repoPath commit -m fixture | Out-Null
        & git -C $repoPath branch task
        & git -C $repoPath worktree add -- $taskPath task | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Disposable fixture worktree setup failed' }
        & git -C $unrelatedPath init -b main | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Disposable unrelated repository setup failed' }
        $repo = Get-ForjaRepositoryIdentity -RepositoryPath $repoPath
        $commit = Get-ForjaGitCommitObservation -RepositoryPath $repoPath -Commit ((& git -C $repoPath rev-parse HEAD).Trim())
        $request = New-Request
        $request.RepositoryRoot = $repo.RepositoryRoot; $request.GitCommonDirectory = $repo.GitCommonDirectory
        $request.WorktreePath = $taskPath; $request.BranchRef = 'refs/heads/task'
        $request.CandidateCommit = $commit.Commit; $request.CandidateTree = $commit.Tree; $request.BaseCommit = $commit.Commit
        Push-Location $unrelatedPath
        try {
            InModuleScope Forja.Publication -Parameters @{ request = $request; unrelatedPath = $unrelatedPath } {
                param($request,$unrelatedPath)
                (Test-ForjaPublicationLocal -Request $request).Outcome | Should -Be 'SUCCEEDED_VERIFIED'
                $request.RepositoryRoot = $unrelatedPath
                (Test-ForjaPublicationLocal -Request $request).Outcome | Should -Be 'REFUSED'
            }
        }
        finally { Pop-Location }
    }
}
