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
    'GIT_DISCOVERY_ACROSS_FILESYSTEM'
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
    param([Parameter(Mandatory)]$Invocation)

    $lines = @($Invocation.StandardOutput -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($lines.Count -ne 1) {
        return $null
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
        [string[]]$EnvironmentToRemove = @()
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

        $process = [System.Diagnostics.Process]::new()
        $process.StartInfo = $startInfo
        if (-not $process.Start()) {
            throw [System.InvalidOperationException]::new('The native process did not start.')
        }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        $exitCode = $process.ExitCode
        $process.Dispose()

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
        return [pscustomobject]@{
            Status             = 'StartFailed'
            ProcessStarted     = $false
            ExitCode           = $null
            StandardOutput     = ''
            StandardError      = ''
            Executable         = $resolvedExecutable
            WorkingDirectory   = $WorkingDirectory
            Arguments          = @($Arguments)
            ExceptionType      = $_.Exception.GetType().FullName
            ExceptionMessage   = $_.Exception.Message
            ObservationTimeUtc = [datetimeoffset]::UtcNow
        }
    }
}

function Invoke-ForjaGit {
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)][string[]]$Arguments
    )

    $resolvedPath = [System.IO.Path]::GetFullPath($RepositoryPath)
    Invoke-ForjaNativeProcess -FilePath 'git' -Arguments (@('-C', $resolvedPath) + $Arguments) -WorkingDirectory $resolvedPath -EnvironmentToRemove $script:GitEnvironmentOverrides
}

function Test-ForjaTraversalSegment {
    param([Parameter(Mandatory)][string]$Path)

    $segments = @($Path -split '[\\/]')
    return ($segments -contains '..')
}

function Get-ForjaPathComparison {
    if ($IsWindows) {
        return [System.StringComparison]::OrdinalIgnoreCase
    }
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
    if ($IsWindows -and ($Path.StartsWith('\\') -or $Path.StartsWith('//'))) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnsupportedNetworkOrDevicePath' -Properties @{ RequestedPath = $Path }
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
            $lexicalPath = [System.IO.Path]::GetFullPath((Join-Path $Anchor $Path))
        }
    }
    catch {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'InvalidPath' -Properties @{ RequestedPath = $Path; Detail = $_.Exception.Message }
    }

    $root = [System.IO.Path]::GetPathRoot($lexicalPath)
    $existing = Test-Path -LiteralPath $lexicalPath
    $cursor = $lexicalPath
    while (-not (Test-Path -LiteralPath $cursor)) {
        $parent = Split-Path -Parent $cursor
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $cursor) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'NoExistingAncestor' -Properties @{
                RequestedPath = $Path
                CanonicalPath = $lexicalPath
                PathRoot      = $root
                Exists        = $existing
            }
        }
        $cursor = $parent
    }

    $existingAncestor = [System.IO.Path]::GetFullPath($cursor)
    $probe = $existingAncestor
    $reparsePoints = [System.Collections.Generic.List[string]]::new()
    while (-not [string]::IsNullOrWhiteSpace($probe)) {
        $item = Get-Item -LiteralPath $probe -Force -ErrorAction Stop
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            $reparsePoints.Add($item.FullName)
        }
        $parent = Split-Path -Parent $probe
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $probe) {
            break
        }
        $probe = $parent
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
        ReparsePoints     = @()
        Comparison        = if ($IsWindows) { 'OrdinalIgnoreCase' } else { 'Ordinal' }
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
        $value = Get-ForjaSingleOutputLine -Invocation $invocation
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

    $validation = Test-ForjaGitReferenceName -RepositoryPath $RepositoryPath -Name $FullReference -Kind FullRef -Namespace $Namespace
    if (-not $validation.IsValid) {
        return New-ForjaIdentityResult -Outcome $validation.Outcome -Reason $validation.Reason -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Validation = $validation }
    }
    $existence = Invoke-ForjaGit -RepositoryPath $RepositoryPath -Arguments @('show-ref', '--verify', '--quiet', $FullReference)
    if ($existence.Status -eq 'ExitedNonZero' -and $existence.ExitCode -eq 1) {
        return New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ReferenceNotFound' -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Invocation = $existence }
    }
    if ($existence.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ReferenceExistenceCheckFailed' -Properties @{ Exists = $false; FullReference = $FullReference; Commit = $null; Invocation = $existence }
    }
    $invocation = Invoke-ForjaGit -RepositoryPath $RepositoryPath -Arguments @('show-ref', '--verify', '--hash', $FullReference)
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
    if ($type -cne 'commit') {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ObjectIsNotCommit' -Properties @{ Exists = $true; IsCommit = $false; ObjectType = $type; Commit = $normalizedCommit; Repository = $repository; Invocation = $invocation }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ExactCommitObserved' -Properties @{ Exists = $true; IsCommit = $true; ObjectType = 'commit'; Commit = $normalizedCommit; Repository = $repository; Invocation = $invocation; ObservationTimeUtc = $invocation.ObservationTimeUtc }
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

    if ($RemoteIdentity.Outcome -ne 'SUCCEEDED_VERIFIED' -or $RemoteIdentity.Host -cne 'github.com' -or [string]::IsNullOrWhiteSpace($RemoteIdentity.NameWithOwner)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnverifiedRemoteIdentity' -Properties @{ ProviderId = $null }
    }
    $endpoint = 'repos/' + $RemoteIdentity.NameWithOwner
    $invocation = Invoke-ForjaNativeProcess -FilePath 'gh' -Arguments @('api', '--hostname', 'github.com', '--method', 'GET', $endpoint) -WorkingDirectory ([System.IO.Path]::GetFullPath($WorkingDirectory)) -EnvironmentToRemove ($script:GitEnvironmentOverrides + $script:ProviderEnvironmentOverrides)
    if ($invocation.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ProviderObservationUnavailable' -Properties @{ ProviderId = $null; Invocation = $invocation; ExplicitTarget = $endpoint }
    }
    try {
        $response = $invocation.StandardOutput | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'MalformedProviderResponse' -Properties @{ ProviderId = $null; Invocation = $invocation; ExplicitTarget = $endpoint }
    }
    if ($null -eq $response.id -or [string]::IsNullOrWhiteSpace([string]$response.full_name)) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'IncompleteProviderResponse' -Properties @{ ProviderId = $null; ExplicitTarget = $endpoint }
    }
    if (-not [string]::Equals([string]$response.full_name, [string]$RemoteIdentity.NameWithOwner, [System.StringComparison]::OrdinalIgnoreCase)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ProviderCanonicalNameMismatch' -Properties @{ ProviderId = [string]$response.id; ProviderNameWithOwner = [string]$response.full_name; ExplicitTarget = $endpoint }
    }
    $providerId = [string]$response.id
    if (-not [string]::IsNullOrWhiteSpace($ExpectedProviderId) -and $providerId -cne $ExpectedProviderId) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ProviderImmutableIdentityMismatch' -Properties @{ ProviderId = $providerId; ExpectedProviderId = $ExpectedProviderId; ProviderNameWithOwner = [string]$response.full_name; ExplicitTarget = $endpoint }
    }
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'ProviderIdentityObserved' -Properties @{
        Disclosure             = 'LocalSensitive'
        Host                   = 'github.com'
        ProviderId             = $providerId
        ProviderNameWithOwner  = [string]$response.full_name
        IsFork                 = [bool]$response.fork
        ParentProviderId       = if ($null -ne $response.parent) { [string]$response.parent.id } else { $null }
        ExplicitTarget         = $endpoint
        ObservationSource      = 'GitHubApi'
        ObservationTimeUtc     = $invocation.ObservationTimeUtc
        Invocation             = $invocation
    }
}

function Get-ForjaRemoteBaseObservation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryPath,
        [Parameter(Mandatory)]$RemoteIdentity,
        [Parameter(Mandatory)][string]$FullReference
    )

    if ($RemoteIdentity.Outcome -ne 'SUCCEEDED_VERIFIED' -or $RemoteIdentity.Host -cne 'github.com' -or $null -eq $RemoteIdentity.Fetch -or [string]::IsNullOrWhiteSpace($RemoteIdentity.Fetch.Url)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'UnverifiedRemoteIdentity' -Properties @{
            Source = 'RemoteLsRemote'; Authoritative = $false; ObservedAtUtc = $null
            FullReference = $FullReference; Commit = $null; Unambiguous = $false
        }
    }
    $referenceValidation = Test-ForjaGitReferenceName -RepositoryPath $RepositoryPath -Name $FullReference -Kind FullRef
    if (-not $referenceValidation.IsValid) {
        return New-ForjaIdentityResult -Outcome $referenceValidation.Outcome -Reason 'InvalidRemoteBaseReference' -Properties @{
            Source = 'RemoteLsRemote'; Authoritative = $false; ObservedAtUtc = $null
            FullReference = $FullReference; Commit = $null; Unambiguous = $false
        }
    }

    $invocation = Invoke-ForjaGit -RepositoryPath $RepositoryPath -Arguments @('ls-remote', '--exit-code', '--refs', $RemoteIdentity.Fetch.Url, $FullReference)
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

    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'AuthoritativeRemoteBaseObserved' -Properties @{
        Disclosure        = 'LocalSensitive'
        Source            = 'RemoteLsRemote'
        Authoritative     = $true
        ObservedAtUtc     = $invocation.ObservationTimeUtc
        FullReference     = $FullReference
        Commit            = $Matches[1].ToLowerInvariant()
        Unambiguous       = $true
        RemoteName        = $RemoteIdentity.RemoteName
        RemoteIdentity    = $RemoteIdentity.NameWithOwner
        Invocation        = $invocation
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
    $requiredProperties = @('Source', 'Authoritative', 'ObservedAtUtc', 'FullReference', 'Commit', 'Unambiguous')
    foreach ($property in $requiredProperties) {
        if ($Observation.PSObject.Properties.Name -cnotcontains $property) {
            return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'AuthoritativeObservationMalformed' -Properties @{ SelectedCommit = $null }
        }
    }
    if ($Observation.Authoritative -isnot [bool] -or -not $Observation.Authoritative -or $Observation.Unambiguous -isnot [bool] -or -not $Observation.Unambiguous) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ObservationNotAuthoritativeOrAmbiguous' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    if ($Observation.Source -notin @('GitHubApi', 'RemoteLsRemote')) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'UnsupportedObservationSource' -Properties @{ SelectedCommit = $null; Observation = $Observation }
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
    if ([string]$Observation.Commit -cnotmatch '\A[0-9A-Fa-f]{40}\z') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'ObservedCommitMalformed' -Properties @{ SelectedCommit = $null; Observation = $Observation }
    }
    if (-not [string]::Equals([string]$Observation.Commit, $commit.Commit, [System.StringComparison]::OrdinalIgnoreCase)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'ObservedBaseCommitMismatch' -Properties @{ SelectedCommit = $null; Observation = $Observation; ExpectedCommit = $commit.Commit }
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
            }
            continue
        }
        if ($null -eq $current) {
            $current = [ordered]@{
                Path = $null; Head = $null; Branch = $null; Detached = $false; Bare = $false; Locked = $false; LockedReason = $null; Prunable = $false; PrunableReason = $null
                UnknownFields = [System.Collections.Generic.List[object]]::new(); ParseErrors = [System.Collections.Generic.List[string]]::new()
            }
            $current.ParseErrors.Add('RecordDidNotStartWithWorktree')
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
    $records = @(ConvertFrom-ForjaWorktreePorcelain -Output $invocation.StandardOutput)
    if ($records.Count -eq 0) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'NoWorktreeRecords' -Properties @{ Repository = $repository; Records = @(); Invocation = $invocation }
    }
    $ambiguous = @($records | Where-Object { $_.ParseErrors.Count -gt 0 -or [string]::IsNullOrWhiteSpace($_.Path) -or ($null -eq $_.Head -and -not $_.Bare) })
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
    if (-not [string]::Equals($worktreeRepository.GitCommonDirectory.TrimEnd('\', '/'), $expectedCommon.TrimEnd('\', '/'), $comparison)) {
        return New-ForjaIdentityResult -Outcome 'REFUSED' -Reason 'WorktreeCommonDirectoryMismatch' -Properties @{ IdentityMatches = $false; Record = $record; WorktreeRepository = $worktreeRepository; ExpectedGitCommonDirectory = $expectedCommon }
    }
    if ($record.Locked) {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreeLocked' -Properties @{ IdentityMatches = $true; Record = $record; Registrations = $registrations; WorktreeRepository = $worktreeRepository }
    }

    $status = Invoke-ForjaGit -RepositoryPath $expectedPathObservation.CanonicalPath -Arguments @('status', '--porcelain=v1', '-z', '--untracked-files=all')
    $ignored = Invoke-ForjaGit -RepositoryPath $expectedPathObservation.CanonicalPath -Arguments @('ls-files', '--others', '--ignored', '--exclude-standard', '-z')
    if ($status.Status -ne 'Succeeded' -or $ignored.Status -ne 'Succeeded') {
        return New-ForjaIdentityResult -Outcome 'BLOCKED' -Reason 'WorktreeFileStateUnavailable' -Properties @{ IdentityMatches = $true; Record = $record; StatusInvocation = $status; IgnoredInvocation = $ignored }
    }
    $entries = @($status.StandardOutput -split "`0" | Where-Object { -not [string]::IsNullOrEmpty($_) })
    $tracked = @($entries | Where-Object { -not $_.StartsWith('??') })
    $untracked = @($entries | Where-Object { $_.StartsWith('??') })
    $ignoredEntries = @($ignored.StandardOutput -split "`0" | Where-Object { -not [string]::IsNullOrEmpty($_) })

    $isSafeFileObservation = ($tracked.Count -eq 0 -and $untracked.Count -eq 0 -and $ignoredEntries.Count -eq 0)
    New-ForjaIdentityResult -Outcome 'SUCCEEDED_VERIFIED' -Reason 'WorktreeIdentityObserved' -Properties @{
        Disclosure            = 'LocalSensitive'
        IdentityMatches       = $true
        Record                = $record
        Repository            = $registrations.Repository
        WorktreeRepository    = $worktreeRepository
        TrackedChanges        = $tracked
        UntrackedFiles        = $untracked
        IgnoredFiles          = $ignoredEntries
        IsCleanTracked        = ($tracked.Count -eq 0)
        HasUntrackedFiles     = ($untracked.Count -gt 0)
        HasIgnoredFiles       = ($ignoredEntries.Count -gt 0)
        FileSafety            = if ($isSafeFileObservation) { 'CleanIncludingIgnored' } else { 'BlockedByFileState' }
        IsSafeFileObservation = $isSafeFileObservation
        ObservationTimeUtc    = [datetimeoffset]::UtcNow
    }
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
