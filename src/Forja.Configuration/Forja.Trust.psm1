Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:ConsumedAuthorizationIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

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

    if ($null -eq $Authorization) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'BLOCKED'; Reason = 'MissingAuthorization' }
    }
    $requiredProperties = @('Type', 'AuthorizationId', 'Action', 'Decision', 'PlanDigest', 'ConfigurationDigest', 'Grantor', 'GrantedAtUtc', 'ExpiresAtUtc', 'SingleUse')
    foreach ($property in $requiredProperties) {
        if ($Authorization.PSObject.Properties.Name -cnotcontains $property) {
            return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'AmbiguousAuthorization' }
        }
    }
    if ($Authorization.Type -cne 'ForjaPlanAuthorization/v1' -or $Authorization.Action -cne 'ExecuteValidationPlan' -or $Authorization.SingleUse -ne $true) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'UnsupportedAuthorization' }
    }
    $authorizationId = [string]$Authorization.AuthorizationId
    $parsedAuthorizationId = [guid]::Empty
    if (-not [guid]::TryParse($authorizationId, [ref]$parsedAuthorizationId)) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'UnsupportedAuthorization' }
    }
    if ($script:ConsumedAuthorizationIds.Contains($authorizationId)) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'AuthorizationAlreadyConsumed' }
    }
    if ([string]::IsNullOrWhiteSpace([string]$Authorization.Grantor)) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'BLOCKED'; Reason = 'UnknownGrantor' }
    }
    if ($Authorization.Decision -ceq 'Denied') {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'ExplicitDenial' }
    }
    if ($Authorization.Decision -cne 'Approved') {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'AmbiguousDecision' }
    }
    try {
        $grantTime = [datetimeoffset]$Authorization.GrantedAtUtc
        $expiryTime = [datetimeoffset]$Authorization.ExpiresAtUtc
    }
    catch {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'InvalidAuthorizationTime' }
    }
    if ($grantTime -gt $NowUtc -or $expiryTime -le $grantTime) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'InvalidAuthorizationTime' }
    }
    if ($expiryTime -le $NowUtc) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'BLOCKED'; Reason = 'ExpiredAuthorization' }
    }
    if ($Authorization.ConfigurationDigest -cne $Plan.ConfigurationDigest -or $Authorization.PlanDigest -cne $Plan.PlanDigest) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'AuthorizationSubjectMismatch' }
    }
    return [pscustomobject]@{ Permitted = $true; Outcome = $null; Reason = 'Authorized' }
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
    if (-not $script:ConsumedAuthorizationIds.Add([string]$Authorization.AuthorizationId)) {
        return [pscustomobject]@{ Permitted = $false; Outcome = 'REFUSED'; Reason = 'AuthorizationAlreadyConsumed' }
    }
    return [pscustomobject]@{ Permitted = $true; Outcome = $null; Reason = 'AuthorizedAndConsumed' }
}

Export-ModuleMember -Function New-ForjaPlanAuthorization, Test-ForjaPlanAuthorization, Use-ForjaPlanAuthorization
