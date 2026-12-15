#requires -Version 5.1
<#
.SYNOPSIS
Preflights, or explicitly provisions, the fixed Zava private pilot site.
.DESCRIPTION
Run in Windows PowerShell 5.1 with the official SharePoint Online module.
Default: read-only SPO preflight plus a sanitized local recovery receipt.
-Apply creates only the fixed site, disables external sharing, verifies privacy,
then adds only the pilot user to the exact Members group. No content is uploaded.

SPO has no documented Get-Connection context API. Either assert BOTH the tenant
and admin URL of your independently verified current connection, or use -Connect
to explicitly authenticate this console to the fixed admin URL. -Connect changes
this console's SPO connection; it never uses a system-browser/localhost callback.
The anonymous endpoint realm check does NOT prove the current SPO connection.

An existing site is never adopted without this script's matching SiteId receipt.
An interrupted create without a captured SiteId requires manual reconciliation;
do not discard the receipt or rerun with a fresh path to retry an uncertain create.

Purview labels, library defaults, encryption and four proposed document libraries
are NOT configured. External sharing Disabled is not a sensitivity label.
.EXAMPLE
.\Initialize-PersonalCareSite.ps1 -Connect
.EXAMPLE
.\Initialize-PersonalCareSite.ps1 -Apply -VerifiedConnectedTenantId 'e0e0e0e0-0000-4000-8000-000000000001' -VerifiedConnectedAdminUrl 'https://exampletenant-admin.sharepoint.com'
#>
[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$Connect,
    [string]$VerifiedConnectedTenantId,
    [string]$VerifiedConnectedAdminUrl,
    [string]$ReceiptPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-ExactEndpoint([string]$Actual, [string]$Expected) {
    $uri = $null
    if (-not [Uri]::TryCreate($Actual, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.UserInfo -or
        $uri.Query -or $uri.Fragment -or
        -not $uri.AbsoluteUri.TrimEnd('/').Equals($Expected, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Endpoint is outside the fixed HTTPS host/path allowlist.'
    }
}

function Assert-Realm([string]$Challenge, [string]$ExpectedTenant) {
    $realms = @([regex]::Matches($Challenge, '(?i)\brealm\s*=\s*"([^"]+)"') |
        ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    if ($realms.Count -ne 1 -or $realms[0] -ne $ExpectedTenant) {
        throw 'SharePoint endpoint realm is missing, ambiguous, or outside the required tenant.'
    }
}

function Get-EndpointChallenge([string]$AdminUrl) {
    try {
        $response = Invoke-WebRequest -Uri "$AdminUrl/_vti_bin/client.svc" `
            -Headers @{ Authorization = 'Bearer' } -UseBasicParsing `
            -MaximumRedirection 0 -TimeoutSec 30 -ErrorAction Stop
        return [string]$response.Headers['WWW-Authenticate']
    }
    catch [System.Net.WebException] {
        $response = $_.Exception.Response
        if ($null -eq $response -or [int]$response.StatusCode -ne 401) { throw }
        try { return [string]$response.Headers['WWW-Authenticate'] }
        finally { $response.Close() }
    }
}

function Get-ReceiptFile([string]$RequestedPath, [string]$Root) {
    if (-not $RequestedPath) {
        $RequestedPath = Join-Path $Root '.local-data\personal-care-site.receipt.json'
    }
    if (($RequestedPath -replace '^[A-Za-z]:\\', '').Contains(':')) {
        throw 'Receipt must be a .json file inside this repository (no alternate streams).'
    }
    if (-not [IO.Path]::IsPathRooted($RequestedPath)) {
        $RequestedPath = Join-Path $Root $RequestedPath
    }
    $fullPath = [IO.Path]::GetFullPath($RequestedPath)
    if (-not $fullPath.StartsWith($Root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) -or
        [IO.Path]::GetExtension($fullPath) -ne '.json' -or
        [IO.Path]::GetFileName($fullPath).Contains(':')) {
        throw 'Receipt must be a .json file inside this repository (no alternate streams).'
    }
    $ancestor = $fullPath
    while ($ancestor) {
        if (Test-Path -LiteralPath $ancestor) {
            $item = Get-Item -LiteralPath $ancestor -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw 'Receipt paths through symbolic links/junctions are not allowed.'
            }
        }
        $ancestor = Split-Path -Parent $ancestor
    }
    return $fullPath
}

function Save-Receipt {
    $receipt.UpdatedUtc = [DateTime]::UtcNow.ToString('o')
    $pending = $receiptFile + '.' + [Guid]::NewGuid().ToString('N') + '.pending'
    try {
        [IO.File]::WriteAllText($pending, ($receipt | ConvertTo-Json -Depth 4),
            (New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($receiptFile)) {
            [IO.File]::Replace($pending, $receiptFile, [NullString]::Value)
        } else {
            [IO.File]::Move($pending, $receiptFile)
        }
    }
    finally {
        if ([IO.File]::Exists($pending)) { [IO.File]::Delete($pending) }
    }
}

function Get-LabLogin([string]$Login) {
    return ($Login -replace '^i:0#\.f\|membership\|', '').ToLowerInvariant()
}

function Assert-SiteIdentity($Site, [string]$ExpectedId) {
    Assert-ExactEndpoint ([string]$Site.Url) $siteUrl
    if ($Site.Title -ne $siteTitle -or (Get-LabLogin $Site.Owner) -ne $owner -or
        $Site.Template -ne 'STS#3' -or [string]$Site.Status -ne 'Active' -or
        [Guid]$Site.GroupId -ne [Guid]::Empty -or [Guid]$Site.SiteId -eq [Guid]::Empty) {
        throw 'Site title, owner, template, active status, or non-group identity did not match; stop for review.'
    }
    if ($ExpectedId -and [Guid]$Site.SiteId -ne [Guid]$ExpectedId) {
        throw 'SiteId differs from the recovery receipt; the existing site will not be adopted.'
    }
}

function Assert-PrivateSite($Site) {
    Assert-SiteIdentity $Site $receipt.SiteId
    if ([string]$Site.SharingCapability -ne 'Disabled') {
        throw 'External sharing was not read back as Disabled; no pilot grant is permitted.'
    }
    # Fail closed on unexpected principals, including broad/internal security groups.
    # This is a conservative site-user snapshot, not a complete permissions audit.
    $users = @(Get-SPOUser -Site $siteUrl -Limit All -ErrorAction Stop)
    if ($users.Count -eq 0) { throw 'Site-user privacy readback was empty.' }
    $ownerSeen = $false
    foreach ($user in $users) {
        $login = Get-LabLogin $user.LoginName
        if ($login -notin @($owner, $pilot, 'sharepoint\system') -or
            $user.IsGroup -or ($user.IsSiteAdmin -and $login -eq $pilot)) {
            throw 'Unexpected site principal or pilot administrator privilege; no pilot grant is permitted.'
        }
        if ($login -eq $owner -and $user.IsSiteAdmin) { $ownerSeen = $true }
    }
    if (-not $ownerSeen) { throw 'Expected owner administrator was not verified in the site-user snapshot.' }
}

if ($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSEdition -ne 'Desktop') {
    throw 'Use an already-connected Windows PowerShell 5.1 console, not PowerShell 7.'
}
$tenantId = 'e0e0e0e0-0000-4000-8000-000000000001'
$adminUrl = 'https://exampletenant-admin.sharepoint.com'
$siteUrl = 'https://exampletenant.sharepoint.com/sites/ZavaPersonalCareInternal'
$siteTitle = 'Zava Personal Care - Internal'
$owner = 'site.owner@exampletenant.onmicrosoft.com'
$pilot = 'pilot.user@exampletenant.onmicrosoft.com'
$membersGroup = "$siteTitle Members"
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$receiptFile = Get-ReceiptFile $ReceiptPath $repoRoot
Assert-ExactEndpoint $adminUrl 'https://exampletenant-admin.sharepoint.com'
Assert-ExactEndpoint $siteUrl 'https://exampletenant.sharepoint.com/sites/ZavaPersonalCareInternal'

if ($Connect) {
    if ($VerifiedConnectedTenantId -or $VerifiedConnectedAdminUrl) {
        throw 'Choose -Connect OR the two verified connection assertions, not both.'
    }
} else {
    if ($VerifiedConnectedTenantId -ne $tenantId) {
        throw 'Independently verify the current SPO connection, then assert its tenant and admin URL; or explicitly use -Connect.'
    }
    Assert-ExactEndpoint $VerifiedConnectedAdminUrl $adminUrl
}

Import-Module Microsoft.Online.SharePoint.PowerShell -MinimumVersion 16.0.27814.12015 -DisableNameChecking -ErrorAction Stop
Assert-Realm (Get-EndpointChallenge $adminUrl) $tenantId
if ($Connect) {
    $null = Connect-SPOService -Url $adminUrl -ErrorAction Stop
    Assert-Realm (Get-EndpointChallenge $adminUrl) $tenantId
}

$null = [IO.Directory]::CreateDirectory((Split-Path -Parent $receiptFile))
# One process per receipt. A stale lock file is harmless; the OS releases its handle.
$lockPath = $receiptFile + '.lock'
if ((Test-Path -LiteralPath $lockPath) -and
    ((Get-Item -LiteralPath $lockPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'Receipt lock cannot be a symbolic link.'
}
$lock = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
try {
    $receipt = [ordered]@{
        SchemaVersion = 1; TenantId = $tenantId; AdminUrl = $adminUrl
        SiteUrl = $siteUrl; SiteTitle = $siteTitle; Owner = $owner; PilotMember = $pilot
        Stage = 'Planned'; SiteId = ''; CreatedUtc = [DateTime]::UtcNow.ToString('o')
        UpdatedUtc = ''; LastAction = 'Preflight'; SharingCapability = 'NotVerified'
        PurviewLabelsConfigured = $false; LibraryDefaultsConfigured = $false
        LibrariesState = 'NotCreated'; ContentUploaded = $false
    }
    if (Test-Path -LiteralPath $receiptFile) {
        if ((Get-Item -LiteralPath $receiptFile).Length -gt 16384) { throw 'Receipt is unexpectedly large.' }
        $saved = Get-Content -LiteralPath $receiptFile -Raw | ConvertFrom-Json
        foreach ($key in @('SchemaVersion', 'TenantId', 'AdminUrl', 'SiteUrl', 'SiteTitle', 'Owner', 'PilotMember')) {
            if ($saved.$key -ne $receipt[$key]) { throw 'Recovery receipt scope does not match this project.' }
        }
        if ($saved.Stage -notin @('Planned', 'CreateRequested', 'SiteCreated', 'PrivacyVerified', 'MemberVerified')) {
            throw 'Unknown recovery stage; stop for manual review.'
        }
        if ($saved.LastAction -notin @('PreflightOnly', 'NewSiteRequestedNoAutomaticRetry',
            'CreatedAndSharingDisableRequested', 'SharingDisableRequested', 'PrivacyReadbackVerified',
            'PilotMembershipRequested', 'PilotMembershipAndPrivacyVerified')) {
            throw 'Unknown recovery action; stop for manual review.'
        }
        if ($saved.SiteId) {
            if ([Guid]$saved.SiteId -eq [Guid]::Empty -or $saved.Stage -in @('Planned', 'CreateRequested')) {
                throw 'Recovery receipt SiteId/stage is inconsistent.'
            }
        } elseif ($saved.Stage -notin @('Planned', 'CreateRequested')) {
            throw 'Recovery receipt is missing its SiteId.'
        }
        foreach ($key in @('Stage', 'SiteId', 'CreatedUtc', 'LastAction')) { $receipt[$key] = $saved.$key }
    }

    # An empty exact-URL filter is absence. Authorization/service errors propagate:
    # no broad catch or message matching ever converts an error into permission to create.
    $matches = @(Get-SPOSite -Filter "Url -eq '$siteUrl'" -Limit 1 -ErrorAction Stop)
    $site = $null
    if ($matches.Count -gt 0) {
        Assert-ExactEndpoint ([string]$matches[0].Url) $siteUrl
        $site = Get-SPOSite -Identity $siteUrl -Detailed -ErrorAction Stop
    }
    if (-not $Apply) {
        if ($receipt.Stage -eq 'Planned') { $receipt.LastAction = 'PreflightOnly' }
        Save-Receipt
        [pscustomobject]@{
            Mode = 'Preflight'; SiteExists = ($null -ne $site)
            ManagedByReceipt = ($null -ne $site -and $receipt.SiteId -and
                [string]$site.SiteId -eq $receipt.SiteId)
            SiteUrl = $siteUrl; ReceiptPath = $receiptFile
            NextGate = 'Explicit -Apply; no uncertain-create retries or unreceipted site adoption.'
            Incomplete = 'Four empty libraries; Purview labels/defaults/encryption; no content uploaded.'
        }
        return
    }

    if ($null -eq $site) {
        if ($receipt.Stage -ne 'Planned' -or $receipt.SiteId) {
            throw 'Prior create/managed site is unresolved. Preserve the receipt and reconcile manually; no create retry.'
        }
        $receipt.Stage = 'CreateRequested'
        $receipt.LastAction = 'NewSiteRequestedNoAutomaticRetry'
        Save-Receipt
        # Deliberately omit -NoWait: New-SPOSite must complete before disabling sharing.
        $null = New-SPOSite -Url $siteUrl -Title $siteTitle -Owner $owner `
            -Template 'STS#3' -StorageQuota 1024 -LocaleId 1033 -ErrorAction Stop
        $null = Set-SPOSite -Identity $siteUrl -SharingCapability Disabled -ErrorAction Stop
        $site = Get-SPOSite -Identity $siteUrl -Detailed -ErrorAction Stop
        Assert-SiteIdentity $site ''
        $receipt.SiteId = ([Guid]$site.SiteId).ToString()
        $receipt.Stage = 'SiteCreated'
        $receipt.LastAction = 'CreatedAndSharingDisableRequested'
        Save-Receipt
    } else {
        if (-not $receipt.SiteId) {
            throw 'Existing site has no bound SiteId receipt. No adoption or changes; reconcile manually.'
        }
        Assert-SiteIdentity $site $receipt.SiteId
        $receipt.LastAction = 'SharingDisableRequested'
        Save-Receipt
        $null = Set-SPOSite -Identity $siteUrl -SharingCapability Disabled -ErrorAction Stop
        $site = Get-SPOSite -Identity $siteUrl -Detailed -ErrorAction Stop
    }

    Assert-PrivateSite $site
    $receipt.SharingCapability = 'Disabled'
    $receipt.Stage = 'PrivacyVerified'
    $receipt.LastAction = 'PrivacyReadbackVerified'
    Save-Receipt
    $groups = @(Get-SPOSiteGroup -Site $siteUrl -Group $membersGroup -ErrorAction Stop)
    if ($groups.Count -ne 1 -or $groups[0].Title -ne $membersGroup -or
        $groups[0].LoginName -ne $membersGroup -or
        @($groups[0].Roles).Count -ne 1 -or [string]$groups[0].Roles[0] -notin @('Edit', 'Contribute')) {
        throw 'Exact Members group with only Edit/Contribute permission was not verified; no grant.'
    }
    $members = @(Get-SPOUser -Site $siteUrl -Group $membersGroup -Limit All -ErrorAction Stop)
    if (-not @($members | Where-Object { (Get-LabLogin $_.LoginName) -eq $pilot }).Count) {
        $receipt.LastAction = 'PilotMembershipRequested'
        Save-Receipt
        $null = Add-SPOUser -Site $siteUrl -LoginName $pilot -Group $membersGroup -ErrorAction Stop
    }
    $members = @(Get-SPOUser -Site $siteUrl -Group $membersGroup -Limit All -ErrorAction Stop)
    if (@($members | Where-Object { (Get-LabLogin $_.LoginName) -eq $pilot }).Count -ne 1) {
        throw 'Pilot membership readback failed; preserve the receipt for recovery.'
    }
    $site = Get-SPOSite -Identity $siteUrl -Detailed -ErrorAction Stop
    Assert-PrivateSite $site
    $receipt.Stage = 'MemberVerified'
    $receipt.LastAction = 'PilotMembershipAndPrivacyVerified'
    Save-Receipt
    [pscustomobject]@{
        Mode = 'Applied'; SiteUrl = $siteUrl; SharingCapability = 'Disabled'
        Owner = $owner; PilotMember = $pilot; ReceiptPath = $receiptFile
        Incomplete = 'Four empty libraries; Purview labels/defaults/encryption; no content uploaded.'
    }
}
finally { $lock.Dispose() }
