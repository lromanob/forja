Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:ConsumedAuthorizationIds = [System.Collections.Concurrent.ConcurrentDictionary[guid, byte]]::new()

function New-ForjaAuthorizationResult {
    param(
        [Parameter(Mandatory)][bool]$Permitted,
        [AllowNull()][string]$Outcome,
        [Parameter(Mandatory)][string]$Reason,
        [AllowNull()]$AuthorizationId,
        [AllowNull()]$ExpiresAtUtc
    )

    [pscustomobject]@{
        Permitted       = $Permitted
        Outcome         = $Outcome
        Reason          = $Reason
        AuthorizationId = $AuthorizationId
        ExpiresAtUtc    = $ExpiresAtUtc
    }
}

function Test-ForjaSha256String {
    param($Value)

    return ($Value -is [string] -and [regex]::IsMatch($Value, '\A[0-9a-f]{64}\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))
}

function Test-ForjaAuthorizationCore {
    param(
        $Authorization,
        [Parameter(Mandatory)]$Plan,
        [Parameter(Mandatory)][datetimeoffset]$NowUtc,
        [AllowNull()]$ExpectedAuthorizationId,
        [switch]$IgnoreConsumed
    )

    if ($null -eq $Authorization) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'BLOCKED' -Reason 'MissingAuthorization' -AuthorizationId $null -ExpiresAtUtc $null
    }
    if ($Authorization -isnot [pscustomobject]) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'MalformedAuthorization' -AuthorizationId $null -ExpiresAtUtc $null
    }

    $requiredProperties = @('Type', 'AuthorizationId', 'Action', 'Decision', 'PlanDigest', 'ConfigurationDigest', 'Grantor', 'GrantedAtUtc', 'ExpiresAtUtc', 'SingleUse')
    $actualProperties = @($Authorization.PSObject.Properties.Name)
    if ($actualProperties.Count -ne $requiredProperties.Count) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'AmbiguousAuthorizationShape' -AuthorizationId $null -ExpiresAtUtc $null
    }
    foreach ($property in $requiredProperties) {
        if ($actualProperties -cnotcontains $property) {
            return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'AmbiguousAuthorizationShape' -AuthorizationId $null -ExpiresAtUtc $null
        }
    }

    foreach ($property in @('Type', 'AuthorizationId', 'Action', 'Decision', 'PlanDigest', 'ConfigurationDigest', 'Grantor')) {
        if ($Authorization.$property -isnot [string]) {
            return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason "MalformedAuthorizationField:$property" -AuthorizationId $null -ExpiresAtUtc $null
        }
    }
    if ($Authorization.SingleUse -isnot [bool] -or $Authorization.SingleUse -ne $true) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'MalformedAuthorizationField:SingleUse' -AuthorizationId $null -ExpiresAtUtc $null
    }
    if ($Authorization.GrantedAtUtc -isnot [datetimeoffset] -or $Authorization.ExpiresAtUtc -isnot [datetimeoffset]) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'MalformedAuthorizationTime' -AuthorizationId $null -ExpiresAtUtc $null
    }
    if ($Authorization.Type -cne 'ForjaPlanAuthorization/v1' -or $Authorization.Action -cne 'ExecuteValidationPlan') {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'UnsupportedAuthorization' -AuthorizationId $null -ExpiresAtUtc $null
    }
    if ($Authorization.Decision -cne 'Approved' -and $Authorization.Decision -cne 'Denied') {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'AmbiguousDecision' -AuthorizationId $null -ExpiresAtUtc $null
    }
    if (-not (Test-ForjaSha256String -Value $Authorization.PlanDigest) -or -not (Test-ForjaSha256String -Value $Authorization.ConfigurationDigest)) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'MalformedAuthorizationDigest' -AuthorizationId $null -ExpiresAtUtc $null
    }
    if (-not (Test-ForjaSha256String -Value $Plan.PlanDigest) -or -not (Test-ForjaSha256String -Value $Plan.ConfigurationDigest)) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'BLOCKED' -Reason 'InvalidPlanIdentity' -AuthorizationId $null -ExpiresAtUtc $null
    }

    $authorizationId = [guid]::Empty
    if (-not [guid]::TryParse($Authorization.AuthorizationId, [ref]$authorizationId)) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'MalformedAuthorizationId' -AuthorizationId $null -ExpiresAtUtc $null
    }
    if ($null -ne $ExpectedAuthorizationId -and $authorizationId -ne [guid]$ExpectedAuthorizationId) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'AuthorizationIdentityChanged' -AuthorizationId $authorizationId -ExpiresAtUtc $Authorization.ExpiresAtUtc
    }
    if ([string]::IsNullOrWhiteSpace($Authorization.Grantor)) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'BLOCKED' -Reason 'UnknownGrantor' -AuthorizationId $authorizationId -ExpiresAtUtc $Authorization.ExpiresAtUtc
    }
    if ($Authorization.Decision -ceq 'Denied') {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'ExplicitDenial' -AuthorizationId $authorizationId -ExpiresAtUtc $Authorization.ExpiresAtUtc
    }

    $grantTime = $Authorization.GrantedAtUtc.ToUniversalTime()
    $expiryTime = $Authorization.ExpiresAtUtc.ToUniversalTime()
    $currentTime = $NowUtc.ToUniversalTime()
    if ($grantTime -gt $currentTime -or $expiryTime -le $grantTime) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'InvalidAuthorizationTime' -AuthorizationId $authorizationId -ExpiresAtUtc $expiryTime
    }
    if ($expiryTime -le $currentTime) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'BLOCKED' -Reason 'ExpiredAuthorization' -AuthorizationId $authorizationId -ExpiresAtUtc $expiryTime
    }
    if ($Authorization.ConfigurationDigest -cne $Plan.ConfigurationDigest -or $Authorization.PlanDigest -cne $Plan.PlanDigest) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'AuthorizationSubjectMismatch' -AuthorizationId $authorizationId -ExpiresAtUtc $expiryTime
    }
    if (-not $IgnoreConsumed -and $script:ConsumedAuthorizationIds.ContainsKey($authorizationId)) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'AuthorizationAlreadyConsumed' -AuthorizationId $authorizationId -ExpiresAtUtc $expiryTime
    }

    return New-ForjaAuthorizationResult -Permitted $true -Outcome $null -Reason 'Authorized' -AuthorizationId $authorizationId -ExpiresAtUtc $expiryTime
}

function New-ForjaPlanAuthorization {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('Approved', 'Denied')][string]$Decision,
        [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$PlanDigest,
        [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ConfigurationDigest,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Grantor,
        [datetimeoffset]$GrantedAtUtc = [datetimeoffset]::UtcNow,
        [datetimeoffset]$ExpiresAtUtc = ([datetimeoffset]::UtcNow.AddMinutes(15))
    )

    if ($ExpiresAtUtc -le $GrantedAtUtc) {
        throw [System.ArgumentException]::new('Authorization expiry must be after its grant time.')
    }
    [pscustomobject]@{
        Type                = 'ForjaPlanAuthorization/v1'
        AuthorizationId     = [guid]::NewGuid().ToString('D')
        Action              = 'ExecuteValidationPlan'
        Decision            = $Decision
        PlanDigest          = $PlanDigest
        ConfigurationDigest = $ConfigurationDigest
        Grantor             = $Grantor
        GrantedAtUtc        = $GrantedAtUtc.ToUniversalTime()
        ExpiresAtUtc        = $ExpiresAtUtc.ToUniversalTime()
        SingleUse           = $true
    }
}

function Test-ForjaPlanAuthorization {
    [CmdletBinding()]
    param(
        $Authorization,
        [Parameter(Mandatory)]$Plan,
        [datetimeoffset]$NowUtc = [datetimeoffset]::UtcNow
    )

    return Test-ForjaAuthorizationCore -Authorization $Authorization -Plan $Plan -NowUtc $NowUtc
}

function Use-ForjaPlanAuthorization {
    [CmdletBinding()]
    param(
        $Authorization,
        [Parameter(Mandatory)]$Plan,
        [datetimeoffset]$NowUtc = [datetimeoffset]::UtcNow
    )

    $result = Test-ForjaPlanAuthorization -Authorization $Authorization -Plan $Plan -NowUtc $NowUtc
    if (-not $result.Permitted) {
        return $result
    }
    if (-not $script:ConsumedAuthorizationIds.TryAdd($result.AuthorizationId, [byte]0)) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'AuthorizationAlreadyConsumed' -AuthorizationId $result.AuthorizationId -ExpiresAtUtc $result.ExpiresAtUtc
    }
    return New-ForjaAuthorizationResult -Permitted $true -Outcome $null -Reason 'AuthorizedAndConsumed' -AuthorizationId $result.AuthorizationId -ExpiresAtUtc $result.ExpiresAtUtc
}

function Test-ForjaActivePlanAuthorization {
    [CmdletBinding()]
    param(
        $Authorization,
        [Parameter(Mandatory)]$Plan,
        [Parameter(Mandatory)][guid]$ExpectedAuthorizationId,
        [datetimeoffset]$NowUtc = [datetimeoffset]::UtcNow
    )

    $result = Test-ForjaAuthorizationCore -Authorization $Authorization -Plan $Plan -NowUtc $NowUtc -ExpectedAuthorizationId $ExpectedAuthorizationId -IgnoreConsumed
    if (-not $result.Permitted) {
        return $result
    }
    if (-not $script:ConsumedAuthorizationIds.ContainsKey($ExpectedAuthorizationId)) {
        return New-ForjaAuthorizationResult -Permitted $false -Outcome 'REFUSED' -Reason 'AuthorizationNotConsumedByCurrentAttempt' -AuthorizationId $result.AuthorizationId -ExpiresAtUtc $result.ExpiresAtUtc
    }
    return New-ForjaAuthorizationResult -Permitted $true -Outcome $null -Reason 'ActiveAuthorization' -AuthorizationId $result.AuthorizationId -ExpiresAtUtc $result.ExpiresAtUtc
}

Export-ModuleMember -Function New-ForjaPlanAuthorization, Test-ForjaPlanAuthorization, Use-ForjaPlanAuthorization, Test-ForjaActivePlanAuthorization
