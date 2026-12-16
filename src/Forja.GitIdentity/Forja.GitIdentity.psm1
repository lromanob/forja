Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:GitEnvironmentOverrides = @(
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
    'GIT_CONFIG',
    'GIT_TEMPLATE_DIR',
    'GIT_SSH',
    'GIT_SSH_COMMAND',
    'GIT_PROXY_COMMAND',
    'GIT_HTTP_PROXY_AUTHMETHOD',
    'GIT_SSL_NO_VERIFY'
)
$script:ProviderEnvironmentOverrides = @('GH_REPO', 'GH_HOST')

function New-ForjaIdentityResult {
    param(
        [Parameter(Mandatory)][string]$Outcome,
        [Parameter(Mandatory)][string]$Reason,
        [hashtable]$Properties = @{}
    )

    $result = [ordered]@{
        Outcome = $Outcome
        Reason  = $Reason
    }
    foreach ($key in $Properties.Keys) {
        $result[$key] = $Properties[$key]
    }
    [pscustomobject]$result
}

function Get-ForjaSingleOutputLine {
    param(
        [Parameter(Mandatory)]$Invocation,
        [switch]$PreserveWhitespace
    )

    $lines = @($Invocation.StandardOutput -split "`r?`n" | Where-Object { $_.Length -gt 0 })
    if ($lines.Count -ne 1) {
        return $null
    }
    if ($PreserveWhitespace) {
        return $lines[0]
    }
    return $lines[0].Trim()
}

function Resolve-ForjaNativeExecutable {
    param([Parameter(Mandatory)][string]$Name)

    if ([System.IO.Path]::IsPathFullyQualified($Name)) {
        if (Test-Path -LiteralPath $Name -PathType Leaf) {
            return [System.IO.Path]::GetFullPath($Name)
        }
        return $null
    }

    $matches = @(Get-Command -Name $Name -CommandType Application -All -ErrorAction SilentlyContinue)
    if ($matches.Count -eq 0) {
        return $null
    }
    return [System.IO.Path]::GetFullPath($matches[0].Source)
}

function Invoke-ForjaNativeProcess {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [string[]]$EnvironmentToRemove = @(),
        [hashtable]$EnvironmentToSet = @{},
        [scriptblock]$AfterStartAction
    )

    $resolvedExecutable = Resolve-ForjaNativeExecutable -Name $FilePath
    if ($null -eq $resolvedExecutable) {
        return [pscustomobject]@{
            Status             = 'MissingExecutable'
            ProcessStarted     = $false
            ExitCode           = $null
            StandardOutput     = ''
            StandardError      = ''
            Executable         = $null
            WorkingDirectory   = $WorkingDirectory
            Arguments          = @($Arguments)
            ExceptionType      = $null
            ExceptionMessage   = $null
            ObservationTimeUtc = [datetimeoffset]::UtcNow
        }
    }
    if (-not (Test-Path -LiteralPath $WorkingDirectory -PathType Container)) {
        return [pscustomobject]@{
            Status             = 'WorkingDirectoryUnavailable'
            ProcessStarted     = $false
            ExitCode           = $null
            StandardOutput     = ''
            StandardError      = ''
            Executable         = $resolvedExecutable
            WorkingDirectory   = $WorkingDirectory
            Arguments          = @($Arguments)
            ExceptionType      = $null
            ExceptionMessage   = $null
            ObservationTimeUtc = [datetimeoffset]::UtcNow
        }
    }
    foreach ($argument in $Arguments) {
        if ($null -eq $argument -or $argument.Contains([char]0)) {
            return [pscustomobject]@{
                Status             = 'InvalidArgument'
                ProcessStarted     = $false
                ExitCode           = $null
                StandardOutput     = ''
                StandardError      = ''
                Executable         = $resolvedExecutable
                WorkingDirectory   = $WorkingDirectory
                Arguments          = @($Arguments)
                ExceptionType      = $null
                ExceptionMessage   = 'Native arguments must be non-null and must not contain NUL.'
                ObservationTimeUtc = [datetimeoffset]::UtcNow
            }
        }
    }

    $process = $null
    $processStarted = $false
    $stdoutTask = $null
    $stderrTask = $null
    $stdout = ''
    $stderr = ''
    $exitCode = $null
    try {
        $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = $resolvedExecutable
        $startInfo.WorkingDirectory = [System.IO.Path]::GetFullPath($WorkingDirectory)
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.CreateNoWindow = $true
        foreach ($argument in $Arguments) {
            [void]$startInfo.ArgumentList.Add($argument)
        }
        foreach ($name in $EnvironmentToRemove) {
            [void]$startInfo.Environment.Remove($name)
        }
        foreach ($name in @($startInfo.Environment.Keys)) {
            if ($name -match '\AGIT_CONFIG_(KEY|VALUE)_[0-9]+\z') {
                [void]$startInfo.Environment.Remove($name)
            }
        }
        foreach ($name in $EnvironmentToSet.Keys) {
            $startInfo.Environment[$name] = [string]$EnvironmentToSet[$name]
        }

        $process = [System.Diagnostics.Process]::new()
        $process.StartInfo = $startInfo
        if (-not $process.Start()) {
            throw [System.InvalidOperationException]::new('The native process did not start.')
        }
        $processStarted = $true
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if ($null -ne $AfterStartAction) {
            & $AfterStartAction
        }
        $process.WaitForExit()
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        $exitCode = $process.ExitCode

        return [pscustomobject]@{
            Status             = if ($exitCode -eq 0) { 'Succeeded' } else { 'ExitedNonZero' }
            ProcessStarted     = $true
            ExitCode           = $exitCode
            StandardOutput     = $stdout
            StandardError      = $stderr
            Executable         = $resolvedExecutable
            WorkingDirectory   = $startInfo.WorkingDirectory
            Arguments          = @($Arguments)
            ExceptionType      = $null
            ExceptionMessage   = $null
            ObservationTimeUtc = [datetimeoffset]::UtcNow
        }
    }
    catch {
        $caughtException = $_.Exception
        if ($processStarted -and $null -ne $process) {
            try { if ($process.HasExited) { $exitCode = $process.ExitCode } } catch { }
            try { if ($null -ne $stdoutTask -and $stdoutTask.IsCompletedSuccessfully) { $stdout = $stdoutTask.GetAwaiter().GetResult() } } catch { }
            try { if ($null -ne $stderrTask -and $stderrTask.IsCompletedSuccessfully) { $stderr = $stderrTask.GetAwaiter().GetResult() } } catch { }
        }
        return [pscustomobject]@{
            Status             = if ($processStarted) { 'ObservationFailedAfterStart' } else { 'StartFailed' }
            ProcessStarted     = $processStarted
            ExitCode           = $exitCode
            StandardOutput     = $stdout
            StandardError      = $stderr
            Executable         = $resolvedExecutable
            WorkingDirectory   = $WorkingDirectory
            Arguments          = @($Arguments)
            ExceptionType      = $caughtException.GetType().FullName
            ExceptionMessage   = $caughtException.Message
            ObservationTimeUtc = [datetimeoffset]::UtcNow
        }
    }
    finally {
        if ($null -ne $process) {
            $process.Dispose()
        }
    }
}

function Invoke-ForjaGit {
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string[]]$Arguments
    )

    $resolvedPath = [System.IO.Path]::GetFullPath($RepositoryPath)
    Invoke-ForjaNativeProcess -FilePath 'git' -Arguments (@('-C', $resolvedPath, '--no-replace-objects') + $Arguments) -WorkingDirectory $resolvedPath -EnvironmentToRemove $script:GitEnvironmentOverrides
}

function Test-ForjaTraversalSegment {
    param([Parameter(Mandatory)][string]$Path)

    $segments = @($Path -split '[\\/]')
    return ($segments -contains '..')
}

function Get-ForjaPathComparison {
    return [System.StringComparison]::Ordinal
}

function Resolve-ForjaPathObservation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Anchor
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or $Path.Contains([char]0)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'InvalidPath' -Properties @{ RequestedPath = $Path }
    }
    if ($IsWindows -and ($Path.StartsWith('\\') -or $Path.StartsWith('//') -or $Path.StartsWith('\\?\') -or $Path.StartsWith('\\.\'))) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnsupportedNetworkOrDevicePath' -Properties @{ RequestedPath = $Path }
    }
    if ($IsWindows -and $Path -match '\A[A-Za-z]:[^\\/]') {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'DriveRelativePathRejected' -Properties @{ RequestedPath = $Path }
    }
    if ([System.IO.Path]::IsPathRooted($Path) -and -not [System.IO.Path]::IsPathFullyQualified($Path)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'AmbiguousRootedPathRejected' -Properties @{ RequestedPath = $Path }
    }
    if (Test-ForjaTraversalSegment -Path $Path) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'TraversalSegmentRejected' -Properties @{ RequestedPath = $Path }
    }

    try {
        if ([System.IO.Path]::IsPathFullyQualified($Path)) {
            $lexicalPath = [System.IO.Path]::GetFullPath($Path)
        }
        else {
            if ([string]::IsNullOrWhiteSpace($Anchor) -or -not [System.IO.Path]::IsPathFullyQualified($Anchor)) {
                return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RelativePathRequiresAbsoluteAnchor' -Properties @{ RequestedPath = $Path }
            }
            if (($IsWindows -and ($Anchor.StartsWith('\\') -or $Anchor.StartsWith('//') -or $Anchor.StartsWith('\\?\') -or $Anchor.StartsWith('\\.\'))) -or (Test-ForjaTraversalSegment -Path $Anchor)) {
                return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnsupportedOrAmbiguousAnchor' -Properties @{ RequestedPath = $Path; Anchor = $Anchor }
            }
            $lexicalPath = [System.IO.Path]::GetFullPath((Join-Path $Anchor $Path))
        }
    }
    catch {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'InvalidPath' -Properties @{ RequestedPath = $Path; Detail = $_.Exception.Message }
    }

    $root = [System.IO.Path]::GetPathRoot($lexicalPath)
    if ([string]::IsNullOrWhiteSpace($root)) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'PathRootUnavailable' -Properties @{ RequestedPath = $Path; CanonicalPath = $lexicalPath }
    }
    $existing = $true
    $existingAncestor = $root
    $physicalPath = $null
    $reparsePoints = [System.Collections.Generic.List[string]]::new()
    $probe = $root
    try {
        $rootItem = Get-Item -LiteralPath $root -Force -ErrorAction Stop
        $existingAncestor = $rootItem.FullName
        $physicalPath = $rootItem.FullName
        if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            $reparsePoints.Add($rootItem.FullName)
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ReparsePointOrSymbolicLink' -Properties @{
                RequestedPath = $Path; CanonicalPath = $lexicalPath; ExistingAncestor = $rootItem.FullName; PathRoot = $root; Exists = $existing; ReparsePoints = @($reparsePoints)
            }
        }
    }
    catch {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'PathRootUnavailable' -Properties @{
            RequestedPath = $Path
            CanonicalPath = $lexicalPath
            FailedPath    = $root
            Detail        = $_.Exception.Message
        }
    }
    $relative = [System.IO.Path]::GetRelativePath($root, $lexicalPath)
    $segments = @(if ($relative -eq '.') { @() } else { @($relative -split '[\\/]') })
    for ($segmentIndex = 0; $segmentIndex -lt $segments.Count; $segmentIndex++) {
        $segment = $segments[$segmentIndex]
        $probe = Join-Path $probe $segment
        try {
            $item = Get-Item -LiteralPath $probe -Force -ErrorAction Stop
        }
        catch [System.Management.Automation.ItemNotFoundException] {
            $existing = $false
            break
        }
        catch {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'PathAncestorUnavailable' -Properties @{
                RequestedPath = $Path
                CanonicalPath = $lexicalPath
                FailedPath    = $probe
                Detail        = $_.Exception.Message
            }
        }
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            $reparsePoints.Add($item.FullName)
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ReparsePointOrSymbolicLink' -Properties @{
                RequestedPath = $Path; CanonicalPath = $lexicalPath; ExistingAncestor = $item.FullName; PathRoot = $root; Exists = $existing; ReparsePoints = @($reparsePoints)
            }
        }
        if ($segmentIndex -lt ($segments.Count - 1) -and -not $item.PSIsContainer) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ExistingAncestorNotDirectory' -Properties @{
                RequestedPath = $Path; CanonicalPath = $lexicalPath; ExistingAncestor = $item.FullName; PathRoot = $root; Exists = $false
            }
        }
        $existingAncestor = $item.FullName
        $physicalPath = $item.FullName
    }
    if ($reparsePoints.Count -gt 0) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ReparsePointOrSymbolicLink' -Properties @{
            RequestedPath    = $Path
            CanonicalPath    = $lexicalPath
            ExistingAncestor = $existingAncestor
            PathRoot         = $root
            Exists           = $existing
            ReparsePoints    = @($reparsePoints)
        }
    }

    $canonicalPath = if ([string]::Equals($lexicalPath, $root, (Get-ForjaPathComparison))) {
        $root
    }
    else {
        $lexicalPath.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'CanonicalPathObserved' -Properties @{
        RequestedPath     = $Path
        CanonicalPath     = $canonicalPath
        ExistingAncestor  = $existingAncestor
        PathRoot          = $root
        Exists            = $existing
        PhysicalPath      = if ($existing) { $physicalPath } else { $null }
        ExistingPathAndAncestorsInspected = $existing
        ReparsePoints     = @()
        Comparison        = 'OrdinalConservative'
        PhysicalScope     = if ($existing) { 'ExistingPathAndAncestors' } else { 'ExistingAncestorOnly' }
        ObservationTimeUtc = [datetimeoffset]::UtcNow
    }
}

function Test-ForjaPathContainment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ParentPath,
        [Parameter(Mandatory)][string]$CandidatePath
    )

    $parent = Resolve-ForjaPathObservation -Path $ParentPath
    if ($parent.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $parent.Outcome -Reason "Parent:$($parent.Reason)" -Properties @{ Parent = $parent; Candidate = $null; IsContained = $false }
    }
    $candidate = Resolve-ForjaPathObservation -Path $CandidatePath
    if ($candidate.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $candidate.Outcome -Reason "Candidate:$($candidate.Reason)" -Properties @{ Parent = $parent; Candidate = $candidate; IsContained = $false }
    }

    $comparison = Get-ForjaPathComparison
    $root = $parent.PathRoot.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $parentPath = $parent.CanonicalPath.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $candidatePath = $candidate.CanonicalPath.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    if ([string]::Equals($parentPath, $root, $comparison)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'FilesystemRootCannotBeSafetyParent' -Properties @{ Parent = $parent; Candidate = $candidate; IsContained = $false }
    }
    if ([string]::Equals($parentPath, $candidatePath, $comparison)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'CandidateEqualsParent' -Properties @{ Parent = $parent; Candidate = $candidate; IsContained = $false }
    }

    $prefix = $parentPath + [System.IO.Path]::DirectorySeparatorChar
    $contained = $candidatePath.StartsWith($prefix, $comparison)
    $outcome = if ($contained) { 'SUCCEEDED_VERIFIED' } else { 'REFUSED' }
    $reason = if ($contained) { 'Contained' } else { 'OutsideParent' }
    New-ForjaIdentityResult -Outcome $outcome -Reason $reason -Properties @{
        Parent      = $parent
        Candidate   = $candidate
        IsContained = $contained
        ContainmentKind = if ($contained -and $parent.ExistingPathAndAncestorsInspected -and $candidate.ExistingPathAndAncestorsInspected) { 'ExistingPathsAndAncestorsInspected' } elseif ($contained) { 'LexicalBelowInspectedAncestor' } else { 'None' }
    }
}

function Get-ForjaRepositoryIdentity {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepositoryPath)

    $path = Resolve-ForjaPathObservation -Path $RepositoryPath -Anchor (Get-Location).Path
    if ($path.Outcome -ne 'SUCCEEDED_VERIFIED' -or -not $path.Exists) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RepositoryPathUnavailable' -Properties @{ RequestedPath = $RepositoryPath; PathObservation = $path }
    }

    $bareInvocation = Invoke-ForjaGit -RepositoryPath $path.CanonicalPath -Arguments @('rev-parse', '--is-bare-repository')
    if ($bareInvocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'NotARepositoryOrGitUnavailable' -Properties @{ RequestedPath = $RepositoryPath; Invocation = $bareInvocation }
    }
    $bareText = Get-ForjaSingleOutputLine -Invocation $bareInvocation
    if ($bareText -cne 'true' -and $bareText -cne 'false') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'InvalidBareRepositoryObservation' -Properties @{ Invocation = $bareInvocation }
    }
    $isBare = $bareText -ceq 'true'

    $commands = [ordered]@{
        GitDirectory    = @('rev-parse', '--absolute-git-dir')
        GitCommonDir    = @('rev-parse', '--path-format=absolute', '--git-common-dir')
        ObjectFormat    = @('rev-parse', '--show-object-format')
    }
    if (-not $isBare) {
        $commands['RepositoryRoot'] = @('rev-parse', '--show-toplevel')
    }
    $values = @{}
    $invocations = @{}
    foreach ($name in $commands.Keys) {
        $invocation = Invoke-ForjaGit -RepositoryPath $path.CanonicalPath -Arguments $commands[$name]
        $invocations[$name] = $invocation
        if ($invocation.Status -ne 'Succeeded') {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason "RepositoryObservationFailed:$name" -Properties @{ Invocation = $invocation }
        }
        $value = Get-ForjaSingleOutputLine -Invocation $invocation -PreserveWhitespace:($name -in @('GitDirectory', 'GitCommonDir', 'RepositoryRoot'))
        if ([string]::IsNullOrWhiteSpace($value)) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason "AmbiguousRepositoryObservation:$name" -Properties @{ Invocation = $invocation }
        }
        $values[$name] = $value
    }

    $objectFormat = $values.ObjectFormat.ToLowerInvariant()
    if ($objectFormat -cne 'sha1') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnsupportedObjectFormat' -Properties @{ ObjectFormat = $objectFormat; RequestedPath = $RepositoryPath }
    }

    $rootPath = if ($isBare) { $path.CanonicalPath } else { [System.IO.Path]::GetFullPath($values.RepositoryRoot) }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'RepositoryIdentityObserved' -Properties @{
        Disclosure             = 'LocalSensitive'
        RequestedPath          = $path.CanonicalPath
        RepositoryRoot         = $rootPath
        GitCommonDirectory     = [System.IO.Path]::GetFullPath($values.GitCommonDir)
        WorktreeGitDirectory   = [System.IO.Path]::GetFullPath($values.GitDirectory)
        IsBare                 = $isBare
        ObjectFormat           = $objectFormat
        ObservationSource      = 'LocalGit'
        ObservationTimeUtc     = [datetimeoffset]::UtcNow
    }
}

function Test-ForjaGitReferenceName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ValidateSet('Branch', 'FullRef')][string]$Kind,
        [ValidateSet('Heads', 'Remotes', 'Tags', 'Any')][string]$Namespace = 'Any'
    )

    if ([string]::IsNullOrWhiteSpace($Name) -or $Name.StartsWith('-') -or $Name.Contains([char]0)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'InvalidOrOptionLikeReference' -Properties @{ IsValid = $false; Name = $Name }
    }
    if ($Name.Contains('@{') -or $Name.IndexOfAny(@([char]'^', [char]'~', [char]':')) -ge 0) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'RevisionExpressionRejected' -Properties @{ IsValid = $false; Name = $Name }
    }

    if ($Kind -eq 'Branch') {
        if ($Name.StartsWith('refs/')) {
            return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'BranchRequiresShortLiteralName' -Properties @{ IsValid = $false; Name = $Name }
        }
        $fullRef = "refs/heads/$Name"
        $arguments = @('check-ref-format', '--branch', $Name)
    }
    else {
        if (-not $Name.StartsWith('refs/', [System.StringComparison]::Ordinal)) {
            return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'FullReferenceRequired' -Properties @{ IsValid = $false; Name = $Name }
        }
        $fullRef = $Name
        $arguments = @('check-ref-format', $Name)
    }

    $requiredPrefix = switch ($Namespace) {
        'Heads' { 'refs/heads/' }
        'Remotes' { 'refs/remotes/' }
        'Tags' { 'refs/tags/' }
        default { $null }
    }
    if ($requiredPrefix -and -not $fullRef.StartsWith($requiredPrefix, [System.StringComparison]::Ordinal)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnexpectedReferenceNamespace' -Properties @{ IsValid = $false; Name = $Name; FullReference = $fullRef }
    }

    $invocation = Invoke-ForjaGit -RepositoryPath $RepositoryPath -Arguments $arguments
    if ($invocation.Status -eq 'Succeeded') {
        if ($Kind -eq 'Branch') {
            $validatedName = Get-ForjaSingleOutputLine -Invocation $invocation -PreserveWhitespace
            if ($null -eq $validatedName -or $validatedName -cne $Name) {
                return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedReferenceValidationOutput' -Properties @{ IsValid = $false; Name = $Name; FullReference = $fullRef; Invocation = $invocation }
            }
        }
        elseif (-not [string]::IsNullOrEmpty($invocation.StandardOutput)) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnexpectedReferenceValidationOutput' -Properties @{ IsValid = $false; Name = $Name; FullReference = $fullRef; Invocation = $invocation }
        }
        return New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ValidReference' -Properties @{ IsValid = $true; Name = $Name; FullReference = $fullRef; Invocation = $invocation }
    }
    if ($invocation.Status -eq 'ExitedNonZero' -and $invocation.ExitCode -in @(1, 128)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'GitRejectedReference' -Properties @{ IsValid = $false; Name = $Name; FullReference = $fullRef; Invocation = $invocation }
    }
    New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ReferenceValidationUnavailable' -Properties @{ IsValid = $false; Name = $Name; FullReference = $fullRef; Invocation = $invocation }
}

function Get-ForjaGitReferenceObservation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$FullReference,
        [ValidateSet('Heads', 'Remotes', 'Tags', 'Any')][string]$Namespace = 'Any'
    )

    $repository = Get-ForjaRepositoryIdentity -RepositoryPath $RepositoryPath
    if ($repository.Outcome -ne 'SUCCEEDED_VERIFIED' -or $repository.ObjectFormat -cne 'sha1') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'SupportedRepositoryIdentityUnavailable' -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Repository = $repository }
    }
    $validation = Test-ForjaGitReferenceName -RepositoryPath $repository.RepositoryRoot -Name $FullReference -Kind FullRef -Namespace $Namespace
    if (-not $validation.IsValid) {
        return New-ForjaIdentityResult -Outcome $validation.Outcome -Reason $validation.Reason -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Validation = $validation }
    }
    $existence = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('show-ref', '--verify', '--quiet', $FullReference)
    if ($existence.Status -eq 'ExitedNonZero' -and $existence.ExitCode -eq 1) {
        return New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ReferenceNotFound' -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Invocation = $existence }
    }
    if ($existence.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ReferenceExistenceCheckFailed' -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Invocation = $existence }
    }
    $invocation = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('show-ref', '--verify', '--hash', $FullReference)
    if ($invocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ReferenceLookupFailedAfterExistence' -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Invocation = $invocation; ExistenceInvocation = $existence }
    }
    $commit = Get-ForjaSingleOutputLine -Invocation $invocation
    if ($null -eq $commit -or $commit -cnotmatch '\A[0-9a-f]{40}\z') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'InvalidOrAmbiguousReferenceOutput' -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Invocation = $invocation }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ReferenceObserved' -Properties @{ Exists = $true; FullReference = $FullReference; Commit = $commit; Invocation = $invocation; ObservationTimeUtc = $invocation.ObservationTimeUtc }
}

function Get-ForjaGitCommitObservation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$Commit
    )

    $repository = Get-ForjaRepositoryIdentity -RepositoryPath $RepositoryPath
    if ($repository.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RepositoryIdentityUnavailable' -Properties @{ Exists = $false; IsCommit = $false; Commit = $Commit; Repository = $repository }
    }
    if ($repository.ObjectFormat -cne 'sha1') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnsupportedObjectFormat' -Properties @{ Exists = $false; IsCommit = $false; Commit = $Commit; Repository = $repository }
    }
    if ($Commit -cnotmatch '\A[0-9A-Fa-f]{40}\z') {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ExactFullCommitRequired' -Properties @{ Exists = $false; IsCommit = $false; Commit = $Commit; Repository = $repository }
    }
    $normalizedCommit = $Commit.ToLowerInvariant()
    $existence = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('rev-parse', '--verify', '--quiet', "$normalizedCommit^{object}")
    if ($existence.Status -eq 'ExitedNonZero' -and $existence.ExitCode -eq 1) {
        return New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ObjectNotFound' -Properties @{ Exists = $false; IsCommit = $false; Commit = $normalizedCommit; Repository = $repository; Invocation = $existence }
    }
    if ($existence.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ObjectExistenceCheckFailed' -Properties @{ Exists = $false; IsCommit = $false; Commit = $normalizedCommit; Repository = $repository; Invocation = $existence }
    }
    $resolvedObject = Get-ForjaSingleOutputLine -Invocation $existence
    if ($null -eq $resolvedObject -or $resolvedObject -cne $normalizedCommit) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ObjectIdentityOutputMismatch' -Properties @{ Exists = $false; IsCommit = $false; Commit = $normalizedCommit; Repository = $repository; Invocation = $existence }
    }
    $invocation = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('cat-file', '-t', $normalizedCommit)
    if ($invocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ObjectTypeLookupFailed' -Properties @{ Exists = $true; IsCommit = $false; Commit = $normalizedCommit; Repository = $repository; Invocation = $invocation; ExistenceInvocation = $existence }
    }
    $type = Get-ForjaSingleOutputLine -Invocation $invocation
    if ($type -notin @('commit', 'tree', 'blob', 'tag')) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedObjectTypeOutput' -Properties @{ Exists = $true; IsCommit = $false; ObjectType = $type; Commit = $normalizedCommit; Repository = $repository; Invocation = $invocation }
    }
    if ($type -cne 'commit') {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ObjectIsNotCommit' -Properties @{ Exists = $true; IsCommit = $false; ObjectType = $type; Commit = $normalizedCommit; Repository = $repository; Invocation = $invocation }
    }
    $treeInvocation = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('show', '-s', '--format=%T', $normalizedCommit)
    $tree = if ($treeInvocation.Status -eq 'Succeeded') { Get-ForjaSingleOutputLine -Invocation $treeInvocation } else { $null }
    if ($null -eq $tree -or $tree -cnotmatch '\A[0-9a-f]{40}\z') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'CommitTreeObservationUnavailable' -Properties @{ Exists = $true; IsCommit = $false; Commit = $normalizedCommit; Repository = $repository; Invocation = $treeInvocation }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ExactCommitObserved' -Properties @{ Exists = $true; IsCommit = $true; ObjectType = 'commit'; Commit = $normalizedCommit; Tree = $tree; Repository = $repository; Invocation = $invocation; ObservationTimeUtc = $invocation.ObservationTimeUtc }
}

function Test-ForjaGitHubNameWithOwner {
    param($Value)

    if ($Value -isnot [string] -or $Value -cnotmatch '\A[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z') {
        return $false
    }
    [string[]]$coordinates = $Value.Split([char]'/', [System.StringSplitOptions]::None)
    return ($coordinates.Count -eq 2 -and $coordinates[0] -notin @('.', '..') -and $coordinates[1] -notin @('.', '..'))
}

function ConvertTo-ForjaGitHubRemoteIdentity {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Url)

    if ([string]::IsNullOrWhiteSpace($Url) -or $Url.Contains([char]0)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'InvalidRemoteUrl' -Properties @{ Url = $Url }
    }
    $owner = $null
    $name = $null
    $transport = $null
    if ($Url -match '\Ahttps://github\.com/([^/]+)/([^/?#]+)\z') {
        $owner = $Matches[1]
        $name = $Matches[2]
        $transport = 'https'
    }
    elseif ($Url -match '\Assh://git@github\.com/([^/]+)/([^/?#]+)\z') {
        $owner = $Matches[1]
        $name = $Matches[2]
        $transport = 'ssh'
    }
    elseif ($Url -match '\Agit@github\.com:([^/]+)/([^/?#]+)\z') {
        $owner = $Matches[1]
        $name = $Matches[2]
        $transport = 'scp-ssh'
    }
    else {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnsupportedRemoteUrl' -Properties @{ Url = $Url }
    }
    if ($name.EndsWith('.git', [System.StringComparison]::OrdinalIgnoreCase)) {
        $name = $name.Substring(0, $name.Length - 4)
    }
    if ($owner -cnotmatch '\A[A-Za-z0-9_.-]+\z' -or $name -cnotmatch '\A[A-Za-z0-9_.-]+\z' -or $owner -in @('.', '..') -or $name -in @('.', '..')) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'InvalidGitHubCoordinates' -Properties @{ Url = $Url }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'SupportedGitHubRemote' -Properties @{
        Disclosure    = 'LocalSensitive'
        Url           = $Url
        Transport     = $transport
        Host          = 'github.com'
        Owner         = $owner
        Name          = $name
        NameWithOwner = "$owner/$name"
    }
}

function Get-ForjaGitRemoteIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$RemoteName
    )

    if ($RemoteName -cnotmatch '\A[A-Za-z0-9._-]+\z' -or $RemoteName.StartsWith('-')) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'InvalidRemoteName' -Properties @{ RemoteName = $RemoteName }
    }
    $repository = Get-ForjaRepositoryIdentity -RepositoryPath $RepositoryPath
    if ($repository.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RepositoryIdentityUnavailable' -Properties @{ Repository = $repository; RemoteName = $RemoteName }
    }

    $unsafeTransportConfiguration = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @(
        'config', '--show-origin', '--get-regexp',
        '^(core\.sshcommand|core\.gitproxy|http\..*\.proxy|http\.proxy|remote\..*\.proxy)$'
    )
    if ($unsafeTransportConfiguration.Status -eq 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnsupportedGitTransportConfiguration' -Properties @{
            Repository = $repository; RemoteName = $RemoteName; Invocation = $unsafeTransportConfiguration
        }
    }
    if ($unsafeTransportConfiguration.Status -ne 'ExitedNonZero' -or $unsafeTransportConfiguration.ExitCode -ne 1) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'GitTransportConfigurationUnavailable' -Properties @{
            Repository = $repository; RemoteName = $RemoteName; Invocation = $unsafeTransportConfiguration
        }
    }

    $rawFetch = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('config', '--get-all', "remote.$RemoteName.url")
    $rawPush = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('config', '--get-all', "remote.$RemoteName.pushurl")
    if ($rawFetch.Status -ne 'Succeeded' -or ($rawPush.Status -ne 'Succeeded' -and -not ($rawPush.Status -eq 'ExitedNonZero' -and $rawPush.ExitCode -eq 1))) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RawRemoteConfigurationUnavailable' -Properties @{ Repository = $repository; RemoteName = $RemoteName; FetchInvocation = $rawFetch; PushInvocation = $rawPush }
    }
    $rawFetchUrls = @($rawFetch.StandardOutput -split "`r?`n" | Where-Object { $_.Length -gt 0 })
    $rawPushUrls = if ($rawPush.Status -eq 'Succeeded') { @($rawPush.StandardOutput -split "`r?`n" | Where-Object { $_.Length -gt 0 }) } else { @($rawFetchUrls) }
    $rewriteConfiguration = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('config', '--get-regexp', '^url\..*\.(insteadof|pushinsteadof)$')
    if ($rewriteConfiguration.Status -eq 'Succeeded') {
        $applicableRewrite = @($rewriteConfiguration.StandardOutput -split "`r?`n" | Where-Object {
            if ($_.Length -eq 0) { return $false }
            if ($_ -notmatch '\Aurl\..*\.(insteadof|pushinsteadof)\s+(.+)\z') { return $true }
            $kind = $Matches[1]
            $prefix = $Matches[2]
            $targets = if ($kind -ceq 'pushinsteadof') { $rawPushUrls } else { $rawFetchUrls }
            @($targets | Where-Object { $_.StartsWith($prefix, [System.StringComparison]::Ordinal) }).Count -gt 0
        })
        if ($applicableRewrite.Count -gt 0) {
            return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnsupportedGitTransportConfiguration' -Properties @{ Repository = $repository; RemoteName = $RemoteName; Invocation = $rewriteConfiguration }
        }
    }
    elseif ($rewriteConfiguration.Status -ne 'ExitedNonZero' -or $rewriteConfiguration.ExitCode -ne 1) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'GitTransportConfigurationUnavailable' -Properties @{ Repository = $repository; RemoteName = $RemoteName; Invocation = $rewriteConfiguration }
    }

    $fetch = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('remote', 'get-url', '--all', $RemoteName)
    $push = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('remote', 'get-url', '--push', '--all', $RemoteName)
    foreach ($pair in @(@('Fetch', $fetch), @('Push', $push))) {
        if ($pair[1].Status -ne 'Succeeded') {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason "$($pair[0])RemoteUrlUnavailable" -Properties @{ Repository = $repository; RemoteName = $RemoteName; Invocation = $pair[1] }
        }
    }
    $fetchUrls = @($fetch.StandardOutput -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim() })
    $pushUrls = @($push.StandardOutput -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim() })
    if ($fetchUrls.Count -ne 1 -or $pushUrls.Count -ne 1) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'MultipleOrMissingRemoteUrls' -Properties @{ Repository = $repository; RemoteName = $RemoteName; FetchUrls = $fetchUrls; PushUrls = $pushUrls }
    }
    $fetchIdentity = ConvertTo-ForjaGitHubRemoteIdentity -Url $fetchUrls[0]
    $pushIdentity = ConvertTo-ForjaGitHubRemoteIdentity -Url $pushUrls[0]
    if ($fetchIdentity.Outcome -ne 'SUCCEEDED_VERIFIED' -or $pushIdentity.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnsupportedRemoteIdentity' -Properties @{ Repository = $repository; RemoteName = $RemoteName; Fetch = $fetchIdentity; Push = $pushIdentity }
    }
    if (-not [string]::Equals($fetchIdentity.NameWithOwner, $pushIdentity.NameWithOwner, [System.StringComparison]::OrdinalIgnoreCase)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'FetchPushIdentityMismatch' -Properties @{ Repository = $repository; RemoteName = $RemoteName; Fetch = $fetchIdentity; Push = $pushIdentity }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'RemoteIdentityObserved' -Properties @{
        Disclosure         = 'LocalSensitive'
        Repository         = $repository
        RemoteName         = $RemoteName
        Host               = $fetchIdentity.Host
        NameWithOwner      = $fetchIdentity.NameWithOwner
        Fetch              = $fetchIdentity
        Push               = $pushIdentity
        ObservationSource  = 'LocalGitEffectiveRemoteConfiguration'
        ObservationTimeUtc = [datetimeoffset]::UtcNow
    }
}

function Get-ForjaGitHubProviderIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$RemoteIdentity,
        [string]$ExpectedProviderId,
        [string]$WorkingDirectory = (Get-Location).Path
    )

    $remoteProperties = if ($null -ne $RemoteIdentity) { @($RemoteIdentity.PSObject.Properties.Name) } else { @() }
    if ($RemoteIdentity -isnot [pscustomobject] -or @(@('Outcome', 'Host', 'NameWithOwner') | Where-Object { $remoteProperties -cnotcontains $_ }).Count -gt 0) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnverifiedRemoteIdentity' -Properties @{ ProviderId = $null }
    }
    if ($RemoteIdentity.Outcome -isnot [string] -or $RemoteIdentity.Outcome -cne 'SUCCEEDED_VERIFIED' -or
        $RemoteIdentity.Host -isnot [string] -or $RemoteIdentity.Host -cne 'github.com' -or
        -not (Test-ForjaGitHubNameWithOwner -Value $RemoteIdentity.NameWithOwner)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'MalformedRemoteIdentity' -Properties @{ ProviderId = $null }
    }
    $endpoint = 'repos/' + $RemoteIdentity.NameWithOwner
    $invocation = Invoke-ForjaNativeProcess -FilePath 'gh' -Arguments @('api', '--hostname', 'github.com', '--method', 'GET', $endpoint) -WorkingDirectory ([System.IO.Path]::GetFullPath($WorkingDirectory)) -EnvironmentToRemove ($script:GitEnvironmentOverrides + $script:ProviderEnvironmentOverrides)
    if ($invocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ProviderObservationUnavailable' -Properties @{ ProviderId = $null; Invocation = $invocation; ExplicitTarget = $endpoint }
    }
    try {
        $response = ConvertFrom-Json -InputObject $invocation.StandardOutput -NoEnumerate -ErrorAction Stop
    }
    catch {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderResponse' -Properties @{ ProviderId = $null; Invocation = $invocation; ExplicitTarget = $endpoint }
    }
    if ($response -isnot [pscustomobject] -or $response -is [array]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnexpectedProviderResponseShape' -Properties @{ ProviderId = $null; ExplicitTarget = $endpoint }
    }
    $properties = @($response.PSObject.Properties.Name)
    if (@(@('id', 'full_name', 'fork') | Where-Object { $properties -cnotcontains $_ }).Count -gt 0) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'IncompleteProviderResponse' -Properties @{ ProviderId = $null; ExplicitTarget = $endpoint }
    }
    $validIntegerTypes = @([byte], [sbyte], [int16], [uint16], [int32], [uint32], [int64], [uint64])
    if ($null -eq $response.id -or $response.id.GetType() -notin $validIntegerTypes -or [decimal]$response.id -le 0) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderId' -Properties @{ ProviderId = $null; ExplicitTarget = $endpoint }
    }
    if (-not (Test-ForjaGitHubNameWithOwner -Value $response.full_name)) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderCanonicalName' -Properties @{ ProviderId = $null; ExplicitTarget = $endpoint }
    }
    if ($response.fork -isnot [bool]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderForkState' -Properties @{ ProviderId = $null; ExplicitTarget = $endpoint }
    }
    if (-not [string]::Equals([string]$response.full_name, [string]$RemoteIdentity.NameWithOwner, [System.StringComparison]::OrdinalIgnoreCase)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ProviderCanonicalNameMismatch' -Properties @{ ProviderId = [string]$response.id; ProviderNameWithOwner = [string]$response.full_name; ExplicitTarget = $endpoint }
    }
    $providerId = ([decimal]$response.id).ToString([System.Globalization.CultureInfo]::InvariantCulture)
    if (-not [string]::IsNullOrWhiteSpace($ExpectedProviderId) -and $providerId -cne $ExpectedProviderId) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ProviderImmutableIdentityMismatch' -Properties @{ ProviderId = $providerId; ExpectedProviderId = $ExpectedProviderId; ProviderNameWithOwner = [string]$response.full_name; ExplicitTarget = $endpoint }
    }
    $parentProviderId = $null
    $parentNameWithOwner = $null
    if ($response.fork) {
        if ($properties -cnotcontains 'parent' -or $response.parent -isnot [pscustomobject]) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MissingForkParentIdentity' -Properties @{ ProviderId = $providerId; ExplicitTarget = $endpoint }
        }
        $parentProperties = @($response.parent.PSObject.Properties.Name)
        if (@(@('id', 'full_name') | Where-Object { $parentProperties -cnotcontains $_ }).Count -gt 0) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'IncompleteForkParentIdentity' -Properties @{ ProviderId = $providerId; ExplicitTarget = $endpoint }
        }
        if ($null -eq $response.parent.id -or $response.parent.id.GetType() -notin $validIntegerTypes -or [decimal]$response.parent.id -le 0 -or
            -not (Test-ForjaGitHubNameWithOwner -Value $response.parent.full_name)) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedForkParentIdentity' -Properties @{ ProviderId = $providerId; ExplicitTarget = $endpoint }
        }
        $parentProviderId = ([decimal]$response.parent.id).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        $parentNameWithOwner = $response.parent.full_name
    }

    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ProviderIdentityObserved' -Properties @{
        Disclosure             = 'LocalSensitive'
        Host                   = 'github.com'
        ProviderId             = $providerId
        ProviderNameWithOwner  = [string]$response.full_name
        IsFork                 = $response.fork
        ParentProviderId       = $parentProviderId
        ParentNameWithOwner    = $parentNameWithOwner
        ExplicitTarget         = $endpoint
        ObservationSource      = 'GitHubApi'
        ObservationTimeUtc     = $invocation.ObservationTimeUtc
        Invocation             = $invocation
    }
}

function Get-ForjaRemoteReferenceTransportObservation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$RemoteUrl,
        [Parameter(Mandatory)][string]$FullReference
    )

    $referenceValidation = Test-ForjaGitReferenceName -RepositoryPath $RepositoryPath -Name $FullReference -Kind FullRef
    if (-not $referenceValidation.IsValid) {
        return New-ForjaIdentityResult -Outcome $referenceValidation.Outcome -Reason 'InvalidRemoteBaseReference' -Properties @{
            Source = 'RemoteLsRemote'; Authoritative = $false; ObservedAtUtc = $null
            FullReference = $FullReference; Commit = $null; Unambiguous = $false
        }
    }

    $invocation = Invoke-ForjaGit -RepositoryPath $RepositoryPath -Arguments @('ls-remote', '--exit-code', '--refs', $RemoteUrl, $FullReference)
    if ($invocation.Status -eq 'ExitedNonZero' -and $invocation.ExitCode -eq 2) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RemoteReferenceMissing' -Properties @{
            Source = 'RemoteLsRemote'; Authoritative = $true; ObservedAtUtc = $invocation.ObservationTimeUtc
            FullReference = $FullReference; Commit = $null; Unambiguous = $true; Invocation = $invocation
        }
    }
    if ($invocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RemoteObservationUnavailable' -Properties @{
            Source = 'RemoteLsRemote'; Authoritative = $false; ObservedAtUtc = $invocation.ObservationTimeUtc
            FullReference = $FullReference; Commit = $null; Unambiguous = $false; Invocation = $invocation
        }
    }

    $lines = @($invocation.StandardOutput -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($lines.Count -ne 1 -or $lines[0] -notmatch '\A([0-9A-Fa-f]{40})\s+(.+)\z' -or $Matches[2] -cne $FullReference) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RemoteObservationMalformedOrAmbiguous' -Properties @{
            Source = 'RemoteLsRemote'; Authoritative = $true; ObservedAtUtc = $invocation.ObservationTimeUtc
            FullReference = $FullReference; Commit = $null; Unambiguous = $false; Invocation = $invocation
        }
    }

    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'RemoteReferenceTransportObserved' -Properties @{
        Disclosure        = 'LocalSensitive'
        Source            = 'RemoteLsRemote'
        ObservedAtUtc     = $invocation.ObservationTimeUtc
        FullReference     = $FullReference
        Commit            = $Matches[1].ToLowerInvariant()
        Unambiguous       = $true
        Invocation        = $invocation
    }
}

function Get-ForjaGitHubRefObservation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$ProviderIdentity,
        [Parameter(Mandatory)][string]$FullReference,
        [Parameter(Mandatory)][string]$WorkingDirectory
    )

    if ($ProviderIdentity -isnot [pscustomobject] -or $ProviderIdentity.Outcome -cne 'SUCCEEDED_VERIFIED' -or
        $ProviderIdentity.Host -cne 'github.com' -or -not (Test-ForjaGitHubNameWithOwner -Value $ProviderIdentity.ProviderNameWithOwner)) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ProviderIdentityUnavailableForRefObservation' -Properties @{ Authoritative = $false; FullReference = $FullReference }
    }
    $referenceValidation = Test-ForjaGitReferenceName -RepositoryPath $WorkingDirectory -Name $FullReference -Kind FullRef
    if (-not $referenceValidation.IsValid) {
        return New-ForjaIdentityResult -Outcome $referenceValidation.Outcome -Reason 'UnsupportedGitHubRef' -Properties @{ Authoritative = $false; FullReference = $FullReference; ReferenceValidation = $referenceValidation }
    }
    # GitHub ref endpoints support only this URI-safe subset here: ASCII branch names with letters, digits, dot, underscore, hyphen, and slash.
    if ($FullReference -notmatch '\Arefs/heads/([A-Za-z0-9._/-]+)\z') {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnsupportedGitHubRefPath' -Properties @{ Authoritative = $false; FullReference = $FullReference; ReferenceValidation = $referenceValidation }
    }
    $branchName = $Matches[1]
    $endpoint = 'repos/' + $ProviderIdentity.ProviderNameWithOwner + '/git/ref/heads/' + $branchName
    $invocation = Invoke-ForjaNativeProcess -FilePath 'gh' -Arguments @('api', '--hostname', 'github.com', '--method', 'GET', $endpoint) -WorkingDirectory ([System.IO.Path]::GetFullPath($WorkingDirectory)) -EnvironmentToRemove ($script:GitEnvironmentOverrides + $script:ProviderEnvironmentOverrides)
    if ($invocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ProviderRefObservationUnavailable' -Properties @{ Authoritative = $false; FullReference = $FullReference; Invocation = $invocation; ExplicitTarget = $endpoint }
    }
    try { $response = ConvertFrom-Json -InputObject $invocation.StandardOutput -NoEnumerate -ErrorAction Stop }
    catch { return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderRefResponse' -Properties @{ Authoritative = $false; FullReference = $FullReference; ExplicitTarget = $endpoint } }
    if ($response -isnot [pscustomobject] -or $response -is [array]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderRefResponse' -Properties @{ Authoritative = $false; FullReference = $FullReference; ExplicitTarget = $endpoint }
    }
    $responseProperties = @($response.PSObject.Properties.Name)
    if ($responseProperties -notcontains 'ref' -or $responseProperties -notcontains 'object' -or $response.ref -isnot [string] -or
        $response.object -isnot [pscustomobject] -or $response.object -is [array]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderRefResponse' -Properties @{ Authoritative = $false; FullReference = $FullReference; ExplicitTarget = $endpoint }
    }
    $objectProperties = @($response.object.PSObject.Properties.Name)
    if ($objectProperties -notcontains 'sha' -or $objectProperties -notcontains 'type' -or $response.object.type -isnot [string] -or
        $response.object.sha -isnot [string] -or $response.ref -cne $FullReference -or $response.object.type -cne 'commit' -or
        $response.object.sha -cnotmatch '\A[0-9A-Fa-f]{40}\z') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderRefResponse' -Properties @{ Authoritative = $false; FullReference = $FullReference; ExplicitTarget = $endpoint }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ProviderRefObserved' -Properties @{
        Source = 'GitHubApiRef'; Authoritative = $true; ObservedAtUtc = $invocation.ObservationTimeUtc; FullReference = $FullReference
        Commit = $response.object.sha.ToLowerInvariant(); Unambiguous = $true; ExplicitTarget = $endpoint; Invocation = $invocation
    }
}

function Get-ForjaRemoteBaseObservation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$RemoteName,
        [Parameter(Mandatory)][string]$ExpectedProviderId,
        [Parameter(Mandatory)][string]$FullReference
    )

    if ($ExpectedProviderId -cnotmatch '\A[1-9][0-9]*\z') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ExpectedProviderIdentityMissingOrMalformed' -Properties @{ Authoritative = $false; FullReference = $FullReference }
    }
    $remote = Get-ForjaGitRemoteIdentity -RepositoryPath $RepositoryPath -RemoteName $RemoteName
    if ($remote.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $remote.Outcome -Reason 'EffectiveRemoteIdentityUnavailable' -Properties @{ Authoritative = $false; FullReference = $FullReference; Remote = $remote }
    }
    $provider = Get-ForjaGitHubProviderIdentity -RemoteIdentity $remote -ExpectedProviderId $ExpectedProviderId -WorkingDirectory $remote.Repository.RepositoryRoot
    if ($provider.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $provider.Outcome -Reason 'ProviderIdentityUnavailableOrMismatched' -Properties @{ Authoritative = $false; FullReference = $FullReference; Remote = $remote; Provider = $provider }
    }
    $providerRef = Get-ForjaGitHubRefObservation -ProviderIdentity $provider -FullReference $FullReference -WorkingDirectory $remote.Repository.RepositoryRoot
    if ($providerRef.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $providerRef.Outcome -Reason $providerRef.Reason -Properties @{
            Authoritative = $false; FullReference = $FullReference; Remote = $remote; Provider = $provider; ProviderRef = $providerRef
        }
    }
    $transport = Get-ForjaRemoteReferenceTransportObservation -RepositoryPath $remote.Repository.RepositoryRoot -RemoteUrl $remote.Fetch.Url -FullReference $FullReference
    if ($transport.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $transport.Outcome -Reason $transport.Reason -Properties @{
            Authoritative = $false; FullReference = $FullReference; Remote = $remote; Provider = $provider; Transport = $transport
        }
    }
    if (-not [string]::Equals($transport.Commit, $providerRef.Commit, [System.StringComparison]::OrdinalIgnoreCase)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ProviderAndTransportCommitMismatch' -Properties @{
            Authoritative = $false; FullReference = $FullReference; ProviderRef = $providerRef; Transport = $transport; Remote = $remote; Provider = $provider
        }
    }

    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'AuthoritativeRemoteBaseObserved' -Properties @{
        Type                       = 'ForjaRemoteBaseObservation/v1'
        Disclosure                 = 'LocalSensitive'
        Source                     = 'GitHubApiRef'
        Authoritative              = $true
        ObservedAtUtc              = $providerRef.ObservedAtUtc
        LocalRepositoryRoot        = $remote.Repository.RepositoryRoot
        GitCommonDirectory         = $remote.Repository.GitCommonDirectory
        ObjectFormat               = $remote.Repository.ObjectFormat
        RemoteName                 = $remote.RemoteName
        RemoteFetchUrl             = $remote.Fetch.Url
        RemotePushUrl              = $remote.Push.Url
        ProviderHost               = $provider.Host
        ProviderNameWithOwner      = $provider.ProviderNameWithOwner
        ProviderId                 = $provider.ProviderId
        ProviderIsFork             = $provider.IsFork
        ProviderParentId           = $provider.ParentProviderId
        ProviderParentNameWithOwner = $provider.ParentNameWithOwner
        FullReference              = $transport.FullReference
        Commit                     = $providerRef.Commit
        Unambiguous                = $true
        RemoteObservation          = $remote
        ProviderObservation        = $provider
        ProviderRefObservation     = $providerRef
        TransportObservation       = $transport
    }
}

function Select-ForjaVerifiedBase {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$ExpectedCommit,
        [Parameter(Mandatory)][string]$ExpectedFullReference,
        [Parameter(Mandatory)][ValidateSet('Pinned', 'CurrentAuthoritative')][string]$Mode,
        $Observation,
        [string]$ExpectedRemoteName,
        [string]$ExpectedProviderHost,
        [string]$ExpectedProviderNameWithOwner,
        [string]$ExpectedProviderId,
        [timespan]$MaximumAge = ([timespan]::FromMinutes(5)),
        [datetimeoffset]$NowUtc = [datetimeoffset]::UtcNow
    )

    $referenceValidation = Test-ForjaGitReferenceName -RepositoryPath $RepositoryPath -Name $ExpectedFullReference -Kind FullRef
    if (-not $referenceValidation.IsValid) {
        return New-ForjaIdentityResult -Outcome $referenceValidation.Outcome -Reason 'InvalidExpectedBaseReference' -Properties @{ SelectedCommit = $null; ReferenceValidation = $referenceValidation }
    }
    $commit = Get-ForjaGitCommitObservation -RepositoryPath $RepositoryPath -Commit $ExpectedCommit
    if ($commit.Outcome -ne 'SUCCEEDED_VERIFIED' -or -not $commit.Exists -or -not $commit.IsCommit) {
        $outcome = if ($commit.Outcome -eq 'REFUSED') { 'REFUSED' } else { 'BLOCKED' }
        return New-ForjaIdentityResult -Outcome $outcome -Reason 'ExpectedCommitUnavailable' -Properties @{ SelectedCommit = $null; CommitObservation = $commit }
    }
    if ($Mode -eq 'Pinned') {
        return New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'PinnedCommitSelected' -Properties @{
            SelectedCommit        = $commit.Commit
            ExpectedFullReference = $ExpectedFullReference
            SelectionMode         = 'Pinned'
            ProvesCurrentReference = $false
            CommitObservation     = $commit
        }
    }

    if ($null -eq $Observation) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AuthoritativeObservationMissing' -Properties @{ SelectedCommit = $null }
    }
    if ([string]::IsNullOrWhiteSpace($ExpectedRemoteName) -or $ExpectedProviderHost -cne 'github.com' -or
        -not (Test-ForjaGitHubNameWithOwner -Value $ExpectedProviderNameWithOwner) -or $ExpectedProviderId -cnotmatch '\A[1-9][0-9]*\z') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ExpectedAuthoritativeSubjectMissingOrMalformed' -Properties @{ SelectedCommit = $null }
    }
    if ($Observation -isnot [pscustomobject] -or $Observation -is [array]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AuthoritativeObservationMalformed' -Properties @{ SelectedCommit = $null }
    }
    $requiredProperties = @(
        'Outcome', 'Type', 'Source', 'Authoritative', 'ObservedAtUtc', 'LocalRepositoryRoot', 'GitCommonDirectory', 'ObjectFormat',
        'RemoteName', 'RemoteFetchUrl', 'RemotePushUrl', 'ProviderHost', 'ProviderNameWithOwner', 'ProviderId', 'ProviderIsFork', 'ProviderParentId', 'ProviderParentNameWithOwner',
        'FullReference', 'Commit', 'Unambiguous', 'ProviderRefObservation'
    )
    foreach ($property in $requiredProperties) {
        if ($Observation.PSObject.Properties.Name -cnotcontains $property) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AuthoritativeObservationMalformed' -Properties @{ SelectedCommit = $null }
        }
    }
    foreach ($property in @('Outcome', 'Type', 'Source', 'LocalRepositoryRoot', 'GitCommonDirectory', 'ObjectFormat', 'RemoteName', 'RemoteFetchUrl', 'RemotePushUrl', 'ProviderHost', 'ProviderNameWithOwner', 'ProviderId', 'FullReference', 'Commit')) {
        if ($Observation.$property -isnot [string]) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason "AuthoritativeObservationMalformed:$property" -Properties @{ SelectedCommit = $null }
        }
    }
    if ($Observation.Outcome -cne 'SUCCEEDED_VERIFIED' -or $Observation.Type -cne 'ForjaRemoteBaseObservation/v1' -or
        $Observation.Authoritative -isnot [bool] -or -not $Observation.Authoritative -or
        $Observation.Unambiguous -isnot [bool] -or -not $Observation.Unambiguous -or
        $Observation.ProviderIsFork -isnot [bool]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ObservationNotAuthoritativeOrAmbiguous' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    if ($Observation.ProviderIsFork) {
        if ($Observation.ProviderParentId -isnot [string] -or $Observation.ProviderParentId -cnotmatch '\A[1-9][0-9]*\z' -or
            -not (Test-ForjaGitHubNameWithOwner -Value $Observation.ProviderParentNameWithOwner)) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AuthoritativeForkParentIdentityMalformed' -Properties @{ SelectedCommit = $null; Observation = $Observation }
        }
    }
    elseif ($null -ne $Observation.ProviderParentId -or $null -ne $Observation.ProviderParentNameWithOwner) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnexpectedAuthoritativeParentIdentity' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    if ($Observation.Source -cne 'GitHubApiRef') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnsupportedObservationSource' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    $providerRef = $Observation.ProviderRefObservation
    if ($providerRef -isnot [pscustomobject] -or $providerRef -is [array]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AuthoritativeProviderRefObservationMalformed' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    $providerRefProperties = @($providerRef.PSObject.Properties.Name)
    foreach ($property in @('Source', 'Authoritative', 'ObservedAtUtc', 'FullReference', 'Commit', 'Unambiguous')) {
        if ($providerRefProperties -notcontains $property) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason "AuthoritativeProviderRefObservationMalformed:$property" -Properties @{ SelectedCommit = $null; Observation = $Observation }
        }
    }
    foreach ($property in @('Source', 'FullReference', 'Commit')) {
        if ($providerRef.$property -isnot [string]) {
            return New-ForjaIdentityResult -Outcome "BLOCKED" -Reason "AuthoritativeProviderRefObservationMalformed:$property" -Properties @{ SelectedCommit = $null; Observation = $Observation }
        }
    }
    if ($providerRef.Authoritative -isnot [bool] -or $providerRef.Unambiguous -isnot [bool] -or $providerRef.ObservedAtUtc -isnot [datetimeoffset] -or
        -not $providerRef.Authoritative -or -not $providerRef.Unambiguous -or $providerRef.Source -cne 'GitHubApiRef' -or
        $providerRef.FullReference -cne $ExpectedFullReference -or $providerRef.Commit -cnotmatch '\A[0-9A-Fa-f]{40}\z' -or
        -not [string]::Equals($providerRef.Commit, $Observation.Commit, [System.StringComparison]::OrdinalIgnoreCase)) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AuthoritativeProviderRefObservationMalformed' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    if ($Observation.ObservedAtUtc -isnot [datetimeoffset]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ObservationTimeMalformed' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    $age = $NowUtc.ToUniversalTime() - $Observation.ObservedAtUtc.ToUniversalTime()
    if ($age -lt [timespan]::Zero -or $age -gt $MaximumAge) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AuthoritativeObservationStale' -Properties @{ SelectedCommit = $null; Observation = $Observation; Age = $age; MaximumAge = $MaximumAge }
    }
    if ($Observation.FullReference -cne $ExpectedFullReference) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ObservedBaseReferenceMismatch' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    if ($Observation.Commit -cnotmatch '\A[0-9A-Fa-f]{40}\z') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ObservedCommitMalformed' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    $currentRemote = Get-ForjaGitRemoteIdentity -RepositoryPath $commit.Repository.RepositoryRoot -RemoteName $ExpectedRemoteName
    if ($currentRemote.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $currentRemote.Outcome -Reason 'CurrentRemoteIdentityUnavailable' -Properties @{ SelectedCommit = $null; CurrentRemote = $currentRemote }
    }
    $currentProvider = Get-ForjaGitHubProviderIdentity -RemoteIdentity $currentRemote -ExpectedProviderId $ExpectedProviderId -WorkingDirectory $currentRemote.Repository.RepositoryRoot
    if ($currentProvider.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $currentProvider.Outcome -Reason 'CurrentProviderIdentityUnavailableOrMismatched' -Properties @{ SelectedCommit = $null; CurrentRemote = $currentRemote; CurrentProvider = $currentProvider }
    }
    $currentProviderRef = Get-ForjaGitHubRefObservation -ProviderIdentity $currentProvider -FullReference $ExpectedFullReference -WorkingDirectory $currentRemote.Repository.RepositoryRoot
    if ($currentProviderRef.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $currentProviderRef.Outcome -Reason 'CurrentProviderRefObservationUnavailable' -Properties @{ SelectedCommit = $null; CurrentProviderRef = $currentProviderRef }
    }
    $subjectMismatches = @()
    if ($Observation.LocalRepositoryRoot -cne $commit.Repository.RepositoryRoot) { $subjectMismatches += 'LocalRepositoryRoot' }
    if ($Observation.GitCommonDirectory -cne $commit.Repository.GitCommonDirectory) { $subjectMismatches += 'GitCommonDirectory' }
    if ($Observation.ObjectFormat -cne $commit.Repository.ObjectFormat) { $subjectMismatches += 'ObjectFormat' }
    if ($Observation.RemoteName -cne $ExpectedRemoteName -or $currentRemote.RemoteName -cne $ExpectedRemoteName) { $subjectMismatches += 'RemoteName' }
    if ($Observation.RemoteFetchUrl -cne $currentRemote.Fetch.Url -or $Observation.RemotePushUrl -cne $currentRemote.Push.Url) { $subjectMismatches += 'EffectiveRemoteUrl' }
    if ($Observation.ProviderHost -cne $ExpectedProviderHost -or $currentRemote.Host -cne $ExpectedProviderHost) { $subjectMismatches += 'ProviderHost' }
    if (-not [string]::Equals($Observation.ProviderNameWithOwner, $ExpectedProviderNameWithOwner, [System.StringComparison]::OrdinalIgnoreCase) -or
        -not [string]::Equals($currentRemote.NameWithOwner, $ExpectedProviderNameWithOwner, [System.StringComparison]::OrdinalIgnoreCase)) { $subjectMismatches += 'ProviderNameWithOwner' }
    if ($Observation.ProviderId -cne $ExpectedProviderId) { $subjectMismatches += 'ProviderId' }
    if ($currentProvider.ProviderId -cne $Observation.ProviderId) { $subjectMismatches += 'ProviderIdAtConsumption' }
    if ($subjectMismatches.Count -gt 0) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'AuthoritativeObservationSubjectMismatch' -Properties @{ SelectedCommit = $null; Mismatches = $subjectMismatches; Observation = $Observation; CurrentRemote = $currentRemote }
    }
    if (-not [string]::Equals($Observation.Commit, $commit.Commit, [System.StringComparison]::OrdinalIgnoreCase)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ObservedBaseCommitMismatch' -Properties @{ SelectedCommit = $null; Observation = $Observation; ExpectedCommit = $commit.Commit }
    }
    if ($currentProviderRef.FullReference -cne $ExpectedFullReference -or -not [string]::Equals($currentProviderRef.Commit, $Observation.Commit, [System.StringComparison]::OrdinalIgnoreCase)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ProviderRefObservationMismatch' -Properties @{ SelectedCommit = $null; Observation = $Observation; CurrentProviderRef = $currentProviderRef }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'CurrentAuthoritativeCommitSelected' -Properties @{
        SelectedCommit         = $commit.Commit
        ExpectedFullReference  = $ExpectedFullReference
        SelectionMode          = 'CurrentAuthoritative'
        ProvesCurrentReference = $true
        Observation            = $Observation
        CommitObservation      = $commit
    }
}

function ConvertFrom-ForjaWorktreePorcelain {
    param([Parameter(Mandatory)][string]$Output)

    $records = [System.Collections.Generic.List[object]]::new()
    $current = $null
    $knownNames = @('worktree', 'HEAD', 'branch', 'detached', 'locked', 'prunable', 'bare')
    foreach ($token in ($Output -split "`0", [System.StringSplitOptions]::None)) {
        if ([string]::IsNullOrEmpty($token)) {
            if ($null -ne $current) {
                $records.Add([pscustomobject]$current)
                $current = $null
            }
            continue
        }
        $separator = $token.IndexOf(' ')
        if ($separator -lt 0) {
            $name = $token
            $value = ''
        }
        else {
            $name = $token.Substring(0, $separator)
            $value = $token.Substring($separator + 1)
        }
        if ($name -eq 'worktree') {
            if ($null -ne $current) {
                $current.ParseErrors.Add('RecordDidNotTerminate')
                $records.Add([pscustomobject]$current)
            }
            $current = [ordered]@{
                Path          = $value
                Head          = $null
                Branch        = $null
                Detached      = $false
                Bare          = $false
                Locked        = $false
                LockedReason  = $null
                Prunable      = $false
                PrunableReason = $null
                UnknownFields = [System.Collections.Generic.List[object]]::new()
                ParseErrors   = [System.Collections.Generic.List[string]]::new()
                SeenFields    = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            }
            continue
        }
        if ($null -eq $current) {
            $current = [ordered]@{
                Path = $null; Head = $null; Branch = $null; Detached = $false; Bare = $false; Locked = $false; LockedReason = $null; Prunable = $false; PrunableReason = $null
                UnknownFields = [System.Collections.Generic.List[object]]::new(); ParseErrors = [System.Collections.Generic.List[string]]::new(); SeenFields = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            }
            $current.ParseErrors.Add('RecordDidNotStartWithWorktree')
        }
        if ($knownNames -contains $name -and -not $current.SeenFields.Add($name)) {
            $current.ParseErrors.Add("DuplicateStructuralField:$name")
        }
        switch ($name) {
            'HEAD' {
                if ($null -ne $current.Head) { $current.ParseErrors.Add('DuplicateHEAD') }
                else { $current.Head = $value }
            }
            'branch' {
                if ($null -ne $current.Branch) { $current.ParseErrors.Add('DuplicateBranch') }
                else { $current.Branch = $value }
            }
            'detached' { $current.Detached = $true }
            'bare' { $current.Bare = $true }
            'locked' { $current.Locked = $true; $current.LockedReason = $value }
            'prunable' { $current.Prunable = $true; $current.PrunableReason = $value }
            default { $current.UnknownFields.Add([pscustomobject]@{ Name = $name; Value = $value }) }
        }
    }
    if ($null -ne $current) {
        $records.Add([pscustomobject]$current)
    }
    return @($records)
}

function Get-ForjaIndexFlagObservation {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepositoryPath)

    $invocation = Invoke-ForjaGit -RepositoryPath $RepositoryPath -Arguments @('ls-files', '-v', '-z', '--cached')
    if ($invocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'IndexFlagObservationUnavailable' -Properties @{ Invocation = $invocation; Flags = @() }
    }
    if ($invocation.StandardOutput -isnot [string]) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedIndexFlagObservation' -Properties @{ Invocation = $invocation; Flags = @() }
    }
    if ($invocation.StandardOutput.Length -eq 0) {
        return New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'IndexFlagsObserved' -Properties @{ Invocation = $invocation; Flags = @() }
    }
    if (-not $invocation.StandardOutput.EndsWith("`0", [System.StringComparison]::Ordinal)) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedIndexFlagObservation' -Properties @{ Invocation = $invocation; Flags = @() }
    }
    $flags = [System.Collections.Generic.List[object]]::new()
    $entriesOutput = $invocation.StandardOutput.Substring(0, $invocation.StandardOutput.Length - 1)
    foreach ($entry in ($entriesOutput -split "`0")) {
        if ($entry.Length -lt 3 -or $entry[1] -cne ' ') {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedIndexFlagObservation' -Properties @{ Invocation = $invocation; Flags = @() }
        }
        $flag = [string]$entry[0]
        if (@('H', 'h', 'S', 's', 'M', 'm', 'R', 'r', 'C', 'c', 'K', 'k') -notcontains $flag -or [string]::IsNullOrEmpty($entry.Substring(2))) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedIndexFlagObservation' -Properties @{ Invocation = $invocation; Flags = @() }
        }
        if ($flag -ceq 'S' -or $flag -ceq 's' -or $flag -ceq 'h') {
            $flags.Add([pscustomobject]@{ Flag = $flag; Path = $entry.Substring(2) })
        }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'IndexFlagsObserved' -Properties @{ Invocation = $invocation; Flags = @($flags) }
}

function Get-ForjaWorktreeRegistrations {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepositoryPath)

    $repository = Get-ForjaRepositoryIdentity -RepositoryPath $RepositoryPath
    if ($repository.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'RepositoryIdentityUnavailable' -Properties @{ Repository = $repository; Records = @() }
    }
    $invocation = Invoke-ForjaGit -RepositoryPath $repository.RepositoryRoot -Arguments @('worktree', 'list', '--porcelain', '-z')
    if ($invocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreeRegistrationUnavailable' -Properties @{ Repository = $repository; Records = @(); Invocation = $invocation }
    }
    if ([string]::IsNullOrEmpty($invocation.StandardOutput) -or -not $invocation.StandardOutput.EndsWith("`0`0", [System.StringComparison]::Ordinal)) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedWorktreeRecordFraming' -Properties @{ Repository = $repository; Records = @(); Invocation = $invocation }
    }
    $records = @(ConvertFrom-ForjaWorktreePorcelain -Output $invocation.StandardOutput)
    if ($records.Count -eq 0) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'NoWorktreeRecords' -Properties @{ Repository = $repository; Records = @(); Invocation = $invocation }
    }
    $ambiguous = @($records | Where-Object {
        $_.ParseErrors.Count -gt 0 -or
        [string]::IsNullOrWhiteSpace($_.Path) -or
        ($_.Bare -and ($null -ne $_.Head -or $null -ne $_.Branch -or $_.Detached)) -or
        (-not $_.Bare -and ($null -eq $_.Head -or $_.Head -cnotmatch '\A[0-9a-f]{40}\z')) -or
        (-not $_.Bare -and (($_.Detached -and $null -ne $_.Branch) -or (-not $_.Detached -and $null -eq $_.Branch))) -or
        ($null -ne $_.Branch -and $_.Branch -cnotmatch '\Arefs/heads/.+\z') -or
        ($_.Locked -and $_.Prunable)
    })
    if ($ambiguous.Count -gt 0) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AmbiguousWorktreeRecords' -Properties @{ Repository = $repository; Records = $records; Invocation = $invocation }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'WorktreeRegistrationsObserved' -Properties @{ Repository = $repository; Records = $records; Invocation = $invocation; ObservationTimeUtc = $invocation.ObservationTimeUtc }
}

function Get-ForjaWorktreeIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$ExpectedPath,
        [string]$ExpectedBranch,
        [string]$ExpectedCommit,
        [string]$ExpectedGitCommonDirectory
    )

    $registrations = Get-ForjaWorktreeRegistrations -RepositoryPath $RepositoryPath
    if ($registrations.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason $registrations.Reason -Properties @{ IdentityMatches = $false; Registrations = $registrations }
    }
    $expectedPathObservation = Resolve-ForjaPathObservation -Path $ExpectedPath
    if ($expectedPathObservation.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome $expectedPathObservation.Outcome -Reason 'ExpectedWorktreePathUnavailable' -Properties @{ IdentityMatches = $false; PathObservation = $expectedPathObservation }
    }
    $comparison = Get-ForjaPathComparison
    $matches = @($registrations.Records | Where-Object {
        try { [string]::Equals([System.IO.Path]::GetFullPath($_.Path).TrimEnd('\', '/'), $expectedPathObservation.CanonicalPath.TrimEnd('\', '/'), $comparison) }
        catch { $false }
    })
    if ($matches.Count -eq 0) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'WorktreeNotRegisteredAtExpectedPath' -Properties @{ IdentityMatches = $false; Registrations = $registrations; PathObservation = $expectedPathObservation }
    }
    if ($matches.Count -ne 1) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AmbiguousWorktreePathRegistration' -Properties @{ IdentityMatches = $false; Registrations = $registrations; PathObservation = $expectedPathObservation }
    }
    $record = $matches[0]
    if ($record.UnknownFields.Count -gt 0) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnknownWorktreeRecordFields' -Properties @{ IdentityMatches = $false; Record = $record; Registrations = $registrations }
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedBranch)) {
        $branchValidation = Test-ForjaGitReferenceName -RepositoryPath $RepositoryPath -Name $ExpectedBranch -Kind FullRef -Namespace Heads
        if (-not $branchValidation.IsValid) {
            return New-ForjaIdentityResult -Outcome $branchValidation.Outcome -Reason 'InvalidExpectedBranch' -Properties @{ IdentityMatches = $false; Record = $record; BranchValidation = $branchValidation }
        }
        if ($record.Detached -or $record.Branch -cne $ExpectedBranch) {
            return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'WorktreeBranchMismatch' -Properties @{ IdentityMatches = $false; Record = $record; ExpectedBranch = $ExpectedBranch }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedCommit)) {
        if ($ExpectedCommit -cnotmatch '\A[0-9A-Fa-f]{40}\z' -or -not [string]::Equals($record.Head, $ExpectedCommit, [System.StringComparison]::OrdinalIgnoreCase)) {
            return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'WorktreeCommitMismatch' -Properties @{ IdentityMatches = $false; Record = $record; ExpectedCommit = $ExpectedCommit }
        }
    }

    $expectedCommon = if ([string]::IsNullOrWhiteSpace($ExpectedGitCommonDirectory)) { $registrations.Repository.GitCommonDirectory } else { [System.IO.Path]::GetFullPath($ExpectedGitCommonDirectory) }
    if (-not [string]::Equals($registrations.Repository.GitCommonDirectory.TrimEnd('\', '/'), $expectedCommon.TrimEnd('\', '/'), $comparison)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'WorktreeCommonDirectoryMismatch' -Properties @{ IdentityMatches = $false; Record = $record; ExpectedGitCommonDirectory = $expectedCommon }
    }
    if ($record.Prunable) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreePrunable' -Properties @{ IdentityMatches = $true; Record = $record; Registrations = $registrations }
    }

    $worktreeRepository = Get-ForjaRepositoryIdentity -RepositoryPath $expectedPathObservation.CanonicalPath
    if ($worktreeRepository.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreeRepositoryIdentityUnavailable' -Properties @{ IdentityMatches = $false; Record = $record; WorktreeRepository = $worktreeRepository }
    }
    if ($worktreeRepository.IsBare -or $worktreeRepository.RepositoryRoot -cne $expectedPathObservation.CanonicalPath) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ActualWorktreeRootMismatch' -Properties @{ IdentityMatches = $false; Record = $record; WorktreeRepository = $worktreeRepository; ExpectedPath = $expectedPathObservation.CanonicalPath }
    }
    if (-not [string]::Equals($worktreeRepository.GitCommonDirectory.TrimEnd('\', '/'), $expectedCommon.TrimEnd('\', '/'), $comparison)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'WorktreeCommonDirectoryMismatch' -Properties @{ IdentityMatches = $false; Record = $record; WorktreeRepository = $worktreeRepository; ExpectedGitCommonDirectory = $expectedCommon }
    }
    if ([string]::IsNullOrWhiteSpace($worktreeRepository.WorktreeGitDirectory)) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreeSpecificGitDirectoryUnavailable' -Properties @{ IdentityMatches = $false; Record = $record; WorktreeRepository = $worktreeRepository }
    }

    $symbolic = Invoke-ForjaGit -RepositoryPath $expectedPathObservation.CanonicalPath -Arguments @('symbolic-ref', '--quiet', 'HEAD')
    $actualDetached = $false
    $actualBranch = $null
    if ($symbolic.Status -eq 'Succeeded') {
        $actualBranch = Get-ForjaSingleOutputLine -Invocation $symbolic -PreserveWhitespace
        if ($null -eq $actualBranch -or $actualBranch -cnotmatch '\Arefs/heads/.+\z') {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ActualWorktreeBranchMalformed' -Properties @{ IdentityMatches = $false; Record = $record; Invocation = $symbolic }
        }
    }
    elseif ($symbolic.Status -eq 'ExitedNonZero' -and $symbolic.ExitCode -eq 1) {
        $actualDetached = $true
    }
    else {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ActualWorktreeBranchUnavailable' -Properties @{ IdentityMatches = $false; Record = $record; Invocation = $symbolic }
    }
    $actualHeadInvocation = Invoke-ForjaGit -RepositoryPath $expectedPathObservation.CanonicalPath -Arguments @('rev-parse', '--verify', '--quiet', 'HEAD^{commit}')
    $actualHead = if ($actualHeadInvocation.Status -eq 'Succeeded') { Get-ForjaSingleOutputLine -Invocation $actualHeadInvocation } else { $null }
    if ($null -eq $actualHead -or $actualHead -cnotmatch '\A[0-9a-f]{40}\z') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ActualWorktreeHeadUnavailableOrMalformed' -Properties @{ IdentityMatches = $false; Record = $record; Invocation = $actualHeadInvocation }
    }
    if ($record.Detached -ne $actualDetached -or $record.Branch -cne $actualBranch -or $record.Head -cne $actualHead) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'RegisteredAndActualWorktreeIdentityMismatch' -Properties @{ IdentityMatches = $false; Record = $record; ActualBranch = $actualBranch; ActualDetached = $actualDetached; ActualHead = $actualHead }
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedBranch) -and $actualBranch -cne $ExpectedBranch) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ActualWorktreeBranchMismatch' -Properties @{ IdentityMatches = $false; Record = $record; ActualBranch = $actualBranch; ExpectedBranch = $ExpectedBranch }
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedCommit) -and $actualHead -cne $ExpectedCommit.ToLowerInvariant()) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ActualWorktreeCommitMismatch' -Properties @{ IdentityMatches = $false; Record = $record; ActualHead = $actualHead; ExpectedCommit = $ExpectedCommit }
    }
    if ($record.Locked) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreeLocked' -Properties @{ IdentityMatches = $true; Record = $record; Registrations = $registrations; WorktreeRepository = $worktreeRepository }
    }

    $status = Invoke-ForjaGit -RepositoryPath $expectedPathObservation.CanonicalPath -Arguments @('status', '--porcelain=v1', '-z', '--untracked-files=all')
    $ignored = Invoke-ForjaGit -RepositoryPath $expectedPathObservation.CanonicalPath -Arguments @('ls-files', '--others', '--ignored', '--exclude-standard', '-z')
    $indexFlags = Get-ForjaIndexFlagObservation -RepositoryPath $expectedPathObservation.CanonicalPath
    if ($status.Status -ne 'Succeeded' -or $ignored.Status -ne 'Succeeded' -or $indexFlags.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreeFileStateUnavailable' -Properties @{ IdentityMatches = $true; Record = $record; StatusInvocation = $status; IgnoredInvocation = $ignored }
    }
    $entries = @($status.StandardOutput -split "`0" | Where-Object { -not [string]::IsNullOrEmpty($_) })
    $tracked = @($entries | Where-Object { -not $_.StartsWith('??') })
    $untracked = @($entries | Where-Object { $_.StartsWith('??') })
    $ignoredEntries = @($ignored.StandardOutput -split "`0" | Where-Object { -not [string]::IsNullOrEmpty($_) })

    $registrationRecheck = Get-ForjaWorktreeRegistrations -RepositoryPath $registrations.Repository.RepositoryRoot
    if ($registrationRecheck.Outcome -ne 'SUCCEEDED_VERIFIED') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreeRegistrationRecheckUnavailable' -Properties @{ IdentityMatches = $false; InitialRecord = $record; RegistrationRecheck = $registrationRecheck }
    }
    $recheckedMatches = @($registrationRecheck.Records | Where-Object {
        try { [string]::Equals([System.IO.Path]::GetFullPath($_.Path).TrimEnd('\', '/'), $expectedPathObservation.CanonicalPath.TrimEnd('\', '/'), $comparison) } catch { $false }
    })
    if ($recheckedMatches.Count -ne 1) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'WorktreeRegistrationChangedDuringObservation' -Properties @{ IdentityMatches = $false; InitialRecord = $record; RegistrationRecheck = $registrationRecheck }
    }
    $rechecked = $recheckedMatches[0]
    if ($rechecked.ParseErrors.Count -gt 0 -or $rechecked.UnknownFields.Count -gt 0) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedWorktreeRegistrationDuringObservation' -Properties @{ IdentityMatches = $false; InitialRecord = $record; RecheckedRecord = $rechecked }
    }
    if ($rechecked.Head -cne $record.Head -or $rechecked.Branch -cne $record.Branch -or $rechecked.Detached -ne $record.Detached -or $rechecked.Locked -ne $record.Locked -or $rechecked.Prunable -ne $record.Prunable) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'WorktreeRegistrationChangedDuringObservation' -Properties @{ IdentityMatches = $false; InitialRecord = $record; RecheckedRecord = $rechecked }
    }

    $isSafeFileObservation = ($tracked.Count -eq 0 -and $untracked.Count -eq 0 -and $ignoredEntries.Count -eq 0 -and $indexFlags.Flags.Count -eq 0)
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'WorktreeIdentityObserved' -Properties @{
        Disclosure            = 'LocalSensitive'
        IdentityMatches       = $true
        Record                = $record
        Repository            = $registrations.Repository
        WorktreeRepository    = $worktreeRepository
        ActualBranch          = $actualBranch
        ActualDetached        = $actualDetached
        ActualHead            = $actualHead
        TrackedChanges        = $tracked
        UntrackedFiles        = $untracked
        IgnoredFiles          = $ignoredEntries
        IndexFlags            = @($indexFlags.Flags)
        IsCleanTracked        = ($tracked.Count -eq 0)
        HasUntrackedFiles     = ($untracked.Count -gt 0)
        HasIgnoredFiles       = ($ignoredEntries.Count -gt 0)
        FileSafety            = if ($isSafeFileObservation) { 'CleanIncludingIgnored' } elseif ($indexFlags.Flags.Count -gt 0) { 'BlockedByIndexState' } else { 'BlockedByFileState' }
        IsSafeFileObservation = $isSafeFileObservation
        ObservationTimeUtc    = [datetimeoffset]::UtcNow
    }
}

function Invoke-ForjaPinnedPublicationPush {
    param(
        [Parameter(Mandatory)][string]$GitCommonDirectory,
        [Parameter(Mandatory)][string]$VerifiedPushUrl,
        [Parameter(Mandatory)][string]$Lease,
        [Parameter(Mandatory)][string]$CandidateCommit,
        [Parameter(Mandatory)][string]$FullReference
    )

    $notStarted = [pscustomobject]@{ Status = 'NotStarted'; ProcessStarted = $false }
    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
    $root = Join-Path $tempRoot ('forja-publication-push-' + [guid]::NewGuid().ToString('N'))
    $bare = Join-Path $root 'repository.git'
    $template = Join-Path $root 'template'
    $globalConfig = Join-Path $root 'global.config'
    $pushResult = $notStarted
    $cleanupStatus = 'Succeeded'
    $cleanupDiagnostic = $null
    try {
        if (-not (Test-Path -LiteralPath (Join-Path $GitCommonDirectory 'objects') -PathType Container)) { throw 'GitObjectsUnavailable' }
        [void](New-Item -ItemType Directory -Path $root,$template -ErrorAction Stop)
        [System.IO.File]::WriteAllText($globalConfig, '')
        $isolatedEnvironment = @{ GIT_CONFIG_GLOBAL = $globalConfig; GIT_CONFIG_NOSYSTEM = '1'; GIT_TEMPLATE_DIR = $template }
        $init = Invoke-ForjaNativeProcess -FilePath 'git' -Arguments @('init','--bare',"--template=$template",$bare) -WorkingDirectory $root -EnvironmentToRemove $script:GitEnvironmentOverrides -EnvironmentToSet $isolatedEnvironment
        if ($init.Status -ne 'Succeeded') { throw 'IsolatedGitInitFailed' }
        $objects = [System.IO.Path]::GetFullPath((Join-Path $GitCommonDirectory 'objects')).Replace('\','/')
        [System.IO.File]::WriteAllText((Join-Path $bare 'objects/info/alternates'), $objects + "`n")
        $pushArguments = @("--git-dir=$bare", '--no-replace-objects', '-c', 'push.default=nothing')
        if ($VerifiedPushUrl.StartsWith('https://github.com/', [System.StringComparison]::OrdinalIgnoreCase)) {
            if ($null -eq (Resolve-ForjaNativeExecutable -Name 'gh')) { throw 'GitHubCliUnavailable' }
            $pushArguments += @('-c', 'credential.helper=!gh auth git-credential', '-c', 'http.followRedirects=false')
        }
        $pushArguments += @('push', '--porcelain', '--no-follow-tags', '--no-verify', $Lease, '--', $VerifiedPushUrl, "${CandidateCommit}:${FullReference}")
        $pushResult = Invoke-ForjaNativeProcess -FilePath 'git' -Arguments $pushArguments -WorkingDirectory $root -EnvironmentToRemove ($script:GitEnvironmentOverrides + $script:ProviderEnvironmentOverrides) -EnvironmentToSet $isolatedEnvironment
    }
    catch { $cleanupDiagnostic = $_.Exception.Message }
    finally {
        $resolvedRoot = [System.IO.Path]::GetFullPath($root)
        if ($resolvedRoot.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
            (Split-Path -Leaf $resolvedRoot) -match '\Aforja-publication-push-[0-9a-f]{32}\z' -and
            (Test-Path -LiteralPath $resolvedRoot)) {
            try {
                $attributes = [System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System
                Get-ChildItem -LiteralPath $resolvedRoot -Recurse -Force | ForEach-Object { $_.Attributes = $_.Attributes -band (-bnot $attributes) }
                Remove-Item -LiteralPath $resolvedRoot -Recurse -ErrorAction Stop
                if (Test-Path -LiteralPath $resolvedRoot) { throw 'TemporaryContextStillPresent' }
            }
            catch { $cleanupStatus = 'Failed'; $cleanupDiagnostic = $_.Exception.Message }
        }
    }
    [pscustomobject]@{
        Status = $pushResult.Status; ProcessStarted = $pushResult.ProcessStarted
        PushResult = $pushResult; CleanupStatus = $cleanupStatus
        ResidualContext = if ($cleanupStatus -eq 'Failed') { $resolvedRoot } else { $null }
        CleanupDiagnostic = $cleanupDiagnostic; Disclosure = 'LocalSensitive'
    }
}

function Invoke-ForjaConditionalPublicationRef {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string]$RemoteName,
        [Parameter(Mandatory)][string]$ProviderNameWithOwner,
        [Parameter(Mandatory)][string]$FullReference,
        [Parameter(Mandatory)][string]$CandidateCommit,
        [AllowEmptyString()][string]$ExpectedPreviousCommit = ''
    )

    $failure = { param($reason, $outcome = 'BLOCKED') [pscustomobject]@{ Outcome = $outcome; Reason = $reason; Status = 'NotStarted'; Invocation = $null } }
    if ($CandidateCommit -cnotmatch '\A[0-9a-f]{40}\z' -or
        ($ExpectedPreviousCommit.Length -gt 0 -and $ExpectedPreviousCommit -cnotmatch '\A[0-9a-f]{40}\z')) {
        return & $failure 'MalformedCommit' 'REFUSED'
    }
    $ref = Test-ForjaGitReferenceName -RepositoryPath $RepositoryPath -Name $FullReference -Kind FullRef -Namespace Heads
    if (-not $ref.IsValid) { return & $failure 'InvalidPublicationReference' $ref.Outcome }
    $remote = Get-ForjaGitRemoteIdentity -RepositoryPath $RepositoryPath -RemoteName $RemoteName
    if ($remote.Outcome -ne 'SUCCEEDED_VERIFIED') { return & $failure 'EffectiveRemoteIdentityUnavailable' $remote.Outcome }
    if ($remote.NameWithOwner -cne $ProviderNameWithOwner -or $remote.Host -cne 'github.com') {
        return & $failure 'EffectiveRemoteIdentityMismatch' 'REFUSED'
    }
    $candidate = Get-ForjaGitCommitObservation -RepositoryPath $remote.Repository.RepositoryRoot -Commit $CandidateCommit
    if ($candidate.Outcome -ne 'SUCCEEDED_VERIFIED') { return & $failure 'CandidateCommitUnavailable' $candidate.Outcome }
    $shallow = Invoke-ForjaGit -RepositoryPath $remote.Repository.RepositoryRoot -Arguments @('rev-parse', '--is-shallow-repository')
    if ($shallow.Status -ne 'Succeeded' -or (Get-ForjaSingleOutputLine $shallow) -cne 'false' -or
        (Test-Path -LiteralPath (Join-Path $remote.Repository.GitCommonDirectory 'info/grafts'))) {
        return & $failure 'AncestryIncompleteOrUnavailable'
    }
    if ($ExpectedPreviousCommit.Length -gt 0) {
        if ($ExpectedPreviousCommit -ceq $CandidateCommit) { return & $failure 'UpdateIsNotStrict' 'REFUSED' }
        $previous = Get-ForjaGitCommitObservation -RepositoryPath $remote.Repository.RepositoryRoot -Commit $ExpectedPreviousCommit
        if ($previous.Outcome -ne 'SUCCEEDED_VERIFIED') { return & $failure 'PreviousCommitUnavailable' $previous.Outcome }
        $ancestry = Invoke-ForjaGit -RepositoryPath $remote.Repository.RepositoryRoot -Arguments @('merge-base', '--is-ancestor', $ExpectedPreviousCommit, $CandidateCommit)
        if ($ancestry.Status -eq 'ExitedNonZero' -and $ancestry.ExitCode -eq 1) { return & $failure 'CandidateNotStrictlyForward' 'REFUSED' }
        if ($ancestry.Status -ne 'Succeeded') { return & $failure 'AncestryUnavailable' }
    }
    $mirror = Invoke-ForjaGit -RepositoryPath $remote.Repository.RepositoryRoot -Arguments @('config', '--bool', '--get', "remote.$RemoteName.mirror")
    if ($mirror.Status -eq 'Succeeded' -and (Get-ForjaSingleOutputLine $mirror) -cne 'false') { return & $failure 'MirrorPushConfiguration' 'REFUSED' }
    if ($mirror.Status -ne 'Succeeded' -and -not ($mirror.Status -eq 'ExitedNonZero' -and $mirror.ExitCode -eq 1)) { return & $failure 'PushConfigurationUnavailable' }
    $lease = "--force-with-lease=${FullReference}:$ExpectedPreviousCommit"
    $push = Invoke-ForjaPinnedPublicationPush -GitCommonDirectory $remote.Repository.GitCommonDirectory -VerifiedPushUrl $remote.Push.Url -Lease $lease -CandidateCommit $CandidateCommit -FullReference $FullReference
    if (-not $push.ProcessStarted -and $push.CleanupStatus -eq 'Succeeded') { return & $failure 'IsolatedPushUnavailable' }
    if ($push.CleanupStatus -ne 'Succeeded') {
        return [pscustomobject]@{ Outcome = $(if ($push.Status -eq 'Succeeded') { 'PARTIAL' } else { 'UNKNOWN' }); Reason = 'TemporaryPushContextCleanupFailed'; Status = $push.Status; Invocation = $push; CleanupStatus = $push.CleanupStatus; ResidualContext = $push.ResidualContext; Disclosure = 'LocalSensitive' }
    }
    if ($push.Status -ne 'Succeeded') {
        return [pscustomobject]@{ Outcome = 'UNKNOWN'; Reason = 'ConditionalPushNotVerified'; Status = 'Unknown'; Invocation = $push }
    }
    [pscustomobject]@{ Outcome = 'UNKNOWN'; Reason = 'ConditionalPushAcceptedAwaitingPostcondition'; Status = 'Succeeded'; Invocation = $push }
}

Export-ModuleMember -Function @(
    'Resolve-ForjaPathObservation',
    'Test-ForjaPathContainment',
    'Get-ForjaRepositoryIdentity',
    'Test-ForjaGitReferenceName',
    'Get-ForjaGitReferenceObservation',
    'Get-ForjaGitCommitObservation',
    'ConvertTo-ForjaGitHubRemoteIdentity',
    'Get-ForjaGitRemoteIdentity',
    'Get-ForjaGitHubProviderIdentity',
    'Get-ForjaRemoteBaseObservation',
    'Select-ForjaVerifiedBase',
    'Get-ForjaWorktreeRegistrations',
    'Get-ForjaWorktreeIdentity'
)
