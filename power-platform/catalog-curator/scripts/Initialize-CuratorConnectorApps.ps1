#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReceiptPath,
    [string]$ResumeFrom,
    [switch]$AuthorizeCreate,
    [switch]$AssignPilotAccess
)

$ErrorActionPreference = 'Stop'
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$graphAppId = '00000003-0000-0000-c000-000000000000'
$pilotGroup = 'e0e0e0e0-0000-4000-8000-000000000010'
if ($AssignPilotAccess -and -not $AuthorizeCreate) {
    throw 'Pilot assignment requires the explicit creation authorization switch.'
}
$targets = @(
    @{ name = 'Capstone Registry Read'; scope = 'CopilotPackages.Read.All' },
    @{ name = 'Capstone Defender Read'; scope = 'ThreatHunting.Read.All' }
)
$headers = $null
$receipt = [ordered]@{
    started_at = [DateTime]::UtcNow.ToString('o')
    tenant_id = $tenant
    status = 'preflight'
    applications = @()
    pilot_assignments = @()
    requests = @()
    credentials_created = 0
    agent_operations = 0
}

function Save-Receipt {
    $receipt.updated_at = [DateTime]::UtcNow.ToString('o')
    [IO.File]::WriteAllText($ReceiptPath,
        ($receipt | ConvertTo-Json -Depth 15), [Text.UTF8Encoding]::new($false))
}

function Read-Graph([string]$Relative) {
    Invoke-RestMethod -Method Get -Uri ('https://graph.microsoft.com/v1.0/' + $Relative) `
        -Headers $headers -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 30
}

function Create-Graph([string]$Collection, $Body) {
    $pilotAssignment = $AssignPilotAccess -and @($receipt.applications | Where-Object {
        $Collection -ceq "servicePrincipals/$($_.service_principal_id)/appRoleAssignedTo"
    }).Count -eq 1
    if ($Collection -notin @('applications', 'servicePrincipals', 'oauth2PermissionGrants') -and
        -not $pilotAssignment) {
        throw 'Creation collection is outside the approved connector-app scope.'
    }
    if ($pilotAssignment -and ($Body.principalId -ne $pilotGroup -or
        $Body.appRoleId -ne [guid]::Empty.ToString())) {
        throw 'Assignment is outside the approved pilot access scope.'
    }
    if (-not $AuthorizeCreate) { throw 'Explicit connector-app creation approval is required.' }
    $request = [ordered]@{ collection = $Collection; status = 'started_outcome_unknown' }
    $receipt.requests += $request
    Save-Receipt
    $result = Invoke-RestMethod -Method Post `
        -Uri ('https://graph.microsoft.com/v1.0/' + $Collection) -Headers $headers `
        -ContentType 'application/json' -Body ($Body | ConvertTo-Json -Depth 15 -Compress) `
        -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 30
    if (-not $result.id) { throw 'Acknowledged creation lacks an object ID; reconcile before retry.' }
    $request.status = 'response_received'
    $request.object_id = [string]$result.id
    Save-Receipt
    return $result
}

function Confirm-App($Record, $Target, $Graph) {
    $readback = Read-Graph (
        "applications/$($Record.application_object_id)?`$select=id,appId,displayName,signInAudience,requiredResourceAccess,passwordCredentials,keyCredentials")
    $grant = Read-Graph ("oauth2PermissionGrants/$($Record.permission_grant_id)")
    $principal = Read-Graph (
        "servicePrincipals/$($Record.service_principal_id)?`$select=id,appId,appRoleAssignmentRequired,appRoles")
    $access = @($readback.requiredResourceAccess)
    if ($readback.appId -ne $Record.application_client_id -or
        $readback.displayName -cne $Target.name -or $readback.signInAudience -ne 'AzureADMyOrg' -or
        @($readback.passwordCredentials).Count -ne 0 -or
        @($readback.keyCredentials).Count -ne 0 -or $access.Count -ne 1 -or
        $access[0].resourceAppId -ne $graphAppId -or
        @($access[0].resourceAccess).Count -ne 1 -or
        $access[0].resourceAccess[0].id -ne $Target.permissionId -or
        $access[0].resourceAccess[0].type -ne 'Scope' -or
        $grant.clientId -ne $Record.service_principal_id -or $grant.resourceId -ne $Graph.id -or
        $grant.consentType -ne 'AllPrincipals' -or $grant.scope -cne $Target.scope -or
        $principal.appId -ne $Record.application_client_id -or
        $principal.appRoleAssignmentRequired -ne $true -or @($principal.appRoles).Count -ne 0) {
        throw 'Connector-app or delegated-consent readback failed its exact contract.'
    }
}

$ReceiptPath = [IO.Path]::GetFullPath($ReceiptPath)
if (Test-Path -LiteralPath $ReceiptPath) { throw 'Receipt already exists; reconcile instead of replaying.' }
if ($ResumeFrom) {
    $previous = Get-Content -LiteralPath $ResumeFrom -Raw | ConvertFrom-Json -AsHashtable
    if ($previous.tenant_id -ne $tenant -or @($previous.applications).Count -gt 2 -or
        @($previous.requests).Count -ne (
            3 * @($previous.applications).Count +
            @($previous.pilot_assignments | Where-Object { $null -ne $_ }).Count) -or
        @($previous.requests | Where-Object { $_.status -ne 'response_received' }).Count -ne 0) {
        throw 'Previous receipt has an unresolved creation outcome; manual reconciliation is required.'
    }
    foreach ($record in $previous.applications) {
        $target = @($targets | Where-Object {
            $_.name -ceq $record.display_name -and $_.scope -ceq $record.delegated_scope
        })
        if ($target.Count -ne 1 -or -not $record.application_object_id -or
            -not $record.application_client_id -or -not $record.service_principal_id -or
            -not $record.permission_grant_id -or
            @($previous.applications | Where-Object {
                $_.display_name -ceq $record.display_name
            }).Count -ne 1) {
            throw 'Previous receipt does not identify a unique, complete approved connector app.'
        }
    }
    $receipt.previous_receipt = [IO.Path]::GetFullPath($ResumeFrom)
    $receipt.applications = @($previous.applications)
    foreach ($record in $receipt.applications) { $record.pilot_assignment_verified = $false }
    $receipt.requests = @($previous.requests)
    $receipt.pilot_assignments = @($previous.pilot_assignments | Where-Object { $null -ne $_ })
}
$previousRequestCount = $receipt.requests.Count
$parent = [IO.Path]::GetDirectoryName($ReceiptPath)
if (-not (Test-Path -LiteralPath $parent)) { throw 'Receipt directory must already exist.' }
$reservation = [IO.File]::Open($ReceiptPath, [IO.FileMode]::CreateNew,
    [IO.FileAccess]::Write, [IO.FileShare]::Read)
$reservation.Dispose()
Save-Receipt

try {
    $context = Get-AzContext
    if ($context.Tenant.Id -ne $tenant -or $context.Subscription.TenantId -ne $tenant) {
        throw 'Actual Az context tenant or subscription tenant is missing or mismatched.'
    }
    $token = Get-AzAccessToken -TenantId $tenant -ResourceUrl 'https://graph.microsoft.com/' `
        -DefaultProfile $context -Verbose:$false -Debug:$false
    $plain = if ($token.Token -is [Security.SecureString]) {
        [Net.NetworkCredential]::new('', $token.Token).Password
    } else { [string]$token.Token }
    $part = $plain.Split('.')[1].Replace('-', '+').Replace('_', '/')
    $part = $part.PadRight($part.Length + ((4 - $part.Length % 4) % 4), '=')
    $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($part)) | ConvertFrom-Json
    if ($token.TenantId -ne $tenant -or $claims.tid -ne $tenant -or
        $claims.aud.TrimEnd('/') -notin @('https://graph.microsoft.com', $graphAppId) -or
        [long]$claims.exp -le [DateTimeOffset]::UtcNow.AddMinutes(5).ToUnixTimeSeconds()) {
        throw 'Actual Graph token tenant, audience or expiry is invalid.'
    }
    $scopes = @([string]$claims.scp -split ' ')
    if ($scopes -notcontains 'Application.ReadWrite.All' -or
        $scopes -notcontains 'DelegatedPermissionGrant.ReadWrite.All') {
        throw 'Existing setup token lacks required app/consent management grants; no automatic sign-in.'
    }
    if ($AssignPilotAccess -and $scopes -notcontains 'AppRoleAssignment.ReadWrite.All') {
        throw 'Existing setup token lacks pilot-assignment scope; no automatic grant or sign-in.'
    }
    $headers = @{ Authorization = 'Bearer ' + $plain; Accept = 'application/json' }
    $plain = $null
    $receipt.actual_token_tenant_verified = $true
    $claims = $null
    $resource = Read-Graph (
        "servicePrincipals?`$filter=appId eq '$graphAppId'&" +
        '$select=id,appId,oauth2PermissionScopes')
    if (@($resource.value).Count -ne 1 -or $resource.'@odata.nextLink') {
        throw 'Microsoft Graph resource principal is ambiguous or incomplete.'
    }
    $graph = $resource.value[0]
    if ($AssignPilotAccess) {
        $group = Read-Graph ("groups/$($pilotGroup)?`$select=id,securityEnabled")
        if ($group.id -ne $pilotGroup -or $group.securityEnabled -ne $true) {
            throw 'The approved pilot security group is missing or mismatched.'
        }
    }
    foreach ($target in $targets) {
        $existing = Read-Graph (
            "applications?`$filter=displayName eq '$($target.name)'&`$select=id,appId")
        $record = @($receipt.applications | Where-Object { $_.display_name -ceq $target.name })
        $expectedCount = [int]($record.Count -eq 1)
        if (@($existing.value).Count -ne $expectedCount -or $existing.'@odata.nextLink' -or
            ($expectedCount -eq 1 -and (
                $existing.value[0].id -ne $record[0].application_object_id -or
                $existing.value[0].appId -ne $record[0].application_client_id))) {
            throw 'An approved connector-app name already exists; do not overwrite or create a duplicate.'
        }
        $permission = @($graph.oauth2PermissionScopes | Where-Object {
            $_.value -ceq $target.scope -and $_.isEnabled -eq $true
        })
        if ($permission.Count -ne 1) { throw 'Required delegated Graph scope is unresolved.' }
        $target.permissionId = [string]$permission[0].id
        if ($expectedCount -eq 1) { Confirm-App $record[0] $target $graph }
    }
    $receipt.preflight_verified_at = [DateTime]::UtcNow.ToString('o')
    if (-not $AuthorizeCreate) {
        $receipt.status = 'preflight_passed_no_writes'
    } else {
        foreach ($target in $targets) {
            if (@($receipt.applications | Where-Object {
                $_.display_name -ceq $target.name
            }).Count -eq 1) { continue }
            $app = Create-Graph 'applications' @{
                displayName = $target.name
                signInAudience = 'AzureADMyOrg'
                isFallbackPublicClient = $false
                requiredResourceAccess = @(@{
                    resourceAppId = $graphAppId
                    resourceAccess = @(@{ id = $target.permissionId; type = 'Scope' })
                })
            }
            $record = [ordered]@{
                display_name = $target.name
                application_object_id = [string]$app.id
                application_client_id = [string]$app.appId
                delegated_scope = $target.scope
                credential_created = $false
                status = 'application_created'
            }
            $receipt.applications += $record
            Save-Receipt
            $principal = Create-Graph 'servicePrincipals' @{
                appId = [string]$app.appId
                appRoleAssignmentRequired = $true
            }
            $record.service_principal_id = [string]$principal.id
            $record.pilot_assignment_verified = $false
            Save-Receipt
            $grant = Create-Graph 'oauth2PermissionGrants' @{
                clientId = [string]$principal.id
                consentType = 'AllPrincipals'
                resourceId = [string]$graph.id
                scope = $target.scope
            }
            $record.permission_grant_id = [string]$grant.id
            Save-Receipt
            Confirm-App $record $target $graph
            $record.status = 'single_tenant_read_scope_verified_no_credential'
            Save-Receipt
        }
        if ($AssignPilotAccess) {
            foreach ($record in $receipt.applications) {
                $collection = "servicePrincipals/$($record.service_principal_id)/appRoleAssignedTo"
                $query = $collection + '?$select=id,principalId,principalType,appRoleId,resourceId&$top=2'
                $assignments = Read-Graph $query
                $known = @($receipt.pilot_assignments | Where-Object {
                    $_.resourceId -eq $record.service_principal_id
                })
                if ($assignments.'@odata.nextLink' -or @($assignments.value).Count -gt 1 -or
                    $known.Count -gt 1) {
                    throw 'App assignments exceed the approved pilot-only contract.'
                }
                if (@($assignments.value).Count -eq 0) {
                    if ($known.Count -ne 0) { throw 'A recorded pilot assignment is now missing.' }
                    $assignment = Create-Graph $collection @{
                        principalId = $pilotGroup
                        resourceId = $record.service_principal_id
                        appRoleId = [guid]::Empty.ToString()
                    }
                    $receipt.pilot_assignments += @{
                        id = [string]$assignment.id
                        resourceId = $record.service_principal_id
                    }
                    Save-Receipt
                    $assignments = Read-Graph $query
                    $known = @($receipt.pilot_assignments | Where-Object {
                        $_.resourceId -eq $record.service_principal_id
                    })
                }
                $value = @($assignments.value)
                if ($assignments.'@odata.nextLink' -or $value.Count -ne 1 -or
                    $known.Count -ne 1 -or $value[0].id -ne $known[0].id -or
                    $value[0].resourceId -ne $record.service_principal_id -or
                    $value[0].principalId -ne $pilotGroup -or
                    $value[0].principalType -ne 'Group' -or
                    $value[0].appRoleId -ne [guid]::Empty.ToString()) {
                    throw 'Pilot-only app assignment readback failed; do not broaden access.'
                }
                $record.pilot_assignment_verified = $true
                Save-Receipt
            }
        }
        $receipt.status = 'connector_apps_created_and_verified'
    }
    Save-Receipt
    [pscustomobject]@{
        Status = $receipt.status
        ApplicationsInReceipt = $receipt.applications.Count
        CreationRequestsThisRun = $receipt.requests.Count - $previousRequestCount
        CredentialsCreated = $receipt.credentials_created
        PilotAssignmentsVerified = @($receipt.applications | Where-Object {
            $_.pilot_assignment_verified -eq $true
        }).Count
        Receipt = $ReceiptPath
    }
} catch {
    $httpStatus = $null
    $errorCode = $null
    $claimsChallenge = $false
    if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
        $httpStatus = [int]$_.Exception.Response.StatusCode
        $claimsChallenge = $_.Exception.Response.Headers.WwwAuthenticate.ToString() -match 'claims='
    }
    if ($_.ErrorDetails.Message) {
        try {
            $body = $_.ErrorDetails.Message | ConvertFrom-Json
            if ($body.error.code -cmatch '^[A-Za-z0-9_.-]{1,100}$') {
                $errorCode = [string]$body.error.code
            }
        } catch {
            Write-Warning 'The failure body is not structured JSON; no raw response was retained.'
        }
    }
    $receipt.status = 'stopped_reconcile_before_retry'
    $receipt.failure = @{ http_status = $httpStatus; error_code = $errorCode
        claims_challenge_present = $claimsChallenge; reason = $_.Exception.Message }
    Save-Receipt
    throw "Connector-app preparation stopped (HTTP $httpStatus). Preserve and inspect receipt; do not replay."
} finally {
    $headers = $null
    $plain = $null
    $token = $null
    $claims = $null
    $context = $null
}
