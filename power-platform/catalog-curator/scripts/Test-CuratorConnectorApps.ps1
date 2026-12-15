#requires -Version 7.0
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$directory = Join-Path ([IO.Path]::GetTempPath()) ('curator-app-fixtures-' + [guid]::NewGuid())
$null = New-Item -ItemType Directory -Path $directory
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$graphId = '00000003-0000-0000-c000-000000000000'
$global:curatorConnectorAppsFixture = @{}

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Get-AzContext {
    $actualTenant = if ($global:curatorConnectorAppsFixture.mode -eq 'wrong-tenant') {
        [guid]::Empty.ToString()
    } else { $tenant }
    @{ Tenant = @{ Id = $actualTenant }; Subscription = @{ TenantId = $actualTenant } }
}
function Get-AzAccessToken {
    param($TenantId, $ResourceUrl, $DefaultProfile, [switch]$Verbose, [switch]$Debug)
    $scope = if ($global:curatorConnectorAppsFixture.mode -eq 'missing-scopes') { 'User.Read' } else {
        'Application.ReadWrite.All DelegatedPermissionGrant.ReadWrite.All AppRoleAssignment.ReadWrite.All'
    }
    $claims = @{ tid = $tenant; aud = $graphId; scp = $scope
        exp = [DateTimeOffset]::UtcNow.AddHours(1).ToUnixTimeSeconds() } | ConvertTo-Json -Compress
    $part = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($claims)).
        TrimEnd('=').Replace('+', '-').Replace('/', '_')
    @{ TenantId = $tenant; Token = (ConvertTo-SecureString "fixture.$part.fixture" -AsPlainText -Force) }
}
function Invoke-RestMethod {
    param($Method, [string]$Uri, $Headers, $ContentType, $Body,
        $MaximumRedirection, $MaximumRetryCount, $TimeoutSec)
    Assert ($Uri.StartsWith('https://graph.microsoft.com/v1.0/')) 'Unexpected HTTP destination.'
    Assert (-not $Uri.Contains('`')) 'OData URL contains a literal escape character.'
    Assert ($Headers.Authorization.StartsWith('Bearer fixture.')) 'Missing fixture bearer.'
    Assert ($MaximumRedirection -eq 0 -and $MaximumRetryCount -eq 0) 'Unsafe HTTP retry/redirect.'
    $global:curatorConnectorAppsFixture.gets += [int]($Method -eq 'Get')
    if ($Method -eq 'Get' -and $Uri.Contains('/groups/')) {
        return @{ id = 'e0e0e0e0-0000-4000-8000-000000000010'; securityEnabled = $true }
    }
    if ($Method -eq 'Get' -and $Uri.Contains('/appRoleAssignedTo?')) {
        $resourceId = $Uri.Split('/')[5]
        return @{ value = @($global:curatorConnectorAppsFixture.objects.Values | Where-Object {
            $_.resourceId -eq $resourceId -and $_.principalType -eq 'Group'
        }) }
    }
    if ($Method -eq 'Get' -and $Uri.Contains('oauth2PermissionScopes')) {
        return @{ value = @(@{ id = 'graph-principal'; appId = $graphId
            oauth2PermissionScopes = @(
                @{ id = 'registry-scope'; value = 'CopilotPackages.Read.All'; isEnabled = $true },
                @{ id = 'defender-scope'; value = 'ThreatHunting.Read.All'; isEnabled = $true }
            ) }) }
    }
    if ($Method -eq 'Get' -and $Uri.Contains('applications?')) {
        if ($global:curatorConnectorAppsFixture.mode -eq 'existing-app') {
            return @{ value = @(@{ id = 'existing' }) }
        }
        return @{ value = @($global:curatorConnectorAppsFixture.objects.Values | Where-Object {
            $_.displayName -and $Uri.Contains("'$($_.displayName)'")
        }) }
    }
    if ($Method -eq 'Post') {
        $collection = $Uri.Substring($Uri.LastIndexOf('/') + 1)
        $global:curatorConnectorAppsFixture.posts += $collection
        if ($global:curatorConnectorAppsFixture.mode -eq 'create-fails') {
            throw 'Fixture transport failure; outcome unknown.'
        }
        $item = $Body | ConvertFrom-Json -AsHashtable
        $item.id = 'object-' + $global:curatorConnectorAppsFixture.posts.Count
        if ($collection -eq 'applications') {
            $item.appId = 'client-' + $global:curatorConnectorAppsFixture.posts.Count
            $item.passwordCredentials = @()
            $item.keyCredentials = @()
        }
        if ($collection -eq 'servicePrincipals') { $item.appRoles = @() }
        if ($collection -eq 'appRoleAssignedTo') { $item.principalType = 'Group' }
        $global:curatorConnectorAppsFixture.objects[$item.id] = $item
        return $item
    }
    foreach ($id in $global:curatorConnectorAppsFixture.objects.Keys) {
        if ($Uri.Contains("($id)") -or $Uri.Contains("/$id")) {
            return $global:curatorConnectorAppsFixture.objects[$id]
        }
    }
    throw 'Unexpected fixture HTTP request.'
}

try {
    foreach ($case in @('wrong-tenant', 'missing-scopes', 'existing-app', 'preflight',
            'authorized', 'authorized-pilot', 'create-fails')) {
        $global:curatorConnectorAppsFixture.mode = $case
        $global:curatorConnectorAppsFixture.gets = 0
        $global:curatorConnectorAppsFixture.posts = @()
        $global:curatorConnectorAppsFixture.objects = @{}
        $path = Join-Path $directory "$case.json"
        $failed = $false
        try {
            & (Join-Path $PSScriptRoot 'Initialize-CuratorConnectorApps.ps1') `
                -ReceiptPath $path `
                -AuthorizeCreate:($case -in @('authorized', 'authorized-pilot', 'create-fails')) `
                -AssignPilotAccess:($case -eq 'authorized-pilot') |
                Out-Null
        } catch { $failed = $true }
        $receipt = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        if ($case -in @('authorized', 'authorized-pilot')) {
            Assert (-not $failed) 'Authorized fixture failed.'
            $appPosts = @($global:curatorConnectorAppsFixture.posts | Where-Object {
                $_ -ne 'appRoleAssignedTo'
            })
            Assert (($appPosts -join ',') -ceq
                'applications,servicePrincipals,oauth2PermissionGrants,applications,servicePrincipals,oauth2PermissionGrants') `
                'Creation exceeded the six approved app/grant requests.'
            Assert ($receipt.applications.Count -eq 2) 'Missing app receipt.'
            Assert ($receipt.credentials_created -eq 0 -and $receipt.agent_operations -eq 0) `
                'Unexpected credential or agent operation.'
            if ($case -eq 'authorized-pilot') {
                Assert ($global:curatorConnectorAppsFixture.posts.Count -eq 8 -and
                    @($receipt.applications | Where-Object { $_.pilot_assignment_verified }).Count -eq 2) `
                    'Pilot group assignment or readback failed.'
            }
        } elseif ($case -eq 'preflight') {
            Assert (-not $failed -and $global:curatorConnectorAppsFixture.posts.Count -eq 0) `
                'Preflight performed a write or failed.'
        } elseif ($case -eq 'create-fails') {
            Assert ($failed -and $global:curatorConnectorAppsFixture.posts.Count -eq 1) `
                'Failed creation was replayed.'
            Assert ($receipt.requests[0].status -eq 'started_outcome_unknown') `
                'Unknown creation outcome was not preserved.'
        } else {
            Assert ($failed -and $global:curatorConnectorAppsFixture.posts.Count -eq 0) `
                "Invalid prerequisite did not block writes: $case."
            if ($case -in @('wrong-tenant', 'missing-scopes')) {
                Assert ($global:curatorConnectorAppsFixture.gets -eq 0) 'Invalid context reached the network.'
            }
        }
        if ($case -in @('authorized', 'authorized-pilot')) {
            $count = $global:curatorConnectorAppsFixture.posts.Count
            $failed = $false
            try {
                & (Join-Path $PSScriptRoot 'Initialize-CuratorConnectorApps.ps1') `
                    -ReceiptPath $path -AuthorizeCreate | Out-Null
            } catch { $failed = $true }
            Assert ($failed -and $global:curatorConnectorAppsFixture.posts.Count -eq $count) `
                'Existing receipt permitted replay.'
            & (Join-Path $PSScriptRoot 'Initialize-CuratorConnectorApps.ps1') `
                -ReceiptPath (Join-Path $directory "$case-resumed.json") -ResumeFrom $path `
                -AuthorizeCreate -AssignPilotAccess:($case -eq 'authorized-pilot') | Out-Null
            Assert ($global:curatorConnectorAppsFixture.posts.Count -eq $count) `
                'Resume duplicated an acknowledged application.'
        }
        if ($case -eq 'create-fails') {
            $failed = $false
            try {
                & (Join-Path $PSScriptRoot 'Initialize-CuratorConnectorApps.ps1') `
                    -ReceiptPath (Join-Path $directory 'unsafe-resume.json') -ResumeFrom $path `
                    -AuthorizeCreate | Out-Null
            } catch { $failed = $true }
            Assert ($failed -and $global:curatorConnectorAppsFixture.posts.Count -eq 1) `
                'Resume replayed an unknown creation outcome.'
        }
    }
    'PASS: seven local fixtures, pilot restriction, replay protection and safe resume; no native calls.'
} finally {
    foreach ($file in Get-ChildItem -LiteralPath $directory -File) {
        Remove-Item -LiteralPath $file.FullName
    }
    Remove-Item -LiteralPath $directory
    Remove-Variable -Name curatorConnectorAppsFixture -Scope Global
}
