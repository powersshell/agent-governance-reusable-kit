#requires -Version 5.1
<#
Offline fixtures only. Every network, authentication and SPO command is replaced
by a local function; module autoloading is disabled. No Pester installation needed.
#>
$ErrorActionPreference = 'Stop'
Import-Module Microsoft.PowerShell.Management, Microsoft.PowerShell.Utility -ErrorAction Stop
$PSModuleAutoLoadingPreference = 'None'
if ($PSVersionTable.PSVersion.Major -ne 5) { throw 'Run these fixtures with Windows PowerShell 5.1.' }
$path = Join-Path $PSScriptRoot 'Initialize-PersonalCareSite.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Initializer does not parse in Windows PowerShell 5.1.' }
foreach ($name in @('Assert-ExactEndpoint', 'Assert-Realm', 'Get-ReceiptFile')) {
    $definition = $ast.Find({
        param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    . ([scriptblock]::Create($definition.Extent.Text))
}

$tests = 0
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Expect-Rejection([scriptblock]$Action, [string]$MessagePattern) {
    $caught = $false
    try { & $Action | Out-Null }
    catch {
        if ($_.Exception.Message -notlike $MessagePattern) { throw }
        $caught = $true
    }
    Assert-True $caught "Expected rejection matching: $MessagePattern"
    $script:tests++
}

$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$admin = 'https://exampletenant-admin.sharepoint.com'
$url = 'https://exampletenant.sharepoint.com/sites/ZavaPersonalCareInternal'
$ownerLogin = 'site.owner@exampletenant.onmicrosoft.com'
$pilotLogin = 'pilot.user@exampletenant.onmicrosoft.com'
$siteGuid = 'f1f1f1f1-0000-4000-8000-000000000016'
$scope = @{ VerifiedConnectedTenantId = $tenant; VerifiedConnectedAdminUrl = $admin }
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$testRoot = Join-Path $root ('.local-data\purview-offline-' + [Guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($testRoot)

function Reset-Fixture {
    $script:fixture = @{
        Calls = (New-Object 'Collections.Generic.List[string]')
        Exists = $false; Added = $false; UnexpectedUser = $false
        FailRead = $false; FailHttp = $false; FailCreate = $false; FailSet = $false; IgnoreAdd = $false
        Sharing = 'Disabled'; Owner = $ownerLogin; Id = $siteGuid; Role = 'Edit'
        Challenge = "Bearer realm=`"$tenant`""
    }
}
function Get-FixtureSite {
    [pscustomobject]@{
        Url = $url; Title = 'Zava Personal Care - Internal'
        Owner = $fixture.Owner; Template = 'STS#3'; Status = 'Active'
        GroupId = [Guid]::Empty; SiteId = $fixture.Id; SharingCapability = $fixture.Sharing
    }
}
function Assert-NoWrites {
    Assert-True (@($fixture.Calls | Where-Object { $_ -in @('New', 'Set', 'Add') }).Count -eq 0) 'Unexpected cloud write fixture call.'
}
function Import-Module {
    [CmdletBinding()]
    param($Name, $MinimumVersion, [switch]$DisableNameChecking)
    Assert-True ($Name -eq 'Microsoft.Online.SharePoint.PowerShell') 'Unexpected module.'
    $fixture.Calls.Add('ImportMock')
}
function Invoke-WebRequest {
    [CmdletBinding()]
    param($Uri, $Headers, [switch]$UseBasicParsing, $MaximumRedirection, $TimeoutSec)
    Assert-True ($Uri -eq "$admin/_vti_bin/client.svc") 'Unexpected network target.'
    Assert-True ($Headers.Authorization -ceq 'Bearer') 'Must never use an access token.'
    Assert-True ($MaximumRedirection -eq 0) 'Redirects must be refused.'
    $fixture.Calls.Add('ChallengeMock')
    if ($fixture.FailHttp) { throw (New-Object Net.WebException('Fixture HTTP failure.')) }
    return [pscustomobject]@{ Headers = @{ 'WWW-Authenticate' = $fixture.Challenge } }
}
function Connect-SPOService {
    [CmdletBinding()]
    param($Url)
    Assert-True ($Url -eq $admin) 'Authentication must target the verified project admin endpoint.'
    $fixture.Calls.Add('ConnectMock')
}
function Get-SPOSite {
    [CmdletBinding()]
    param($Filter, $Identity, $Limit, [switch]$Detailed)
    $fixture.Calls.Add('GetSite')
    if ($fixture.FailRead) { throw 'Fixture access denied (not not-found).' }
    if ($Filter) {
        Assert-True ($Filter -eq "Url -eq '$url'" -and $Limit -eq 1) 'Discovery must be an exact bounded URL lookup.'
    } else {
        Assert-True ($Identity -eq $url -and $Detailed) 'Readback must use the exact site identity.'
    }
    if ($fixture.Exists) { Get-FixtureSite }
}
function New-SPOSite {
    [CmdletBinding()]
    param($Url, $Title, $Owner, $Template, $StorageQuota, $LocaleId)
    Assert-True ($Url -eq 'https://exampletenant.sharepoint.com/sites/ZavaPersonalCareInternal' -and
        $Owner -eq $ownerLogin -and $Template -eq 'STS#3') 'Unexpected create scope.'
    $fixture.Calls.Add('New')
    $fixture.Exists = $true
    if ($fixture.FailCreate) { throw 'Fixture uncertain create.' }
}
function Set-SPOSite {
    [CmdletBinding()]
    param($Identity, $SharingCapability)
    Assert-True ($Identity -eq $url -and $SharingCapability -eq 'Disabled') 'Unexpected site change.'
    $fixture.Calls.Add('Set')
    if ($fixture.FailSet) { throw 'Fixture sharing update failed.' }
}
function Get-SPOUser {
    [CmdletBinding()]
    param($Site, $Group, $Limit)
    Assert-True ($Site -eq $url -and $Limit -eq 'All') 'Unexpected user lookup scope.'
    $fixture.Calls.Add('GetUsers')
    if (-not $Group) {
        [pscustomobject]@{ LoginName = $ownerLogin; IsSiteAdmin = $true; IsGroup = $false }
        if ($fixture.UnexpectedUser) {
            [pscustomobject]@{ LoginName = 'everyone-claim-fixture'; IsSiteAdmin = $false; IsGroup = $true }
        }
    }
    if ($fixture.Added) {
        [pscustomobject]@{ LoginName = "i:0#.f|membership|$pilotLogin"; IsSiteAdmin = $false; IsGroup = $false }
    }
}
function Get-SPOSiteGroup {
    [CmdletBinding()]
    param($Site, $Group)
    Assert-True ($Site -eq $url -and $Group -eq 'Zava Personal Care - Internal Members') 'Unexpected group lookup.'
    $fixture.Calls.Add('GetGroup')
    [pscustomobject]@{ Title = $Group; LoginName = $Group; Roles = @($fixture.Role) }
}
function Add-SPOUser {
    [CmdletBinding()]
    param($Site, $LoginName, $Group)
    Assert-True ($Site -eq $url -and $LoginName -eq $pilotLogin -and $Group -eq 'Zava Personal Care - Internal Members') 'Unexpected membership grant.'
    $fixture.Calls.Add('Add')
    if (-not $fixture.IgnoreAdd) { $fixture.Added = $true }
}

try {
    Assert-ExactEndpoint $url $url
    Assert-Realm "Bearer realm=`"$tenant`"" $tenant
    $tests += 2
    foreach ($bad in @('http://exampletenant.sharepoint.com/sites/ZavaPersonalCareInternal',
        "$url/Other", "$url`?x=1", "$url#fragment",
        'https://exampletenant.sharepoint.com.evil.example/sites/ZavaPersonalCareInternal',
        'https://user@exampletenant.sharepoint.com/sites/ZavaPersonalCareInternal')) {
        Expect-Rejection { Assert-ExactEndpoint $bad $url } '*allowlist*'
    }
    foreach ($bad in @('', 'Bearer realm="wrong"', "Bearer realm=`"$tenant`", realm=`"other`"")) {
        Expect-Rejection { Assert-Realm $bad $tenant } '*realm*'
    }
    Expect-Rejection { Get-ReceiptFile '..\escape.json' $root } '*inside this repository*'
    Expect-Rejection { Get-ReceiptFile 'demo\receipt.json:stream.json' $root } '*alternate streams*'

    Reset-Fixture
    Expect-Rejection { & $path } '*Independently verify*'
    Assert-True ($fixture.Calls.Count -eq 0) 'Missing assertion must stop before any network/auth operation.'
    Expect-Rejection { & $path -VerifiedConnectedTenantId 'wrong' -VerifiedConnectedAdminUrl $admin } '*Independently verify*'
    Expect-Rejection { & $path -VerifiedConnectedTenantId $tenant -VerifiedConnectedAdminUrl 'https://other-admin.sharepoint.com' } '*allowlist*'
    Expect-Rejection { & $path @scope -Connect } '*not both*'

    Reset-Fixture
    $fixture.Challenge = 'Bearer realm="wrong"'
    Expect-Rejection { & $path @scope } '*realm*'
    Assert-NoWrites
    Assert-True (-not $fixture.Calls.Contains('GetSite')) 'Realm must precede all SPO resource reads.'

    Reset-Fixture
    $fixture.FailHttp = $true
    Expect-Rejection { & $path @scope } '*HTTP failure*'
    Assert-True (-not $fixture.Calls.Contains('GetSite')) 'HTTP failure must not trigger fallback resource discovery.'

    Reset-Fixture
    $preflightFile = Join-Path $testRoot 'preflight.json'
    $result = & $path @scope -ReceiptPath $preflightFile
    Assert-NoWrites
    Assert-True ($result.Mode -eq 'Preflight' -and -not $result.SiteExists) 'Default must remain preflight.'
    Assert-True ((Get-Content $preflightFile -Raw | ConvertFrom-Json).Stage -eq 'Planned') 'Preflight must not record a create intent.'
    $tests++

    Reset-Fixture
    $null = & $path -Connect -ReceiptPath (Join-Path $testRoot 'connect.json')
    Assert-NoWrites
    Assert-True ($fixture.Calls.Contains('ConnectMock') -and
        @($fixture.Calls | Where-Object { $_ -eq 'ChallengeMock' }).Count -eq 2) 'Explicit connection must repeat realm verification.'
    $tests++

    Reset-Fixture
    $appliedFile = Join-Path $testRoot 'applied.json'
    $result = & $path @scope -Apply -ReceiptPath $appliedFile
    $saved = Get-Content $appliedFile -Raw | ConvertFrom-Json
    Assert-True ($result.Mode -eq 'Applied' -and $saved.Stage -eq 'MemberVerified' -and $saved.SiteId -eq $siteGuid) 'Successful apply must be bound and verified.'
    Assert-True ($fixture.Calls[$fixture.Calls.IndexOf('New') + 1] -eq 'Set') 'Sharing must be disabled immediately after create.'
    Assert-True (-not $saved.PurviewLabelsConfigured -and -not $saved.LibraryDefaultsConfigured -and $saved.LibrariesState -eq 'NotCreated') 'No fake labeling/library completion.'
    $tests++

    $fixture.Calls.Clear()
    $null = & $path @scope -Apply -ReceiptPath $appliedFile
    Assert-True (-not $fixture.Calls.Contains('New') -and -not $fixture.Calls.Contains('Add')) 'Resume must read back existing site/member without duplicate creation/grant.'
    $tests++

    $fixture.Calls.Clear()
    $fixture.Id = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
    Expect-Rejection { & $path @scope -Apply -ReceiptPath $appliedFile } '*SiteId differs*'
    Assert-NoWrites
    $fixture.Id = $siteGuid
    $fixture.Owner = 'changed-owner-fixture'
    Expect-Rejection { & $path @scope -Apply -ReceiptPath $appliedFile } '*owner*'
    Assert-NoWrites

    Reset-Fixture
    $fixture.Exists = $true
    $existingFile = Join-Path $testRoot 'unreceipted.json'
    $result = & $path @scope -ReceiptPath $existingFile
    Assert-True ($result.SiteExists -and -not $result.ManagedByReceipt) 'Preflight cannot imply adoption.'
    Assert-NoWrites
    Expect-Rejection { & $path @scope -Apply -ReceiptPath $existingFile } '*no bound SiteId*'
    Assert-NoWrites

    foreach ($failure in @('UnexpectedUser', 'Sharing', 'Role', 'IgnoreAdd')) {
        Reset-Fixture
        if ($failure -eq 'Sharing') { $fixture.Sharing = 'ExternalUserSharingOnly' }
        elseif ($failure -eq 'Role') { $fixture.Role = 'Full Control' }
        else { $fixture[$failure] = $true }
        $failureFile = Join-Path $testRoot ($failure + '.json')
        $pattern = switch ($failure) {
            'UnexpectedUser' { '*Unexpected site principal*' }
            'Sharing' { '*not read back as Disabled*' }
            'Role' { '*Members group*' }
            'IgnoreAdd' { '*membership readback failed*' }
        }
        Expect-Rejection { & $path @scope -Apply -ReceiptPath $failureFile } $pattern
        if ($failure -ne 'IgnoreAdd') {
            Assert-True (-not $fixture.Calls.Contains('Add')) 'Privacy/group failure must prevent membership grant.'
        }
        Assert-True ((Get-Content $failureFile -Raw | ConvertFrom-Json).Stage -ne 'MemberVerified') 'Failed verification cannot claim completion.'
    }

    foreach ($failure in @('FailCreate', 'FailSet')) {
        Reset-Fixture
        $fixture[$failure] = $true
        $failureFile = Join-Path $testRoot ($failure + '.json')
        Expect-Rejection { & $path @scope -Apply -ReceiptPath $failureFile } 'Fixture *'
        Assert-True ((Get-Content $failureFile -Raw | ConvertFrom-Json).Stage -eq 'CreateRequested') 'Uncertain create must retain its intent receipt.'
        $fixture.Calls.Clear()
        $fixture[$failure] = $false
        $null = & $path @scope -ReceiptPath $failureFile
        Assert-True ((Get-Content $failureFile -Raw | ConvertFrom-Json).LastAction -eq 'NewSiteRequestedNoAutomaticRetry') 'Preflight must preserve a pending create action.'
        Expect-Rejection { & $path @scope -Apply -ReceiptPath $failureFile } '*no bound SiteId*'
        Assert-NoWrites
        $fixture.Exists = $false
        Expect-Rejection { & $path @scope -Apply -ReceiptPath $failureFile } '*no create retry*'
        Assert-NoWrites
    }

    Reset-Fixture
    $fixture.FailRead = $true
    Expect-Rejection { & $path @scope -Apply -ReceiptPath (Join-Path $testRoot 'denied.json') } '*access denied*'
    Assert-NoWrites
    Write-Host "$tests offline PowerShell 5.1 checks passed. All SPO, auth and HTTP calls were local mocks."
}
finally {
    # Delete only this run's generated local fixture directory.
    Remove-Item -LiteralPath $testRoot -Recurse -Force
}
