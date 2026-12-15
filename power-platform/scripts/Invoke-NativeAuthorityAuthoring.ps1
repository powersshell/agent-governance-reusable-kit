#requires -Version 7.0
<#
.SYNOPSIS
One explicit sandbox metadata-authoring phase. Default: read-only Preflight.
.EXAMPLE
pwsh -NoProfile -File .\power-platform\scripts\Invoke-NativeAuthorityAuthoring.ps1 -Phase Preflight
.NOTES
Parent/operator only. No login/context changes, publication, business rows or
assignments. A failed/ambiguous POST is never retried. Reconcile its journal first.
No server authority/immutability plug-in is implemented by this runner.
InspectRoleDefaults is separately selected read-only evidence collection, not
definition acceptance or repair. Association rows are hashed in memory only.
RepairRolePrivileges requires separate explicit authorization and a reviewed
inspection no older than 15 minutes. Its per-role reservation is never reset
automatically, including after an uncertain POST. Reads are not atomic.
CreateRoles requires exactly one still-absent manifest RoleNames selection.
#>
[CmdletBinding()]
param(
    [ValidateSet('Preflight', 'CreateTables', 'CreateRelationships', 'CreateRoles', 'Readback', 'RepairLookupAudit',
        'InspectRoleDefaults', 'RepairRolePrivileges')]
    [string]$Phase = 'Preflight',
    [ValidateSet('cap_businessscopeversion', 'cap_sponsorattestation', 'cap_boarddecision')]
    [string[]]$TableNames,
    [ValidateSet('cap_businessscopeversion_sponsorattestation',
        'cap_businessscopeversion_boarddecision', 'cap_sponsorattestation_boarddecision')]
    [string[]]$RelationshipNames,
    [string]$ReconcileReceipt,
    [ValidatePattern('^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')]
    [string]$AuditLookupMetadataId,
    [string]$AuditRepairSnapshot,
    [ValidatePattern('^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')]
    [string]$RoleId,
    [ValidatePattern('^[0-9a-f]{64}$')]
    [string]$ReviewedRoleReceiptSha256,
    [string[]]$RoleNames,
    [switch]$AuthorizeScopedRoleRepair,
    [string]$ReviewedInspectionReceipt,
    [ValidatePattern('^[0-9a-f]{64}$')]
    [string]$ReviewedInspectionReceiptSha256
)

$ErrorActionPreference = 'Stop'
if ($MyInvocation.InvocationName -eq '.') { throw 'Execute this runner; do not dot-source it.' }
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$runnerSourcePath = $PSCommandPath
$packageDirectory = Join-Path $project '.local-data\native-authority-authoring-20261110'
$generator = Join-Path $project 'power-platform\generators\prepare_native_authority_backend.py'
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$subscription = 'e0e0e0e0-0000-4000-8000-000000000002'
$actor = 'e0e0e0e0-0000-4000-8000-000000000005'
$environment = 'e0e0e0e0-0000-4000-8000-000000000003'
$expectedUser = 'e0e0e0e0-0000-4000-8000-000000000006'
$expectedOrganization = 'e0e0e0e0-0000-4000-8000-000000000004'
$resource = 'https://example-org.crm.dynamics.com'
$base = $resource + '/api/data/v9.2/'
$solutionName = 'CapstoneDiscoveryReviewProof'
$approvedTableNames = @('cap_businessscopeversion', 'cap_sponsorattestation', 'cap_boarddecision')
$fixedTableMetadataIds = @{
    cap_businessscopeversion = 'e0e0e0e0-0000-4000-8000-000000000035'
    cap_sponsorattestation = 'e0e0e0e0-0000-4000-8000-000000000031'
    cap_boarddecision = 'e0e0e0e0-0000-4000-8000-000000000034'
}
$allowedWrites = @{}
$newRoleIds = [Collections.Generic.HashSet[string]]::new()
$createdIds = [Collections.Generic.List[object]]::new()
$acknowledgedRelationships = [Collections.Generic.List[object]]::new()
$roleRepairRequest = $null
$roleRepairReservation = $null
$stage = 'local-initialization'
$sequence = 0
$dv = $null; $pa = $null; $journal = $null; $lock = $null
$lockPath = Join-Path $packageDirectory 'native-authority-authoring.lock'
$runDirectory = $null
$previousLocation = Get-Location
$receipt = [ordered]@{
    phase = $Phase; started_at = [DateTime]::UtcNow.ToString('o')
    explicitly_selected_tables = @($TableNames)
    explicitly_selected_relationships = @($RelationshipNames)
    explicitly_selected_roles = @($RoleNames)
    tenant_id = $tenant; subscription_id = $subscription; environment_id = $environment
    expected_actor_id = $actor; expected_dataverse_user_id = $expectedUser
    expected_organization_id = $expectedOrganization
    status = 'initializing'; cloud_write_attempts = 0; created_ids = @()
    native_authorization_complete = $false; authoritatively_validated_decisions = $false
    role_assignments = 0; business_record_writes = 0; publication_requests = 0; model_calls = 0
    metadata_update_responses = @(); audit_runtime_effective_verified = $false
}

function Write-NewJson([string]$Path, $Value) {
    $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    try {
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes(
            (($Value | ConvertTo-Json -Depth 100) + [Environment]::NewLine))
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
}

function Add-Event([string]$Kind, $Data) {
    $entry = [ordered]@{ at = [DateTime]::UtcNow.ToString('o'); stage = $stage; kind = $Kind; data = $Data }
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(
        (($entry | ConvertTo-Json -Depth 30 -Compress) + [Environment]::NewLine))
    $journal.Write($bytes, 0, $bytes.Length)
    $journal.Flush($true)
}

function Save-Capture([string]$Name, $Value) {
    $script:sequence++
    $path = Join-Path $runDirectory ('{0:D3}-{1}.json' -f $sequence, $Name)
    Write-NewJson $path $Value
    return $path
}

function Assert-Collection($Value) {
    if ($null -eq $Value -or $Value.value -isnot [array] -or $Value.'@odata.nextLink') {
        throw 'Native collection missing/incomplete; never interpret an error as absence.'
    }
}

function Get-Dataverse([string]$Path) {
    if ($Path -match '^[a-zA-Z]+:' -or $Path.StartsWith('/') -or $Path.Contains('..')) {
        throw 'Only fixed relative Dataverse paths are permitted.'
    }
    Invoke-RestMethod -Method Get -Headers $dv -Uri ($base + $Path) `
        -TimeoutSec 120 -MaximumRetryCount 0 -MaximumRedirection 0
}

function Get-Collection([string]$Path) {
    $value = Get-Dataverse $Path
    Assert-Collection $value
    return $value
}

function Get-SafeDiagnosticText($Value) {
    $text = [string]$Value
    $text = [regex]::Replace($text, '(?i)\bBearer\s+[^\s''",;}\]]+', 'Bearer [redacted]')
    $text = [regex]::Replace($text, '\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b', '[redacted-token]')
    $text = [regex]::Replace($text,
        '(?i)\b(authorization|access_token|refresh_token|client_secret|password)\b["'']?\s*[:=]\s*(?:"[^"]*"|''[^'']*''|[^\s,;}]+)',
        '$1=[redacted]')
    if ($text.Length -gt 6000) { $text = $text.Substring($text.Length - 6000) }
    return $text
}

function Get-SelectedTableRequests($Requests, [string[]]$Selection, [string]$SelectedPhase) {
    if ($SelectedPhase -ne 'CreateTables') {
        if ($Selection.Count -gt 0) { throw 'TableNames is only permitted with CreateTables.' }
        return
    }
    if ($Selection.Count -eq 0 -or @($Selection | ForEach-Object { $_.ToLowerInvariant() } |
            Select-Object -Unique).Count -ne $Selection.Count) {
        throw 'CreateTables requires an explicit, nonempty, nonduplicate TableNames selection.'
    }
    foreach ($name in $Selection) {
        if ($name -notin @('cap_businessscopeversion', 'cap_sponsorattestation', 'cap_boarddecision')) {
            throw 'Selected table is outside the original approved scope.'
        }
        $matches = @($Requests | Where-Object { $_.body.SchemaName.ToLowerInvariant() -eq $name })
        if ($matches.Count -ne 1) { throw 'Selected table does not have exactly one reviewed request.' }
        $matches[0]
    }
}

function Get-SelectedRelationshipRequests($Requests, [string[]]$Selection, [string]$SelectedPhase) {
    if ($SelectedPhase -ne 'CreateRelationships') {
        if ($Selection.Count -gt 0) { throw 'RelationshipNames is only permitted with CreateRelationships.' }
        return
    }
    if ($Selection.Count -eq 0 -or @($Selection | ForEach-Object { $_.ToLowerInvariant() } |
            Select-Object -Unique).Count -ne $Selection.Count) {
        throw 'CreateRelationships requires explicit nonduplicate RelationshipNames; no implicit resume.'
    }
    foreach ($name in $Selection) {
        $matches = @($Requests | Where-Object { $_.body.SchemaName -ceq $name })
        if ($matches.Count -ne 1) { throw 'Relationship selection is outside the reviewed scope.' }
        $matches[0]
    }
}

function Get-AcknowledgedRelationship($Entry, $Requests, [string]$DataverseBase) {
    $matches = @($Requests | Where-Object { $_.body.SchemaName -ceq $Entry.schema_name })
    if ($Entry.path -cne 'RelationshipDefinitions' -or $matches.Count -ne 1) {
        throw 'Acknowledged relationship is outside the reviewed definition set.'
    }
    $pattern = '^' + [regex]::Escape($DataverseBase) +
        'RelationshipDefinitions\(([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\)$'
    $match = [regex]::Match([string]$Entry.entity_id, $pattern)
    if (-not $match.Success -or $match.Groups[1].Value -eq [guid]::Empty.ToString()) {
        throw 'Acknowledged relationship URL/metadata ID is unresolved or outside this organization.'
    }
    return @{ metadata_id = $match.Groups[1].Value; schema = $Entry.schema_name; request = $matches[0] }
}

function Merge-AcknowledgedRelationship($Rows, $Object, $Acknowledgement) {
    if ($Object.MetadataId -ne $Acknowledgement.metadata_id -or
        $Object.SchemaName -cne $Acknowledgement.schema) {
        throw 'Exact relationship response differs from the acknowledged metadata ID/schema.'
    }
    $existing = @($Rows | Where-Object {
        $_.SchemaName -ceq $Acknowledgement.schema -or $_.MetadataId -eq $Acknowledgement.metadata_id
    })
    if ($existing.Count -gt 1 -or ($existing.Count -eq 1 -and
            ($existing[0].MetadataId -ne $Acknowledgement.metadata_id -or
             $existing[0].SchemaName -cne $Acknowledgement.schema))) {
        throw 'Filtered relationship and exact acknowledged identity conflict.'
    }
    if ($existing.Count -eq 0) { $Rows.Add($Object) }
}

function Assert-AuditRepairSelection([string]$SelectedPhase, [string]$LookupId,
        [string]$Snapshot, [string]$Reconciliation) {
    if ($SelectedPhase -ne 'RepairLookupAudit') {
        if ($LookupId -or $Snapshot) { throw 'Audit repair arguments require the separate RepairLookupAudit phase.' }
        return
    }
    $parsedId = [guid]::Empty
    if (-not [guid]::TryParse($LookupId, [ref]$parsedId) -or $parsedId -eq [guid]::Empty -or
        $parsedId.ToString() -cne $LookupId -or -not $Snapshot -or -not $Reconciliation) {
        throw 'Audit repair requires an explicit canonical lookup GUID, reviewed snapshot and acknowledgment receipt.'
    }
}

function Assert-FixedAuditRepairTarget($Request, [string]$SelectedId) {
    $targets = @{
        'cap_sponsorattestation|cap_scopeversionid' = 'cap_businessscopeversion'
        'cap_boarddecision|cap_scopeversionid' = 'cap_businessscopeversion'
        'cap_boarddecision|cap_sponsorattestationid' = 'cap_sponsorattestation'
    }
    $body = $Request.body
    $key = [string]$body.EntityLogicalName + '|' + [string]$body.LogicalName
    $path = "EntityDefinitions(LogicalName='$($body.EntityLogicalName)')/Attributes($SelectedId)"
    if (-not $targets.ContainsKey($key) -or $Request.relative_url -cne $path -or
        $body.MetadataId -cne $SelectedId -or @($body.Targets).Count -ne 1 -or
        $body.Targets[0] -cne $targets[$key] -or $body.IsAuditEnabled.Value -cne $true) {
        throw 'Metadata PUT is outside the three fixed authority lookup repair tuples.'
    }
    if ($key -ceq 'cap_sponsorattestation|cap_scopeversionid' -and
        $SelectedId -cne 'e0e0e0e0-0000-4000-8000-000000000032') {
        throw 'The original sponsor lookup repair metadata ID remains pinned.'
    }
}

function Invoke-LocalCheck([string[]]$Arguments) {
    $output = & python $generator @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $diagnostic = Get-SafeDiagnosticText ($output | Out-String)
        $path = Save-Capture 'offline-assertion-failure' @{
            arguments = $Arguments; safe_diagnostic = $diagnostic
        }
        Add-Event 'offline_assertion_failed' @{ command = $Arguments[0]; diagnostic_file = $path }
        $lastLine = @($diagnostic -split '\r?\n' | Where-Object { $_.Trim() })[-1]
        throw "Offline $($Arguments[0]) assertion failed: $lastLine. Diagnostic: $path"
    }
    Add-Event 'offline_assertion_passed' @{
        command = $Arguments[0]; safe_result = Get-SafeDiagnosticText ($output | Out-String)
    }
}

function Assert-Contexts {
    $script:stage = 'independent-context-verification'
    $cliRaw = & az account show --query '{tenantId:tenantId,id:id}' -o json 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Azure CLI context unavailable.' }
    $cli = $cliRaw | ConvertFrom-Json
    $script:context = Get-AzContext
    if ($cli.tenantId -ne $tenant -or $cli.id -ne $subscription -or
        $context.Tenant.Id -ne $tenant -or $context.Subscription.TenantId -ne $tenant -or
        $context.Subscription.Id -ne $subscription) {
        throw 'CLI/Az tenant or subscription mismatch; no shared context changed.'
    }
    $script:dv = Get-VerifiedHeader $resource
    $script:pa = Get-VerifiedHeader 'https://service.powerapps.com/'
    if ($dv.Authorization -notmatch '^Bearer \S+$' -or $pa.Authorization -notmatch '^Bearer \S+$') {
        throw 'Verified helper did not return usable bearer headers.'
    }
    $who = Get-Dataverse 'WhoAmI'
    $buGuid = [guid]::Empty
    if ($who.UserId -ne $expectedUser -or $who.OrganizationId -ne $expectedOrganization -or
        -not [guid]::TryParse([string]$who.BusinessUnitId, [ref]$buGuid) -or $buGuid -eq [guid]::Empty) {
        throw 'Actual Dataverse organization/caller/business unit mismatch.'
    }
    $buId = $buGuid.ToString()
    if ($script:businessUnit -and $businessUnit -ne $buId) {
        throw 'Actual caller business unit changed during this attempt.'
    }
    $user = Get-Dataverse ("systemusers($expectedUser)?" +
        '$select=systemuserid,azureactivedirectoryobjectid,_businessunitid_value,isdisabled')
    if ($user.systemuserid -ne $expectedUser -or $user.azureactivedirectoryobjectid -ne $actor -or
        $user._businessunitid_value -ne $buId -or $user.isdisabled -cne $false) {
        throw 'Actual setup user identity/business unit is unresolved.'
    }
    $bu = Get-Dataverse ("businessunits($buId)?" + '$select=businessunitid,isdisabled')
    if ($bu.businessunitid -ne $buId -or $bu.isdisabled -cne $false) {
        throw 'Caller business unit is unavailable/disabled.'
    }
    $env = Invoke-RestMethod -Method Get -Headers $pa -Uri (
        "https://api.bap.microsoft.com/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments/$environment" +
        '?api-version=2021-04-01') -TimeoutSec 120 -MaximumRetryCount 0 -MaximumRedirection 0
    if ($env.name -ne $environment -or $env.properties.tenantId -ne $tenant -or
        $env.properties.environmentSku -ne 'Sandbox') {
        throw 'Actual Power Apps token/environment/tenant/Sandbox mismatch.'
    }
    $instanceUrl = [string]$env.properties.linkedEnvironmentMetadata.instanceUrl
    if ($instanceUrl -and $instanceUrl.TrimEnd('/') -ine $resource) {
        throw 'BAP organization URL differs from the fixed Dataverse organization.'
    }
    $script:businessUnit = $buId
    $receipt.actual_business_unit_id = $businessUnit
    Add-Event 'independent_contexts_verified' @{
        tenant_id = $tenant; subscription_id = $subscription; actor_id = $actor
        dataverse_user_id = $who.UserId; organization_id = $who.OrganizationId
        business_unit_id = $businessUnit; bap_environment_id = $env.name
        bap_tenant_id = $env.properties.tenantId; bap_sku = $env.properties.environmentSku
    }
}

function Assert-Solution {
    $script:stage = 'solution-publisher-verification'
    $solutions = Get-Collection $package.preflight.solution
    if ($solutions.value.Count -ne 1 -or $solutions.value[0].uniquename -ne $solutionName -or
        $solutions.value[0].ismanaged -cne $false) {
        throw 'Exactly one existing unmanaged solution is required.'
    }
    $solution = $solutions.value[0]
    $publisherId = [guid]::Empty
    if (-not [guid]::TryParse([string]$solution._publisherid_value, [ref]$publisherId) -or
        $publisherId -eq [guid]::Empty) { throw 'Solution publisher ID is unresolved.' }
    $publisher = Get-Dataverse ("publishers($publisherId)?" +
        '$select=publisherid,uniquename,customizationprefix')
    if ($publisher.publisherid -ne $publisherId.ToString() -or
        $publisher.customizationprefix -ne 'cap') { throw 'Actual solution publisher prefix differs.' }
    $receipt.solution_id = $solution.solutionid
    $receipt.publisher_id = $publisher.publisherid
    Add-Event 'solution_publisher_verified' @{
        solution_id = $solution.solutionid; publisher_id = $publisher.publisherid; prefix = 'cap'
    }
}

function Assert-WriteAllowed($Request) {
    if ($Phase -eq 'InspectRoleDefaults') { throw 'InspectRoleDefaults forbids every native write.' }
    if ($Phase -eq 'RepairRolePrivileges') {
        if (-not $AuthorizeScopedRoleRepair -or -not $roleRepairReservation -or
            -not (Test-Path -LiteralPath $roleRepairReservation -PathType Leaf) -or
            -not $roleRepairReservationSha256 -or
            (Get-FileHash -LiteralPath $roleRepairReservation).Hash.ToLowerInvariant() -cne $roleRepairReservationSha256 -or
            $receipt.cloud_write_attempts -ne 0 -or $Request.method -cne 'POST' -or
            $Request.relative_url -cne "roles($RoleId)/Microsoft.Dynamics.CRM.ReplacePrivilegesRole" -or
            -not $roleRepairRequest -or
            ($Request | ConvertTo-Json -Depth 100 -Compress) -cne
            ($roleRepairRequest | ConvertTo-Json -Depth 100 -Compress)) {
            throw 'Role repair permits only its reserved, explicitly authorized one-role exact replacement once.'
        }
        return
    }
    $path = [string]$Request.relative_url
    if ($Request.method -ceq 'PUT') {
        Assert-FixedAuditRepairTarget $Request $AuditLookupMetadataId
        if ($Phase -ne 'RepairLookupAudit' -or
            -not $AuditLookupMetadataId -or -not $allowedWrites.ContainsKey($path) -or
            ($Request | ConvertTo-Json -Depth 100 -Compress) -cne
            ($allowedWrites[$path] | ConvertTo-Json -Depth 100 -Compress)) {
            throw 'PUT is restricted to the explicitly selected, snapshot-validated lookup audit repair.'
        }
        return
    }
    if ($Request.method -cne 'POST' -or -not $allowedWrites.ContainsKey($path)) {
        throw 'Write request is outside the reviewed metadata/role allowlist.'
    }
    $expected = $allowedWrites[$path]
    if (($Request | ConvertTo-Json -Depth 100 -Compress) -cne
        ($expected | ConvertTo-Json -Depth 100 -Compress)) {
        throw 'Request differs from the integrity-checked generated definition.'
    }
    if ($path -eq 'EntityDefinitions') {
        if ($Phase -ne 'CreateTables') { throw 'Table creation requires its explicit phase.' }
    } elseif ($path -eq 'RelationshipDefinitions') {
        if ($Phase -ne 'CreateRelationships') { throw 'Relationship creation requires its explicit phase.' }
    } elseif ($path -eq 'roles') {
        if ($Phase -ne 'CreateRoles') { throw 'Role creation requires its explicit phase.' }
    } elseif ($path -match '^roles\(([0-9a-f-]{36})\)/Microsoft\.Dynamics\.CRM\.ReplacePrivilegesRole$') {
        if ($Phase -ne 'CreateRoles' -or -not $newRoleIds.Contains($Matches[1])) {
            throw 'Privilege definition is permitted only on a role just created in this attempt.'
        }
    } else { throw 'Forbidden native write endpoint.' }
}

function Send-Once($Request, [string]$Intent) {
    Assert-WriteAllowed $Request
    $headers = @{}
    foreach ($key in $dv.Keys) { $headers[$key] = $dv[$key] }
    foreach ($property in $Request.headers.psobject.Properties) { $headers[$property.Name] = $property.Value }
    $receipt.cloud_write_attempts++
    Add-Event ($Request.method.ToLowerInvariant() + '_started_no_automatic_retry') @{
        intent = $Intent; method = $Request.method; path = $Request.relative_url
        request_body_sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes(($Request.body | ConvertTo-Json -Depth 100 -Compress)))).ToLowerInvariant()
        intended_role_id = $Request.body.roleid
        schema_name = $Request.body.SchemaName
    }
    try {
        $response = Invoke-WebRequest -Method $Request.method -Headers $headers -Uri ($base + $Request.relative_url) `
            -Body ([Text.Encoding]::UTF8.GetBytes(($Request.body | ConvertTo-Json -Depth 100 -Compress))) `
            -TimeoutSec 300 -MaximumRetryCount 0 -MaximumRedirection 0
        if ([int]$response.StatusCode -notin @(200, 201, 204)) { throw 'Unexpected write response status.' }
        if ($Phase -eq 'RepairRolePrivileges' -and [int]$response.StatusCode -ne 204) {
            throw 'Unexpected role replacement response status; HOLD and perform post-GET without retry.'
        }
        $entityId = [string]($response.Headers['OData-EntityId'] | Select-Object -First 1)
        $created = [ordered]@{
            intent = $Intent; path = $Request.relative_url; entity_id = $entityId
            role_id = $Request.body.roleid; schema_name = $Request.body.SchemaName
        }
        if ($Phase -eq 'RepairRolePrivileges') {
            $receipt.role_repair_response = @{
                role_id = $RoleId; path = $Request.relative_url; http_status = [int]$response.StatusCode
                status = 'replacement_response_acknowledged_not_verified'
            }
            Add-Event 'role_replacement_response_requires_exact_readback' $receipt.role_repair_response
        } elseif ($Request.method -ceq 'PUT') {
            $receipt.metadata_update_responses += @{
                path = $Request.relative_url; metadata_id = $Request.body.MetadataId
                intended_change = 'lookup IsAuditEnabled.Value false -> true'
            }
            Add-Event 'put_response_received_not_runtime_audit_proof' $receipt.metadata_update_responses[-1]
        } else {
            $createdIds.Add($created)
            Add-Event 'post_response_received' $created
        }
    } finally { $headers = $null; $response = $null }
}

function Get-CheckedTables([switch]$Complete, [switch]$Relationships) {
    $script:stage = 'table-metadata-readback'
    $value = Get-Collection $package.preflight.tables
    $path = Save-Capture 'table-metadata' $value
    $arguments = @('check-tables', $path)
    if ($Complete) { $arguments += '--readback' }
    if ($Relationships) { $arguments += '--relationships' }
    Invoke-LocalCheck $arguments
    return @{ value = $value; path = $path }
}

function Get-CheckedRelationships([switch]$Complete) {
    $script:stage = 'relationship-metadata-readback'
    $value = Get-Collection $package.preflight.relationships
    $null = Save-Capture 'relationship-metadata-filtered' $value
    $rows = [Collections.Generic.List[object]]::new()
    foreach ($row in $value.value) { $rows.Add($row) }
    foreach ($ack in $acknowledgedRelationships) {
        $object = Get-Dataverse "RelationshipDefinitions($($ack.metadata_id))"
        $objectPath = Save-Capture 'acknowledged-relationship-object' $object
        Invoke-LocalCheck @('check-relationship-object', $objectPath,
            '--schema', $ack.schema, '--metadata-id', $ack.metadata_id)
        $relation = $ack.request.body
        $lookupName = $relation.Lookup.SchemaName.ToLowerInvariant()
        $lookup = Get-Dataverse (
            "EntityDefinitions(LogicalName='$($relation.ReferencingEntity)')/" +
            "Attributes(LogicalName='$lookupName')")
        $lookupPath = Save-Capture 'acknowledged-relationship-lookup' $lookup
        Invoke-LocalCheck @('check-relationship-lookup', $lookupPath, '--schema', $ack.schema)
        Merge-AcknowledgedRelationship $rows $object $ack
    }
    $value = [pscustomobject]@{ value = @($rows.ToArray()) }
    $path = Save-Capture 'relationship-metadata-reconciled' $value
    $arguments = @('check-relationships', $path)
    if ($Complete) { $arguments += '--readback' }
    Invoke-LocalCheck $arguments
    return $value
}

function Assert-Choices($Tables) {
    foreach ($table in @('cap_sponsorattestation', 'cap_boarddecision')) {
        if ($table -in @($Tables.value.value.LogicalName)) {
            $query = $package.preflight.choices.psobject.Properties[$table].Value
            $value = Get-Collection $query
            $path = Save-Capture ($table + '-choices') $value
            Invoke-LocalCheck @('check-choices', $table, $path)
        }
    }
}

function Assert-RoleUnassigned([string]$RoleId) {
    foreach ($navigation in @(
        'systemuserroles_association', 'teamroles_association', 'applicationuserrole', 'application_role'
    )) {
        $members = Get-Collection ("roles($RoleId)/$navigation" + '?$top=1')
        if ($members.value.Count -ne 0) { throw 'Role has an existing user/team/application binding.' }
    }
    $role = Get-Dataverse ("roles($RoleId)?" +
        '$select=roleid,isautoassigned,_roletemplateid_value')
    if ($role.roleid -ne $RoleId -or $role.isautoassigned -ne 0 -or $role._roletemplateid_value) {
        throw 'Role is autoassigned/template-based or identity is unresolved.'
    }
}

function Assert-RolePlan($Plan, [string]$PlansPath, [switch]$Required) {
    $rows = Get-Collection $Plan.preflight
    $path = Save-Capture 'role-identity' $rows
    $arguments = @('check-role', $PlansPath, '--name', $Plan.name, '--role-response', $path)
    if ($rows.value.Count -gt 0) {
        $privileges = Get-Dataverse $Plan.readback_privileges
        $privilegePath = Save-Capture 'role-privileges' $privileges
        $arguments += @('--privileges-response', $privilegePath)
    }
    if ($Required) { $arguments += '--readback' }
    Invoke-LocalCheck $arguments
    if ($rows.value.Count -gt 0) { Assert-RoleUnassigned $Plan.role_id }
    return $rows
}

function Assert-RoleInspectionSelection {
    if ($Phase -in @('InspectRoleDefaults', 'RepairRolePrivileges')) {
        $parsed = [guid]::Empty
        if (-not $ReconcileReceipt -or -not [guid]::TryParse($RoleId, [ref]$parsed) -or
            $parsed -eq [guid]::Empty -or $parsed.ToString() -cne $RoleId -or
            $ReviewedRoleReceiptSha256 -cnotmatch '^[0-9a-f]{64}$') {
            throw 'Role inspection requires an explicit canonical RoleId and reviewed CreateRoles receipt SHA256.'
        }
    } elseif ($RoleId -or $ReviewedRoleReceiptSha256) {
        throw 'Role inspection arguments are only allowed with InspectRoleDefaults.'
    }
    if ($Phase -eq 'RepairRolePrivileges') {
        if (-not $AuthorizeScopedRoleRepair -or -not $ReviewedInspectionReceipt -or
            $ReviewedInspectionReceiptSha256 -cnotmatch '^[0-9a-f]{64}$') {
            throw 'Role repair requires explicit authorization and a reviewed fresh inspection receipt SHA256.'
        }
    } elseif ($AuthorizeScopedRoleRepair -or $ReviewedInspectionReceipt -or $ReviewedInspectionReceiptSha256) {
        throw 'Role repair authorization/inspection arguments require RepairRolePrivileges.'
    }
}

function Get-SelectedRolePlans($Plans, [string[]]$Selection, [string]$SelectedPhase) {
    if ($SelectedPhase -ne 'CreateRoles') {
        if ($Selection.Count -gt 0) { throw 'RoleNames is only permitted with CreateRoles.' }
        return $Plans
    }
    if ($Selection.Count -ne 1) { throw 'CreateRoles requires exactly one explicit RoleNames selection; no automatic continuation.' }
    $matches = @($Plans | Where-Object name -CEQ $Selection[0])
    if ($matches.Count -ne 1) { throw 'RoleNames selection is outside the fixed four-role manifest.' }
    return $matches[0]
}

function Get-AssociationPresenceProof($Response) {
    if ($null -eq $Response -or $Response.error -or $Response.value -isnot [array] -or
        $Response.value.Count -gt 1 -or
        @($Response.value | Where-Object { $null -eq $_ -or $_ -isnot [pscustomobject] }).Count -ne 0 -or
        ($Response.value.Count -eq 0 -and $Response.'@odata.nextLink')) {
        throw 'Association query response is unresolved; never interpret missing/error data as zero.'
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes(
        (ConvertTo-Json -InputObject @($Response.value) -Depth 100 -Compress))
    return [ordered]@{
        query_succeeded = $true; presence = ($Response.value.Count -ne 0)
        returned_count = $Response.value.Count
        total_count = $(if ($Response.value.Count -eq 0) { 0 } else { $null })
        has_next_link = [bool]$Response.'@odata.nextLink'
        sample_sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        personal_rows_retained = $false
        count_boundary = 'At most one row queried; nonzero full counts are unproved. Empty successful response proves zero only at that read.'
    }
}

function Invoke-ReadonlyRoleDefaultsInspection {
    Assert-RoleInspectionSelection
    Assert-Contexts
    Assert-Solution
    $script:stage = 'bind-reviewed-role-creation-receipt'
    $bindingPath = Join-Path $runDirectory ('reviewed-role-inspection-binding-' + [guid]::NewGuid().ToString('N') + '.json')
    Invoke-LocalCheck @('check-role-inspection-ack', $reconcilePath, '--role-id', $RoleId,
        '--business-unit', $businessUnit, '--package-sha256', $receipt.package_sha256,
        '--helper-sha256', $receipt.token_helper_sha256,
        '--reviewed-source-sha256', $ReviewedRoleReceiptSha256, '--output', $bindingPath)
    $binding = Get-Content -LiteralPath $bindingPath -Raw | ConvertFrom-Json
    $receipt.runner_sha256 = (Get-FileHash -LiteralPath $runnerSourcePath).Hash.ToLowerInvariant()
    $receipt.checker_sha256 = (Get-FileHash -LiteralPath $generator).Hash.ToLowerInvariant()
    $receipt.inspected_role_id = $binding.role_id
    $script:stage = 'inspect-acknowledged-role-identity-and-flags'
    try {
        $identity = Get-Dataverse ("roles($RoleId)?" +
            '$select=roleid,name,_businessunitid_value,isautoassigned,_roletemplateid_value')
    } catch { throw 'Role identity query failed; assignment state unresolved. No native error payload retained.' }
    if ($identity.roleid -cne $binding.role_id -or $identity.name -cne $binding.name -or
        $identity._businessunitid_value -cne $binding.business_unit_id) {
        throw 'Acknowledged role identity/name/business unit differs; inspection stopped without writes.'
    }
    $flagsPresent = @($identity.psobject.Properties.Name | Where-Object {
        $_ -cin @('isautoassigned', '_roletemplateid_value')
    }).Count -eq 2
    $flagsResolved = $flagsPresent -and
        ($identity.isautoassigned -is [int] -or $identity.isautoassigned -is [long]) -and
        $identity.isautoassigned -ge 0
    $template = [guid]::Empty
    if ($null -ne $identity._roletemplateid_value -and
        (-not [guid]::TryParse([string]$identity._roletemplateid_value, [ref]$template) -or
         $template -eq [guid]::Empty -or $template.ToString() -cne $identity._roletemplateid_value)) {
        $flagsResolved = $false
    }
    $identityPath = Save-Capture 'inspected-role-identity-flags' ([ordered]@{
        roleid = $identity.roleid; name = $identity.name
        business_unit_id = $identity._businessunitid_value
        isautoassigned = $(if ($identity.isautoassigned -is [int] -or
                $identity.isautoassigned -is [long]) { $identity.isautoassigned } else { $null })
        role_template_id = $(if ($template -ne [guid]::Empty) { $template.ToString() } else { $null })
        flags_resolved = $flagsResolved
    })
    $script:stage = 'inspect-actual-role-privileges-without-definition-repair'
    try {
        $privileges = Get-Dataverse $binding.privileges_query
        if ($privileges.RolePrivileges -isnot [array]) { throw 'Unresolved privileges.' }
        $safePrivileges = @($privileges.RolePrivileges | ForEach-Object {
            $privilege = [guid]::Empty; $unit = [guid]::Empty; $filter = [guid]::Empty
            if (-not [guid]::TryParse([string]$_.PrivilegeId, [ref]$privilege) -or
                $privilege -eq [guid]::Empty -or
                -not [guid]::TryParse([string]$_.BusinessUnitId, [ref]$unit) -or $unit -eq [guid]::Empty -or
                $_.PrivilegeName -cnotmatch '^prv[A-Za-z0-9_]+$' -or
                -not [guid]::TryParse([string]$_.RecordFilterId, [ref]$filter) -or
                $filter.ToString() -cne $_.RecordFilterId -or
                $_.RecordFilterUniqueName -isnot [string] -or
                $_.RecordFilterUniqueName -cnotmatch '^[A-Za-z0-9_.-]{0,256}$' -or
                $_.Depth -cnotin @('Basic', 'Local', 'Deep', 'Global', 0, 1, 2, 3)) {
                throw 'Unresolved privilege metadata.'
            }
            [ordered]@{
                PrivilegeId = $privilege.ToString(); BusinessUnitId = $unit.ToString()
                PrivilegeName = $_.PrivilegeName; Depth = $_.Depth
                RecordFilterId = $filter.ToString(); RecordFilterUniqueName = $_.RecordFilterUniqueName
            }
        })
    } catch { throw 'Role privileges query/shape failed; inspection unresolved. No native error payload retained.' }
    $privilegePath = Save-Capture 'inspected-actual-role-privileges' @{ RolePrivileges = $safePrivileges }
    $proofs = [Collections.Generic.List[object]]::new()
    foreach ($navigation in @(
        'systemuserroles_association', 'teamroles_association', 'applicationuserrole', 'application_role'
    )) {
        $script:stage = 'inspect-role-association-presence'
        $query = "roles($RoleId)/$navigation" + '?$top=1'
        $raw = $null
        try {
            $raw = Get-Dataverse $query
            $proof = Get-AssociationPresenceProof $raw
        } catch {
            $httpStatus = $null
            if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
                $httpStatus = [int]$_.Exception.Response.StatusCode
            } elseif ($_.Exception.StatusCode) {
                $httpStatus = [int]$_.Exception.StatusCode
            }
            $proof = [ordered]@{
                query_succeeded = $false; presence = $null; returned_count = $null; total_count = $null
                sample_sha256 = $null; personal_rows_retained = $false; http_status = $httpStatus
                status = 'unresolved_no_native_error_or_personal_payload_retained'
            }
        } finally { $raw = $null }
        $proof.navigation = $navigation
        $proof.query = $query
        $proof.observed_at = [DateTime]::UtcNow.ToString('o')
        $proofPath = Save-Capture ('role-association-presence-' + $navigation) $proof
        $proof.capture_sha256 = (Get-FileHash -LiteralPath $proofPath).Hash.ToLowerInvariant()
        $proofs.Add($proof)
    }
    $sourceUnchanged = (Get-FileHash -LiteralPath $reconcilePath).Hash.ToLowerInvariant() -ceq $ReviewedRoleReceiptSha256
    $resolved = $sourceUnchanged -and $flagsResolved -and
        @($proofs | Where-Object { -not $_.query_succeeded }).Count -eq 0
    $zero = $resolved -and $identity.isautoassigned -eq 0 -and
        $null -eq $identity._roletemplateid_value -and @($proofs | Where-Object presence).Count -eq 0
    $summary = [ordered]@{
        role_id = $RoleId; source_receipt_sha256 = $binding.source_receipt_sha256
        identity_capture_sha256 = (Get-FileHash -LiteralPath $identityPath).Hash.ToLowerInvariant()
        privilege_capture_sha256 = (Get-FileHash -LiteralPath $privilegePath).Hash.ToLowerInvariant()
        association_proofs = @($proofs.ToArray()); assignment_queries_resolved = $resolved
        source_receipt_unchanged = $sourceUnchanged
        zero_assignments_observed = $zero; personal_rows_retained = $false
        consistency_boundary = 'Sequential point-in-time reads, not an atomic snapshot or a durable guarantee against other actors.'
        default_privilege_origin = 'unknown'; default_privilege_removability = 'unknown'
        definition_validated = $false; repair_authorized = $false; native_authorization_complete = $false
    }
    $summaryPath = Save-Capture 'role-defaults-readonly-inspection-summary' $summary
    $receipt.role_defaults_inspection = $summary
    $receipt.role_inspection_summary_sha256 = (Get-FileHash -LiteralPath $summaryPath).Hash.ToLowerInvariant()
    $receipt.role_inspection_last = @{
        identity = $identityPath; privileges = $privilegePath; summary = $summaryPath
    }
    if (-not $resolved) { throw 'Role assignment inspection unresolved; review sanitized captures. No writes or repair.' }
    if (-not $zero) { throw 'Role associations/autoassignment/template detected; explicit review required. No writes or repair.' }
    Add-Event 'role_defaults_inspected_readonly_review_required' @{
        role_id = $RoleId; zero_assignments_observed = $true; definition_validated = $false
    }
}

function Invoke-ExplicitRolePrivilegeRepair {
    Assert-RoleInspectionSelection
    $inspectionPath = [IO.Path]::GetFullPath($ReviewedInspectionReceipt)
    if (-not $inspectionPath.StartsWith($runsRoot, [StringComparison]::OrdinalIgnoreCase) -or
        [IO.Path]::GetFileName($inspectionPath) -cne 'receipt.json') {
        throw 'Reviewed inspection must be a preserved receipt inside the fixed runs directory.'
    }
    $roleRepairReservation = Join-Path $packageDirectory ("role-privilege-repair-$RoleId.reservation.json")
    if (Test-Path -LiteralPath $roleRepairReservation) {
        throw 'Role repair reservation already consumed; no replay, retry or automatic reset.'
    }
    $checkArguments = @('check-role-repair', $inspectionPath,
        '--inspection-sha256', $ReviewedInspectionReceiptSha256,
        '--creation-receipt', $reconcilePath, '--creation-sha256', $ReviewedRoleReceiptSha256,
        '--role-id', $RoleId, '--business-unit', $businessUnit,
        '--package-sha256', $receipt.package_sha256, '--helper-sha256', $receipt.token_helper_sha256,
        '--runner-sha256', (Get-FileHash -LiteralPath $runnerSourcePath).Hash.ToLowerInvariant(),
        '--checker-sha256', (Get-FileHash -LiteralPath $generator).Hash.ToLowerInvariant())
    # Two independent fresh snapshots surround the durable, non-reusable reservation.
    # Neither these reads nor the local lock is an atomic Dataverse compare-and-swap.
    Invoke-ReadonlyRoleDefaultsInspection
    $snapshot = $receipt.role_inspection_last
    Invoke-LocalCheck ($checkArguments + @('--identity', $snapshot.identity,
        '--privileges', $snapshot.privileges, '--summary', $snapshot.summary))
    $tables = Get-CheckedTables -Complete -Relationships
    $null = Get-CheckedRelationships -Complete
    $plansPath = Join-Path $runDirectory 'role-repair-plans.json'
    Invoke-LocalCheck @('resolve-roles', $tables.path, '--business-unit', $businessUnit, '--output', $plansPath)
    $matching = @(Get-Content -LiteralPath $plansPath -Raw | ConvertFrom-Json |
        Where-Object role_id -CEQ $RoleId)
    if ($matching.Count -ne 1) { throw 'Selected role has no unique current manifest privilege plan.' }
    $roleRepairRequest = $matching[0].replace_only_on_new_unassigned_role
    $intent = @{
        role_id = $RoleId; explicitly_authorized = $true
        reviewed_inspection_receipt_sha256 = $ReviewedInspectionReceiptSha256
        creation_receipt_sha256 = $ReviewedRoleReceiptSha256
        request = $roleRepairRequest; status = 'reserved_consumed_before_network_attempt'
        concurrency_boundary = 'Full reviewed snapshots plus fresh unassigned reads are NOT atomic against other makers; serialize external authoring.'
        default_privilege_origin = 'unknown'; default_privilege_removability = 'unknown'
    }
    $intentPath = Save-Capture 'one-role-replacement-intent' $intent
    $script:stage = 'consume-durable-one-role-repair-reservation'
    $receipt.role_repair_reservation = $roleRepairReservation
    Write-NewJson $roleRepairReservation @{
        role_id = $RoleId; state = 'consumed_no_automatic_reuse'
        intent_path = $intentPath; intent_sha256 = (Get-FileHash -LiteralPath $intentPath).Hash.ToLowerInvariant()
        reviewed_inspection_receipt_sha256 = $ReviewedInspectionReceiptSha256
        reserved_at = [DateTime]::UtcNow.ToString('o')
    }
    $roleRepairReservationSha256 = (Get-FileHash -LiteralPath $roleRepairReservation).Hash.ToLowerInvariant()
    $receipt.role_repair_reservation_sha256 = $roleRepairReservationSha256
    $receipt.reviewed_inspection_receipt_sha256 = $ReviewedInspectionReceiptSha256
    Invoke-ReadonlyRoleDefaultsInspection
    $snapshot = $receipt.role_inspection_last
    Invoke-LocalCheck ($checkArguments + @('--identity', $snapshot.identity,
        '--privileges', $snapshot.privileges, '--summary', $snapshot.summary))
    $script:stage = 'explicit-one-role-replacement-once'
    $postUncertain = $false
    try { Send-Once $roleRepairRequest 'explicit-authorized-one-role-privilege-replacement' } catch {
        $postUncertain = $true
        $receipt.role_repair_response = @{
            status = 'HOLD_uncertain_POST_no_retry'; role_id = $RoleId
            safe_exception_type = $_.Exception.GetType().Name
        }
        Add-Event 'role_replacement_uncertain_no_retry' $receipt.role_repair_response
    }
    $receipt.role_repair_post_get_attempted = $true
    $script:stage = 'mandatory-post-replacement-readback'
    try {
        Invoke-ReadonlyRoleDefaultsInspection
        $snapshot = $receipt.role_inspection_last
        Invoke-LocalCheck ($checkArguments + @('--identity', $snapshot.identity,
            '--privileges', $snapshot.privileges, '--summary', $snapshot.summary,
            '--post', '--plans', $plansPath))
    } catch {
        $receipt.role_repair_result = 'HOLD_post_readback_failed_or_extra_privileges'
        throw 'Role repair HOLD: exact identity/privilege/depth/unassigned post-readback failed; no retry.'
    }
    if ($postUncertain) {
        $receipt.role_repair_result = 'HOLD_POST_uncertain_even_if_readback_matches'
        throw 'Role repair HOLD: POST response uncertain; post-GET preserved, reservation consumed, no retry.'
    }
    $receipt.role_repair_result = 'exact_table_only_privileges_and_unassigned_readback_verified'
}

function Invoke-ExplicitLookupAuditRepair {
    $script:stage = 'explicit-lookup-audit-repair-preflight'
    $snapshotPath = [IO.Path]::GetFullPath($AuditRepairSnapshot)
    if (-not $snapshotPath.StartsWith($runsRoot, [StringComparison]::OrdinalIgnoreCase) -or
        -not (Test-Path -LiteralPath $snapshotPath -PathType Leaf)) {
        throw 'Audit repair snapshot must be a preserved metadata capture inside the fixed runs directory.'
    }
    $snapshot = Get-Content -LiteralPath $snapshotPath -Raw | ConvertFrom-Json
    if ($snapshot.MetadataId -cne $AuditLookupMetadataId) { throw 'Snapshot differs from the selected lookup GUID.' }
    $targetTable = [string]$snapshot.EntityLogicalName
    $fixedRequests = @($package.ordered_relationship_requests | Where-Object {
        $_.body.ReferencingEntity -ceq $targetTable -and
        $_.body.Lookup.SchemaName.ToLowerInvariant() -ceq $snapshot.LogicalName
    })
    if ($fixedRequests.Count -ne 1) { throw 'Snapshot is outside the three reviewed authority lookup tuples.' }
    $schema = $fixedRequests[0].body.SchemaName
    $ack = @($acknowledgedRelationships | Where-Object { $_.schema -ceq $schema })
    if ($ack.Count -ne 1) { throw 'Repair requires that exact lookup tuple''s acknowledged relationship receipt.' }
    $relationshipId = $ack[0].metadata_id
    Assert-Contexts
    Assert-Solution
    $table = Get-Dataverse ("EntityDefinitions(LogicalName='$targetTable')?" +
        '$select=MetadataId,LogicalName,IsAuditEnabled')
    if ($table.MetadataId -ne $fixedTableMetadataIds[$targetTable] -or
        $table.LogicalName -cne $targetTable -or $table.IsAuditEnabled.Value -cne $true) {
        throw 'Audit repair table identity or required table auditing differs.'
    }
    $relation = Get-Dataverse "RelationshipDefinitions($relationshipId)"
    $relationPath = Save-Capture 'audit-repair-relationship' $relation
    Invoke-LocalCheck @('check-relationship-object', $relationPath, '--schema', $schema,
        '--metadata-id', $relationshipId)
    $lookupPath = "EntityDefinitions(LogicalName='$targetTable')/Attributes($AuditLookupMetadataId)"
    $current = Get-Dataverse $lookupPath
    $currentPath = Save-Capture 'audit-repair-current-lookup' $current
    $planPath = Join-Path $runDirectory 'lookup-audit-repair-plan.json'
    Invoke-LocalCheck @('prepare-lookup-audit-repair', $snapshotPath, '--current', $currentPath,
        '--output', $planPath, '--relationship', $relationPath, '--lookup-metadata-id', $AuditLookupMetadataId)
    $receipt.audit_repair_snapshot_sha256 = (Get-FileHash -LiteralPath $snapshotPath).Hash.ToLowerInvariant()
    $receipt.audit_activation_gate = 'No PublishXml authorized. Definition readback is not effective auditing proof.'
    Assert-Contexts
    Assert-Solution
    $latest = Get-Dataverse $lookupPath
    $latestPath = Save-Capture 'audit-repair-immediate-prewrite-lookup' $latest
    $finalPlanPath = Join-Path $runDirectory 'lookup-audit-repair-final-plan.json'
    Invoke-LocalCheck @('prepare-lookup-audit-repair', $snapshotPath, '--current', $latestPath,
        '--output', $finalPlanPath, '--relationship', $relationPath, '--lookup-metadata-id', $AuditLookupMetadataId)
    $plan = Get-Content -LiteralPath $finalPlanPath -Raw | ConvertFrom-Json
    $request = $plan.request
    $allowedWrites[$request.relative_url] = $request
    $script:stage = 'explicit-single-lookup-audit-definition-put'
    Send-Once $request 'enable-only-explicitly-selected-authority-lookup-audit-definition'
    $readback = Get-Dataverse $lookupPath
    $readbackPath = Save-Capture 'audit-repair-lookup-readback' $readback
    Invoke-LocalCheck @('check-lookup-audit-repair', $readbackPath, '--snapshot', $snapshotPath,
        '--relationship', $relationPath, '--lookup-metadata-id', $AuditLookupMetadataId)
}

try {
    Set-Location -LiteralPath $project
    if (-not (Test-Path -LiteralPath $packageDirectory -PathType Container)) {
        throw 'The fixed reviewed package directory does not exist.'
    }
    $lock = [IO.File]::Open($lockPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    $runName = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffffffZ') + '-' + [guid]::NewGuid().ToString('N')
    $runDirectory = Join-Path $project ('.local-data\native-authority-runs\' + $runName)
    [IO.Directory]::CreateDirectory($runDirectory) | Out-Null
    $journal = [IO.File]::Open((Join-Path $runDirectory 'events.jsonl'),
        [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    Write-NewJson (Join-Path $runDirectory 'attempt.json') $receipt
    $stage = 'local-package-integrity'
    $validation = @'
import hashlib, json, pathlib, sys
root, folder = map(pathlib.Path, sys.argv[1:])
sys.path[:0] = [str(root / "power-platform" / "generators"), str(root / "discovery")]
import prepare_native_authority_backend as m
manifest = m.strict_json((folder / "file-integrity.json").read_text(encoding="utf-8-sig"))
names = {"authoring-package.json"} | {f"{i:02d}-request.json" for i in range(1, 7)}
m.require(set(manifest) == names, "Unexpected integrity-manifest members")
for name, digest in manifest.items():
    m.require(hashlib.sha256((folder / name).read_bytes()).hexdigest() == digest, "Package hash differs")
actual = m.strict_json((folder / "authoring-package.json").read_text(encoding="utf-8-sig"))
expected = m.authoring_package()
for key in ("tenant_id", "environment_id", "solution", "publisher_prefix", "source_bot_allowlist",
            "business_rows", "ordered_table_requests", "ordered_relationship_requests",
            "role_requests", "preflight"):
    m.require(actual.get(key) == expected[key], "Generated package scope/request differs: " + key)
requests = actual["ordered_table_requests"] + actual["ordered_relationship_requests"]
for index, request in enumerate(requests, 1):
    m.require(m.strict_json((folder / f"{index:02d}-request.json").read_text(encoding="utf-8-sig"))
              == request, "Request file differs from reviewed package")
'@
    $validationOutput = & python -c $validation $project $packageDirectory 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw ('Local package integrity/scope validation failed: ' +
            (Get-SafeDiagnosticText ($validationOutput | Out-String)))
    }
    $package = Get-Content -LiteralPath (Join-Path $packageDirectory 'authoring-package.json') -Raw |
        ConvertFrom-Json
    $selectedRequests = @(Get-SelectedTableRequests $package.ordered_table_requests $TableNames $Phase)
    $selectedRelationshipRequests = @(Get-SelectedRelationshipRequests `
        $package.ordered_relationship_requests $RelationshipNames $Phase)
    Assert-AuditRepairSelection $Phase $AuditLookupMetadataId $AuditRepairSnapshot $ReconcileReceipt
    Assert-RoleInspectionSelection
    if ($Phase -eq 'CreateRoles') {
        $null = Get-SelectedRolePlans @($package.role_requests.psobject.Properties | ForEach-Object {
            [pscustomobject]@{ name = $_.Name }
        }) $RoleNames $Phase
    } elseif ($RoleNames.Count -gt 0) { throw 'RoleNames is only permitted with CreateRoles.' }
    $receipt.package_sha256 = (Get-FileHash (Join-Path $packageDirectory 'authoring-package.json')).Hash.ToLowerInvariant()
    if ($ReconcileReceipt) {
        $reconcilePath = [IO.Path]::GetFullPath($ReconcileReceipt)
        $runsRoot = [IO.Path]::GetFullPath((Join-Path $project '.local-data\native-authority-runs')) +
            [IO.Path]::DirectorySeparatorChar
        if (-not $reconcilePath.StartsWith($runsRoot, [StringComparison]::OrdinalIgnoreCase) -or
            [IO.Path]::GetFileName($reconcilePath) -cne 'receipt.json') {
            throw 'Reconciliation must read a preserved receipt inside the fixed local runs directory.'
        }
        $prior = Get-Content -LiteralPath $reconcilePath -Raw | ConvertFrom-Json
        if ($prior.tenant_id -ne $tenant -or $prior.environment_id -ne $environment -or
            $prior.subscription_id -ne $subscription -or $prior.expected_actor_id -ne $actor -or
            $prior.expected_dataverse_user_id -ne $expectedUser -or
            $prior.expected_organization_id -ne $expectedOrganization -or
            $prior.package_sha256 -cne $receipt.package_sha256) {
            throw 'Reconciliation receipt target/package differs.'
        }
        $ackEntries = if ($prior.acknowledged_relationships) {
            @($prior.acknowledged_relationships)
        } else { @($prior.created_ids | Where-Object path -EQ 'RelationshipDefinitions') }
        foreach ($entry in $ackEntries) {
            $ack = Get-AcknowledgedRelationship $entry $package.ordered_relationship_requests $base
            if (@($acknowledgedRelationships | Where-Object {
                $_.schema -eq $ack.schema -or $_.metadata_id -eq $ack.metadata_id
            }).Count -ne 0) { throw 'Duplicate/conflicting acknowledged relationship identities.' }
            $acknowledgedRelationships.Add($ack)
        }
        if ($acknowledgedRelationships.Count -eq 0 -and $Phase -notin @('InspectRoleDefaults', 'RepairRolePrivileges')) {
            throw 'Receipt contains no acknowledged relationship creation.'
        }
        $receipt.reconciliation_source_receipt = $reconcilePath
        $receipt.reconciliation_source_sha256 = (Get-FileHash -LiteralPath $reconcilePath).Hash.ToLowerInvariant()
        if ($Phase -in @('InspectRoleDefaults', 'RepairRolePrivileges') -and
            $receipt.reconciliation_source_sha256 -cne $ReviewedRoleReceiptSha256) {
            throw 'Reviewed role source receipt hash differs; no native inspection attempted.'
        }
    }
    $helperPath = Join-Path $project 'power-platform\scripts\VerifiedHeader.ps1'
    $tokens = $null; $parseErrors = $null
    $helperAst = [Management.Automation.Language.Parser]::ParseFile($helperPath, [ref]$tokens, [ref]$parseErrors)
    $helpers = @($helperAst.FindAll({
        param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Get-VerifiedHeader'
    }, $true))
    if ($parseErrors.Count -ne 0 -or $helpers.Count -ne 1) { throw 'Verified token AST helper unresolved.' }
    . ([scriptblock]::Create($helpers[0].Extent.Text))
    $receipt.token_helper_sha256 = (Get-FileHash -LiteralPath $helperPath).Hash.ToLowerInvariant()
    if ($Phase -in @('InspectRoleDefaults', 'RepairRolePrivileges') -and
        $prior.token_helper_sha256 -cne $receipt.token_helper_sha256) {
        throw 'Reviewed role receipt token-helper binding differs; no native inspection attempted.'
    }
    Assert-Contexts
    Assert-Solution
    if ($Phase -eq 'RepairRolePrivileges') {
        Invoke-ExplicitRolePrivilegeRepair
        $receipt.status = 'phase_completed_authoring_only'
    } elseif ($Phase -eq 'InspectRoleDefaults') {
        Invoke-ReadonlyRoleDefaultsInspection
        $receipt.status = 'phase_completed_authoring_only'
    } elseif ($Phase -eq 'RepairLookupAudit') {
        Invoke-ExplicitLookupAuditRepair
        $receipt.status = 'phase_completed_authoring_only'
        Add-Event 'audit_definition_repair_complete_activation_unproved' @{
            lookup_metadata_id = $AuditLookupMetadataId; publication_requests = 0
        }
    } else {
    $stage = 'initial-metadata-preflight'
    if ($acknowledgedRelationships.Count -gt 0) {
        $null = Get-CheckedRelationships
    }
    $tables = Get-CheckedTables
    $receipt.reconciled_existing_tables = @($tables.value.value | ForEach-Object {
        @{ logical_name = $_.LogicalName; metadata_id = $_.MetadataId }
    })
    $receipt.reconciled_absent_tables = @($approvedTableNames |
        Where-Object { $_ -notin @($tables.value.value.LogicalName) })
    if ($Phase -eq 'CreateTables' -and @($TableNames |
            Where-Object { $_ -notin $receipt.reconciled_absent_tables }).Count -ne 0) {
        throw 'Selection includes an existing table; reconcile read-only and select only still-absent tables.'
    }
    $relations = Get-CheckedRelationships
    $receipt.reconciled_existing_relationships = @($relations.value | ForEach-Object {
        @{ schema_name = $_.SchemaName; metadata_id = $_.MetadataId }
    })
    $receipt.reconciled_absent_relationships = @($package.ordered_relationship_requests.body.SchemaName |
        Where-Object { $_ -notin @($relations.value.SchemaName) })
    if ($Phase -eq 'CreateRelationships' -and @($RelationshipNames |
            Where-Object { $_ -notin $receipt.reconciled_absent_relationships }).Count -ne 0) {
        throw 'Relationship selection includes an existing/acknowledged object; no replay/overwrite.'
    }
    Assert-Choices $tables

    if ($Phase -eq 'CreateTables') {
        foreach ($request in $selectedRequests) {
            Assert-Contexts
            Assert-Solution
            $stage = 'fresh-table-absence-check'
            $tables = Get-CheckedTables
            $logical = $request.body.SchemaName.ToLowerInvariant()
            $schema = $request.body.SchemaName
            $entitySet = $request.body.EntitySetName
            $collision = Get-Collection ("EntityDefinitions?" +
                '$select=MetadataId,LogicalName,SchemaName,EntitySetName&$filter=' +
                "(LogicalName eq '$logical') or (SchemaName eq '$schema') or (EntitySetName eq '$entitySet')")
            if ($collision.value.Count -gt 0) {
                throw "Selected table $logical already exists or has a name collision; no replay/overwrite."
            }
            $allowedWrites['EntityDefinitions'] = $request
            $stage = 'create-one-table'
            Send-Once $request $logical
            $tables = Get-CheckedTables
            if ($logical -notin @($tables.value.value.LogicalName)) { throw 'Created table not read back.' }
        }
        $tables = Get-CheckedTables
        Assert-Choices $tables
    } elseif ($Phase -eq 'CreateRelationships') {
        $tables = Get-CheckedTables -Complete
        foreach ($request in $selectedRelationshipRequests) {
            Assert-Contexts
            Assert-Solution
            $stage = 'fresh-relationship-absence-check'
            $relations = Get-CheckedRelationships
            $schema = $request.body.SchemaName
            $collision = @($relations.value | Where-Object SchemaName -EQ $schema)
            if ($collision.Count -gt 0) {
                throw 'Selected relationship already exists; no replay/overwrite.'
            }
            $target = $request.body.ReferencingEntity
            $lookup = $request.body.Lookup.SchemaName
            $logical = $lookup.ToLowerInvariant()
            $attributes = Get-Collection ("EntityDefinitions(LogicalName='$target')/Attributes?" +
                '$select=MetadataId,LogicalName,SchemaName&$filter=' +
                "(LogicalName eq '$logical') or (SchemaName eq '$lookup')")
            if ($attributes.value.Count -ne 0) { throw 'Lookup exists without the exact reviewed relationship.' }
            $allowedWrites['RelationshipDefinitions'] = $request
            $stage = 'create-one-relationship'
            Send-Once $request $schema
            $ack = Get-AcknowledgedRelationship $createdIds[-1] $package.ordered_relationship_requests $base
            $acknowledgedRelationships.Add($ack)
            $relations = Get-CheckedRelationships
            if ($schema -notin @($relations.value.SchemaName)) { throw 'Created relationship not read back.' }
        }
        $relations = Get-CheckedRelationships
        $tables = Get-CheckedTables -Complete -Relationships:($relations.value.Count -eq 3)
        Assert-Choices $tables
    } elseif ($Phase -in @('CreateRoles', 'Readback')) {
        $tables = Get-CheckedTables -Complete -Relationships
        $relations = Get-CheckedRelationships -Complete
        Assert-Choices $tables
        $plansPath = Join-Path $runDirectory 'role-plans.json'
        Invoke-LocalCheck @('resolve-roles', $tables.path, '--business-unit', $businessUnit,
            '--output', $plansPath)
        $plans = @(Get-Content -LiteralPath $plansPath -Raw | ConvertFrom-Json)
        $selectedRolePlans = @(Get-SelectedRolePlans $plans $RoleNames $Phase)
        foreach ($plan in $selectedRolePlans) {
            Assert-Contexts
            Assert-Solution
            $stage = 'fresh-role-name-id-check'
            $rows = Assert-RolePlan $plan $plansPath -Required:($Phase -eq 'Readback')
            if ($rows.value.Count -gt 0) {
                if ($Phase -eq 'CreateRoles') { throw 'Selected role already exists; no overwrite, replay or implicit skip.' }
                Add-Event 'existing_exact_unassigned_role_skipped_no_write' @{
                    role_id = $plan.role_id; name = $plan.name
                }
                continue
            }
            if ($Phase -ne 'CreateRoles') { throw 'Readback cannot create a missing role.' }
            $allowedWrites['roles'] = $plan.create
            $stage = 'create-one-unassigned-role'
            Send-Once $plan.create $plan.name
            $null = $newRoleIds.Add($plan.role_id)
            Assert-Contexts
            Assert-Solution
            $stage = 'verify-just-created-role-before-definition'
            $identity = Get-Collection $plan.preflight
            if ($identity.value.Count -ne 1 -or $identity.value[0].roleid -ne $plan.role_id -or
                $identity.value[0].name -ne $plan.name -or
                $identity.value[0]._businessunitid_value -ne $businessUnit) {
                throw 'Just-created role identity/name/BU readback differs.'
            }
            Assert-RoleUnassigned $plan.role_id
            $initialPrivileges = Get-Dataverse $plan.readback_privileges
            $null = Save-Capture 'just-created-role-initial-privileges' $initialPrivileges
            if ($initialPrivileges.RolePrivileges -isnot [array] -or
                $initialPrivileges.RolePrivileges.Count -ne 0) {
                throw 'Just-created role has unexpected default privileges; stop for explicit review.'
            }
            $replace = $plan.replace_only_on_new_unassigned_role
            $allowedWrites[$replace.relative_url] = $replace
            $stage = 'define-new-unassigned-role-privileges-once'
            Send-Once $replace $plan.name
            $null = Assert-RolePlan $plan $plansPath -Required
        }
    }
    $receipt.status = 'phase_completed_authoring_only'
    Add-Event 'phase_complete' @{ phase = $Phase; cloud_write_attempts = $receipt.cloud_write_attempts }
    }
} catch {
    $failure = $_
    $receipt.status = 'stopped_reconcile_before_any_new_attempt'
    $httpStatus = 0
    if ($failure.Exception.Response -and $failure.Exception.Response.StatusCode) {
        $httpStatus = [int]$failure.Exception.Response.StatusCode
    }
    $receipt.error = @{
        stage = $stage; type = $failure.Exception.GetType().Name; http_status = $httpStatus
        message = Get-SafeDiagnosticText $failure.Exception.Message
        fully_qualified_error_id = Get-SafeDiagnosticText $failure.FullyQualifiedErrorId
        script_line_number = $failure.InvocationInfo.ScriptLineNumber
    }
    if ($failure.ErrorDetails.Message) {
        try {
            $nativeError = $failure.ErrorDetails.Message | ConvertFrom-Json
            if ($nativeError.error.code -is [string]) {
                $receipt.error.native_code = Get-SafeDiagnosticText $nativeError.error.code
            }
            if ($nativeError.error.message -is [string]) {
                $receipt.error.native_message = Get-SafeDiagnosticText $nativeError.error.message
            }
        } catch { }
    }
    if ($journal) { Add-Event 'stopped_no_retry_no_cleanup' $receipt.error }
} finally {
    $receipt.finished_at = [DateTime]::UtcNow.ToString('o')
    $receipt.created_ids = @($createdIds.ToArray())
    $receipt.acknowledged_relationships = @($acknowledgedRelationships | ForEach-Object {
        @{ path = 'RelationshipDefinitions'; schema_name = $_.schema
           entity_id = $base + "RelationshipDefinitions($($_.metadata_id))" }
    })
    if ($runDirectory) { Write-NewJson (Join-Path $runDirectory 'receipt.json') $receipt }
    if ($journal) { $journal.Dispose() }
    if ($lock) {
        $lock.Dispose()
        [IO.File]::Delete($lockPath)
    }
    $dv = $null; $pa = $null; $context = $null
    Set-Location -LiteralPath $previousLocation.Path
}
if ($receipt.status -ne 'phase_completed_authoring_only') {
    throw "Native authority authoring stopped at ${stage}: $($receipt.error.message). Inspect $runDirectory; no automatic retry."
}
[pscustomobject]@{
    Phase = $Phase; Status = $receipt.status; ReceiptDirectory = $runDirectory
    CloudWriteAttempts = $receipt.cloud_write_attempts; NativeAuthorityEnforcementComplete = $false
}
