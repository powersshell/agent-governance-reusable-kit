#requires -Version 7.0
<#
Offline parser and pure-function fixtures only. Does not execute the runner,
its authentication helpers, Azure CLI, Az cmdlets or any network operation.
#>
$ErrorActionPreference = 'Stop'
$path = Join-Path $PSScriptRoot 'Invoke-NativeAuthorityAuthoring.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
if ($errors.Count -ne 0) { throw ($errors | Out-String) }
foreach ($name in @('Assert-Collection', 'Assert-WriteAllowed', 'Write-NewJson',
        'Get-SafeDiagnosticText', 'Get-SelectedTableRequests', 'Invoke-LocalCheck',
        'Get-SelectedRelationshipRequests', 'Get-AcknowledgedRelationship',
        'Merge-AcknowledgedRelationship', 'Get-CheckedRelationships', 'Assert-AuditRepairSelection',
        'Invoke-ExplicitLookupAuditRepair', 'Send-Once', 'Assert-FixedAuditRepairTarget',
        'Assert-RolePlan', 'Assert-RoleUnassigned', 'Assert-RoleInspectionSelection',
        'Get-AssociationPresenceProof', 'Invoke-ReadonlyRoleDefaultsInspection',
        'Get-SelectedRolePlans', 'Invoke-ExplicitRolePrivilegeRepair')) {
    $functions = @($ast.FindAll({
        param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true))
    if ($functions.Count -ne 1) { throw "Pure fixture function missing: $name" }
    . ([scriptblock]::Create($functions[0].Extent.Text))
}
$tests = 0
function Expect-Rejection([scriptblock]$Action) {
    $rejected = $false
    try { & $Action } catch { $rejected = $true }
    if (-not $rejected) { throw 'Expected guard rejection.' }
    $script:tests++
}
Assert-Collection ([pscustomobject]@{ value = @() })
$tests++
Expect-Rejection { Assert-Collection $null }
Expect-Rejection { Assert-Collection ([pscustomobject]@{ error = '403' }) }
Expect-Rejection { Assert-Collection ([pscustomobject]@{ value = @(); '@odata.nextLink' = 'next' }) }
$allowedWrites = @{}
$newRoleIds = [Collections.Generic.HashSet[string]]::new()
$request = [pscustomobject]@{
    method = 'POST'; relative_url = 'EntityDefinitions'
    headers = [pscustomobject]@{}; body = [pscustomobject]@{ SchemaName = 'cap_Test' }
}
$allowedWrites['EntityDefinitions'] = $request
$Phase = 'Preflight'
Expect-Rejection { Assert-WriteAllowed $request }
$Phase = 'Readback'
Expect-Rejection { Assert-WriteAllowed $request }
$Phase = 'CreateTables'
Assert-WriteAllowed $request
$tests++
$changed = $request | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$changed.body.SchemaName = 'cap_Changed'
Expect-Rejection { Assert-WriteAllowed $changed }
$changed = $request | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$changed.method = 'PATCH'
Expect-Rejection { Assert-WriteAllowed $changed }
foreach ($target in @('PublishXml', 'cap_boarddecisions', 'systemusers(id)/systemuserroles_association/$ref')) {
    $forbidden = [pscustomobject]@{ method = 'POST'; relative_url = $target; body = @{} }
    $allowedWrites[$target] = $forbidden
    Expect-Rejection { Assert-WriteAllowed $forbidden }
}
$Phase = 'CreateRoles'
$id = '11111111-2222-4333-8444-555555555555'
$replace = [pscustomobject]@{
    method = 'POST'; relative_url = "roles($id)/Microsoft.Dynamics.CRM.ReplacePrivilegesRole"
    body = @{ Privileges = @() }
}
$allowedWrites[$replace.relative_url] = $replace
Expect-Rejection { Assert-WriteAllowed $replace }
$null = $newRoleIds.Add($id)
Assert-WriteAllowed $replace
$tests++
$Phase = 'CreateTables'
Expect-Rejection { Assert-WriteAllowed $replace }
Expect-Rejection {
    Assert-AuditRepairSelection 'Preflight' 'e0e0e0e0-0000-4000-8000-000000000032' 'snapshot.json' 'receipt.json'
}
Expect-Rejection { Assert-AuditRepairSelection 'RepairLookupAudit' '' 'snapshot.json' 'receipt.json' }
Expect-Rejection {
    Assert-AuditRepairSelection 'RepairLookupAudit' 'e0e0e0e0-0000-4000-8000-000000000032' '' 'receipt.json'
}
Assert-AuditRepairSelection 'RepairLookupAudit' 'e0e0e0e0-0000-4000-8000-000000000032' 'snapshot.json' 'receipt.json'
$tests++
$auditRequest = [pscustomobject]@{
    method = 'PUT'
    relative_url = "EntityDefinitions(LogicalName='cap_sponsorattestation')/Attributes(e0e0e0e0-0000-4000-8000-000000000032)"
    body = @{
        IsAuditEnabled = @{ Value = $true }; MetadataId = 'e0e0e0e0-0000-4000-8000-000000000032'
        EntityLogicalName = 'cap_sponsorattestation'; LogicalName = 'cap_scopeversionid'
        Targets = @('cap_businessscopeversion')
    }
}
$allowedWrites[$auditRequest.relative_url] = $auditRequest
$Phase = 'Preflight'
$AuditLookupMetadataId = 'e0e0e0e0-0000-4000-8000-000000000032'
Expect-Rejection { Assert-WriteAllowed $auditRequest }
$Phase = 'RepairLookupAudit'
Assert-WriteAllowed $auditRequest
$tests++
$changedAudit = $auditRequest | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$changedAudit.body.IsAuditEnabled.Value = $false
Expect-Rejection { Assert-WriteAllowed $changedAudit }
$changedAudit = $auditRequest | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$changedAudit.relative_url = "EntityDefinitions(LogicalName='cap_boarddecision')/Attributes(e0e0e0e0-0000-4000-8000-000000000032)"
$allowedWrites[$changedAudit.relative_url] = $changedAudit
Expect-Rejection { Assert-WriteAllowed $changedAudit }
Expect-Rejection { Assert-WriteAllowed $request }
$futureId = '11111111-2222-4333-8444-555555555555'
$futureAudit = $auditRequest | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$futureAudit.relative_url = "EntityDefinitions(LogicalName='cap_boarddecision')/Attributes($futureId)"
$futureAudit.body.EntityLogicalName = 'cap_boarddecision'
$futureAudit.body.MetadataId = $futureId
Assert-FixedAuditRepairTarget $futureAudit $futureId
$tests++
$futureAudit.body.LogicalName = 'cap_sponsorattestationid'
$futureAudit.body.Targets = @('cap_sponsorattestation')
Assert-FixedAuditRepairTarget $futureAudit $futureId
$tests++
$futureAudit.body.LogicalName = 'cap_approvalconditions'
Expect-Rejection { Assert-FixedAuditRepairTarget $futureAudit $futureId }
$tableRequests = @(
    [pscustomobject]@{ body = [pscustomobject]@{ SchemaName = 'cap_BusinessScopeVersion' } }
    [pscustomobject]@{ body = [pscustomobject]@{ SchemaName = 'cap_SponsorAttestation' } }
    [pscustomobject]@{ body = [pscustomobject]@{ SchemaName = 'cap_BoardDecision' } }
)
Expect-Rejection { Get-SelectedTableRequests $tableRequests @() 'CreateTables' }
Expect-Rejection {
    Get-SelectedTableRequests $tableRequests @('cap_sponsorattestation', 'cap_sponsorattestation') 'CreateTables'
}
Expect-Rejection { Get-SelectedTableRequests $tableRequests @('cap_outofscope') 'CreateTables' }
Expect-Rejection { Get-SelectedTableRequests $tableRequests @('cap_sponsorattestation') 'Preflight' }
$selected = @(Get-SelectedTableRequests $tableRequests @('cap_sponsorattestation', 'cap_boarddecision') 'CreateTables')
if ($selected.Count -ne 2 -or 'cap_BusinessScopeVersion' -in @($selected.body.SchemaName)) {
    throw 'Explicit selection replayed the already-created scope table.'
}
$tests++
$relationRequests = @(
    [pscustomobject]@{ body = [pscustomobject]@{ SchemaName = 'cap_businessscopeversion_sponsorattestation' } }
    [pscustomobject]@{ body = [pscustomobject]@{ SchemaName = 'cap_businessscopeversion_boarddecision' } }
    [pscustomobject]@{ body = [pscustomobject]@{ SchemaName = 'cap_sponsorattestation_boarddecision' } }
)
Expect-Rejection { Get-SelectedRelationshipRequests $relationRequests @() 'CreateRelationships' }
Expect-Rejection { Get-SelectedRelationshipRequests $relationRequests @('cap_unknown') 'CreateRelationships' }
Expect-Rejection {
    Get-SelectedRelationshipRequests $relationRequests @('cap_businessscopeversion_sponsorattestation') 'Preflight'
}
$remaining = @('cap_businessscopeversion_boarddecision', 'cap_sponsorattestation_boarddecision')
$selectedRelations = @(Get-SelectedRelationshipRequests $relationRequests $remaining 'CreateRelationships')
if ($selectedRelations.Count -ne 2 -or
    'cap_businessscopeversion_sponsorattestation' -in @($selectedRelations.body.SchemaName)) {
    throw 'Remaining-relationship selection replayed the acknowledged create.'
}
$tests++
$dvBase = 'https://example-org.crm.dynamics.com/api/data/v9.2/'
$entry = [pscustomobject]@{
    path = 'RelationshipDefinitions'
    schema_name = 'cap_businessscopeversion_sponsorattestation'
    entity_id = $dvBase + 'RelationshipDefinitions(e0e0e0e0-0000-4000-8000-000000000033)'
}
$ack = Get-AcknowledgedRelationship $entry $relationRequests $dvBase
$rows = [Collections.Generic.List[object]]::new()
$object = [pscustomobject]@{ SchemaName = $ack.schema; MetadataId = $ack.metadata_id }
Merge-AcknowledgedRelationship $rows $object $ack
Merge-AcknowledgedRelationship $rows $object $ack
if ($rows.Count -ne 1) { throw 'Acknowledged exact object was lost or duplicated with an empty filtered view.' }
$tests++
Expect-Rejection {
    Merge-AcknowledgedRelationship $rows ([pscustomobject]@{
        SchemaName = $ack.schema; MetadataId = '11111111-2222-4333-8444-555555555555'
    }) $ack
}
$aliasRows = [Collections.Generic.List[object]]::new()
$aliasRows.Add([pscustomobject]@{ MetadataId = $ack.metadata_id; SchemaName = 'cap_unknown' })
Expect-Rejection { Merge-AcknowledgedRelationship $aliasRows $object $ack }
$badEntry = $entry | ConvertTo-Json | ConvertFrom-Json
$badEntry.entity_id = 'https://unverified.invalid/api/data/v9.2/RelationshipDefinitions(e0e0e0e0-0000-4000-8000-000000000033)'
Expect-Rejection { Get-AcknowledgedRelationship $badEntry $relationRequests $dvBase }
$badEntry = $entry | ConvertTo-Json | ConvertFrom-Json
$badEntry.schema_name = 'cap_unknown'
Expect-Rejection { Get-AcknowledgedRelationship $badEntry $relationRequests $dvBase }
$redacted = Get-SafeDiagnosticText 'message Bearer fixture-secret-value access_token="fixture-access-secret" password=fixture-password'
if ($redacted -match 'fixture-secret|fixture-access|fixture-password') { throw 'Diagnostic redaction failed.' }
$tests++
$generator = 'offline-fixture-only'
$capturedDiagnostics = [Collections.Generic.List[object]]::new()
function python {
    $global:LASTEXITCODE = 1
    'ValueError: cap_businessscopeversion.cap_name.RequiredLevel.Value: value differs'
}
function Save-Capture([string]$Name, $Value) {
    $capturedDiagnostics.Add($Value)
    return 'offline-fixture-diagnostic.json'
}
function Add-Event([string]$Kind, $Data) {}
$safeFailure = ''
try { Invoke-LocalCheck @('check-tables', 'offline-fixture.json') } catch { $safeFailure = $_.Exception.Message }
if ($safeFailure -notmatch 'cap_name.RequiredLevel.Value' -or
    $capturedDiagnostics.Count -ne 1 -or
    $capturedDiagnostics[0].safe_diagnostic -notmatch 'ValueError') {
    throw 'Underlying local assertion was suppressed instead of preserved safely.'
}
$tests++
Remove-Item Function:\python
$fixtureDirectory = Join-Path $PSScriptRoot ('reconcile-fixture-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($fixtureDirectory) | Out-Null
try {
    $generator = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\generators\prepare_native_authority_backend.py'))
    $package = [pscustomobject]@{ preflight = [pscustomobject]@{ relationships = 'fixture-filtered-query' } }
    $ack.request.body | Add-Member -NotePropertyName ReferencingEntity -NotePropertyValue 'cap_sponsorattestation'
    $ack.request.body | Add-Member -NotePropertyName Lookup -NotePropertyValue (
        [pscustomobject]@{ SchemaName = 'cap_ScopeVersionId' })
    $acknowledgedRelationships = [Collections.Generic.List[object]]::new()
    $acknowledgedRelationships.Add($ack)
    $nativeObjectFixture = [pscustomobject]@{
        '@odata.type' = '#Microsoft.Dynamics.CRM.OneToManyRelationshipMetadata'
        MetadataId = $ack.metadata_id; SchemaName = $ack.schema
        ReferencedEntity = 'cap_businessscopeversion'; ReferencedAttribute = 'cap_businessscopeversionid'
        ReferencingEntity = 'cap_sponsorattestation'; ReferencingAttribute = 'cap_scopeversionid'
        ReferencingEntityNavigationPropertyName = 'cap_ScopeVersionId'
        ReferencedEntityNavigationPropertyName = $ack.schema
        CascadeConfiguration = @{
            Assign = 'NoCascade'; Delete = 'Restrict'; Merge = 'NoCascade'
            Reparent = 'NoCascade'; Share = 'NoCascade'; Unshare = 'NoCascade'
        }
    }
    $nativeLookupFixture = [pscustomobject]@{
        '@odata.type' = '#Microsoft.Dynamics.CRM.LookupAttributeMetadata'
        MetadataId = '11111111-2222-4333-8444-555555555555'
        SchemaName = 'cap_ScopeVersionId'; LogicalName = 'cap_scopeversionid'
        AttributeType = 'Lookup'; AttributeTypeName = @{ Value = 'LookupType' }
        RequiredLevel = @{ Value = 'ApplicationRequired' }; IsAuditEnabled = @{ Value = $true }
        EntityLogicalName = 'cap_sponsorattestation'; Targets = @('cap_businessscopeversion')
        AttributeOf = $null; IsLogical = $false
        IsValidForCreate = $true; IsValidForUpdate = $true; IsValidForRead = $true
    }
    $fixtureSequence = 0
    function Save-Capture([string]$Name, $Value) {
        $script:fixtureSequence++
        $capture = Join-Path $fixtureDirectory ("$fixtureSequence-$Name.json")
        Write-NewJson $capture $Value
        return $capture
    }
    function Get-Collection([string]$Path) {
        if ($Path -cne 'fixture-filtered-query') { throw 'Unexpected offline collection path.' }
        return [pscustomobject]@{ value = @() }
    }
    function Get-Dataverse([string]$Path) {
        if ($Path -ceq "RelationshipDefinitions($($ack.metadata_id))") { return $nativeObjectFixture }
        if ($Path -ceq "EntityDefinitions(LogicalName='cap_sponsorattestation')/Attributes(LogicalName='cap_scopeversionid')") {
            return $nativeLookupFixture
        }
        throw 'Unexpected offline object path; no network fallback exists.'
    }
    $reconciled = Get-CheckedRelationships
    if ($reconciled.value.Count -ne 1 -or $reconciled.value[0].MetadataId -ne $ack.metadata_id) {
        throw 'End-to-end offline reconciliation lost the independently checked acknowledged object.'
    }
    $tests++
    $nativeLookupFixture.Targets = @('cap_boarddecision')
    Expect-Rejection { Get-CheckedRelationships }
} finally {
    if (Test-Path -LiteralPath $fixtureDirectory) {
        Remove-Item -LiteralPath $fixtureDirectory -Recurse
    }
}
$fixtureDirectory = Join-Path $PSScriptRoot ('audit-repair-fixture-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($fixtureDirectory) | Out-Null
try {
    $runDirectory = $fixtureDirectory
    $runsRoot = $fixtureDirectory + [IO.Path]::DirectorySeparatorChar
    $fixtureSequence = 0
    $Phase = 'RepairLookupAudit'
    $package | Add-Member -NotePropertyName ordered_relationship_requests -NotePropertyValue $relationRequests
    $fixedTableMetadataIds = @{ cap_sponsorattestation = 'e0e0e0e0-0000-4000-8000-000000000031' }
    $AuditLookupMetadataId = 'e0e0e0e0-0000-4000-8000-000000000032'
    $repairLookupFixture = $nativeLookupFixture | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $repairLookupFixture.MetadataId = $AuditLookupMetadataId
    $repairLookupFixture.Targets = @('cap_businessscopeversion')
    $repairLookupFixture.IsAuditEnabled = [pscustomobject]@{
        Value = $false; CanBeChanged = $true; ManagedPropertyLogicalName = 'canmodifyauditsettings'
    }
    $repairLookupFixture | Add-Member -NotePropertyName IsCustomAttribute -NotePropertyValue $true
    $repairLookupFixture | Add-Member -NotePropertyName IsManaged -NotePropertyValue $false
    $repairLookupFixture | Add-Member -NotePropertyName IsCustomizable -NotePropertyValue (
        [pscustomobject]@{ Value = $true })
    $AuditRepairSnapshot = Join-Path $fixtureDirectory 'reviewed-lookup.json'
    Write-NewJson $AuditRepairSnapshot $repairLookupFixture
    $repairAppliedBody = $null
    $fixtureRepairWrites = 0
    $dv = @{ Accept = 'application/json' }
    $base = $dvBase
    $allowedWrites = @{}
    $createdIds = [Collections.Generic.List[object]]::new()
    $receipt = @{
        cloud_write_attempts = 0; metadata_update_responses = @()
        audit_runtime_effective_verified = $false; publication_requests = 0
    }
    function Assert-Contexts {}
    function Assert-Solution {}
    function Get-Dataverse([string]$Path) {
        if ($Path -ceq "EntityDefinitions(LogicalName='cap_sponsorattestation')?`$select=MetadataId,LogicalName,IsAuditEnabled") {
            return [pscustomobject]@{
                MetadataId = 'e0e0e0e0-0000-4000-8000-000000000031'
                LogicalName = 'cap_sponsorattestation'; IsAuditEnabled = @{ Value = $true }
            }
        }
        if ($Path -ceq "RelationshipDefinitions($($ack.metadata_id))") { return $nativeObjectFixture }
        if ($Path -ceq "EntityDefinitions(LogicalName='cap_sponsorattestation')/Attributes($AuditLookupMetadataId)") {
            if ($repairAppliedBody) { return $repairAppliedBody }
            return $repairLookupFixture
        }
        throw 'Unexpected offline repair path; no network fallback exists.'
    }
    function Invoke-WebRequest($Method, $Headers, $Uri, $Body, $TimeoutSec,
            $MaximumRetryCount, $MaximumRedirection) {
        if ($Method -cne 'PUT' -or
            $Uri -cne ($base + "EntityDefinitions(LogicalName='cap_sponsorattestation')/Attributes($AuditLookupMetadataId)") -or
            $Headers['MSCRM.MergeLabels'] -cne 'true' -or
            $MaximumRetryCount -ne 0 -or $MaximumRedirection -ne 0) {
            throw 'Unexpected offline repair write.'
        }
        $script:repairAppliedBody = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
        $script:fixtureRepairWrites++
        return [pscustomobject]@{ StatusCode = 204; Headers = @{} }
    }
    Invoke-ExplicitLookupAuditRepair
    if ($fixtureRepairWrites -ne 1 -or $receipt.cloud_write_attempts -ne 1 -or
        $createdIds.Count -ne 0 -or $receipt.metadata_update_responses.Count -ne 1 -or
        $receipt.audit_runtime_effective_verified -ne $false -or $receipt.publication_requests -ne 0) {
        throw 'Repair fixture exceeded its one-definition-only write boundary.'
    }
    $tests++
} finally {
    if (Test-Path -LiteralPath $fixtureDirectory) {
        Remove-Item -LiteralPath $fixtureDirectory -Recurse
    }
}
$fixtureDirectory = Join-Path $PSScriptRoot ('role-defaults-fixture-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($fixtureDirectory) | Out-Null
try {
    $roleLoops = @($ast.FindAll({
        param($node)
        $node -is [Management.Automation.Language.ForEachStatementAst] -and
        $node.Variable.VariablePath.UserPath -ceq 'plan'
    }, $true))
    if ($roleLoops.Count -ne 1) { throw 'Expected exactly one native role authoring loop.' }
    $roleLoop = [scriptblock]::Create($roleLoops[0].Extent.Text)
    $plansPath = Join-Path $fixtureDirectory 'role-plans.json'
    $defaultsPath = Join-Path $fixtureDirectory 'observed-defaults.json'
    $businessUnit = 'e0e0e0e0-0000-4000-8000-000000000007'
    $fixtureGenerator = @'
import sys
from pathlib import Path
sys.path.insert(0, str(Path(sys.argv[1]).parent))
import prepare_native_authority_backend as m
import test_prepare_native_authority_backend as t
m.dump_new(Path(sys.argv[2]), m.resolve_roles(t.table_response(), sys.argv[4]))
m.dump_new(Path(sys.argv[3]), t.observed_role_defaults(sys.argv[4]))
'@
    & python -c $fixtureGenerator $generator $plansPath $defaultsPath $businessUnit
    if ($LASTEXITCODE -ne 0) { throw 'Offline role-default fixture generation failed.' }
    $plans = @(Get-Content -LiteralPath $plansPath -Raw | ConvertFrom-Json)
    $roleDefaultsFixture = Get-Content -LiteralPath $defaultsPath -Raw | ConvertFrom-Json
    $selectedRoleFixture = $plans[0]
    $selectedRolePlans = $plans
    $selected = @(Get-SelectedRolePlans $plans @($plans[1].name) 'CreateRoles')
    if ($selected.Count -ne 1 -or $selected[0].name -cne $plans[1].name) { throw 'Explicit role selector lost its exact manifest name.' }
    $tests++
    Expect-Rejection { Get-SelectedRolePlans $plans @() 'CreateRoles' }
    Expect-Rejection { Get-SelectedRolePlans $plans @($plans[0].name, $plans[1].name) 'CreateRoles' }
    Expect-Rejection { Get-SelectedRolePlans $plans @('Administrator') 'CreateRoles' }
    if ($plans.Count -ne 4 -or $selectedRoleFixture.role_id -cne 'e412ec1c-1252-5cad-ae57-20a63071f76f' -or
        $roleDefaultsFixture.RolePrivileges.Count -ne 9 -or
        @($roleDefaultsFixture.RolePrivileges | Where-Object Depth -CNE 'Global').Count -ne 0) {
        throw 'Role fixture must reproduce the observed first role and all nine Global defaults.'
    }
    $Phase = 'CreateRoles'
    $fixtureSequence = 0
    $fixtureRoleCreated = $false
    $fixtureRolePosts = 0
    $roleReadsFixture = [Collections.Generic.List[string]]::new()
    $allowedWrites = @{}
    $newRoleIds = [Collections.Generic.HashSet[string]]::new()
    $createdIds = [Collections.Generic.List[object]]::new()
    $receipt = @{
        cloud_write_attempts = 0; role_assignments = 0; metadata_update_responses = @()
        native_authorization_complete = $false; authoritatively_validated_decisions = $false
    }
    function Get-Collection([string]$Path) {
        $roleReadsFixture.Add($Path)
        if ($Path -ceq $selectedRoleFixture.preflight) {
            $rows = @()
            if ($fixtureRoleCreated) {
                $rows = @([pscustomobject]@{
                    roleid = $selectedRoleFixture.role_id; name = $selectedRoleFixture.name
                    _businessunitid_value = $businessUnit
                })
            }
            return [pscustomobject]@{ value = @($rows) }
        }
        $prefix = "roles($($selectedRoleFixture.role_id))/"
        if ($Path -cin @(
            ($prefix + 'systemuserroles_association?$top=1'),
            ($prefix + 'teamroles_association?$top=1'),
            ($prefix + 'applicationuserrole?$top=1'),
            ($prefix + 'application_role?$top=1')
        )) { return [pscustomobject]@{ value = @() } }
        throw 'Unexpected offline role collection; no network fallback exists.'
    }
    function Get-Dataverse([string]$Path) {
        $roleReadsFixture.Add($Path)
        if ($Path -ceq $selectedRoleFixture.readback_privileges) { return $roleDefaultsFixture }
        if ($Path -ceq ("roles($($selectedRoleFixture.role_id))?" +
                '$select=roleid,isautoassigned,_roletemplateid_value')) {
            return [pscustomobject]@{
                roleid = $selectedRoleFixture.role_id; isautoassigned = 0; _roletemplateid_value = $null
            }
        }
        throw 'Unexpected offline role GET; no network fallback exists.'
    }
    function Invoke-WebRequest($Method, $Headers, $Uri, $Body, $TimeoutSec,
            $MaximumRetryCount, $MaximumRedirection) {
        if ($Method -cne 'POST' -or $Uri -cne ($base + 'roles') -or
            $MaximumRetryCount -ne 0 -or $MaximumRedirection -ne 0 -or $fixtureRolePosts -ne 0) {
            throw 'Unexpected role write: no privilege definition, assignment or remaining create is permitted.'
        }
        $requestBody = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
        if ($requestBody.roleid -cne $selectedRoleFixture.role_id) { throw 'Unexpected remaining role create.' }
        $script:fixtureRolePosts++
        $script:fixtureRoleCreated = $true
        return [pscustomobject]@{
            StatusCode = 204
            Headers = @{ 'OData-EntityId' = ($base + "roles($($selectedRoleFixture.role_id))") }
        }
    }
    $failure = ''
    try { . $roleLoop } catch { $failure = $_.Exception.Message }
    if ($failure -cne 'Just-created role has unexpected default privileges; stop for explicit review.' -or
        $fixtureRolePosts -ne 1 -or $receipt.cloud_write_attempts -ne 1 -or $createdIds.Count -ne 1 -or
        $newRoleIds.Count -ne 1 -or $receipt.role_assignments -ne 0 -or $allowedWrites.Count -ne 1 -or
        $allowedWrites.ContainsKey($selectedRoleFixture.replace_only_on_new_unassigned_role.relative_url) -or
        $stage -cne 'verify-just-created-role-before-definition') {
        throw 'Observed defaults must stop after the first create, before definition or any remaining create.'
    }
    $tests++
    $linksRead = @($roleReadsFixture | Where-Object { $_ -match '/(systemuserroles_association|teamroles_association|applicationuserrole|application_role)\?' })
    if ($linksRead.Count -ne 4 -or $roleReadsFixture[-1] -cne $selectedRoleFixture.readback_privileges) {
        throw 'Assignment links must be checked before the initial privileges stop, without granting assignments.'
    }
    $tests++
    # Existing-role Readback fails the strict definition check before it reaches assignment checks.
    $Phase = 'Readback'
    $roleReadsFixture.Clear()
    $failure = ''
    try { . $roleLoop } catch { $failure = $_.Exception.Message }
    if ($failure -notmatch 'Extra/missing role privileges' -or
        $fixtureRolePosts -ne 1 -or $receipt.cloud_write_attempts -ne 1 -or
        @($roleReadsFixture | Where-Object { $_ -match '/(systemuserroles_association|teamroles_association|applicationuserrole|application_role)\?' }).Count -ne 0) {
        throw 'Readback must reject the existing default-bearing role without writes or a false assignment-proof claim.'
    }
    $tests++
    $savedDefaults = $roleDefaultsFixture
    $roleDefaultsFixture = [pscustomobject]@{
        RolePrivileges = $selectedRoleFixture.replace_only_on_new_unassigned_role.body.Privileges
    }
    $Phase = 'CreateRoles'
    $failure = ''
    try { . $roleLoop } catch { $failure = $_.Exception.Message }
    if ($failure -cne 'Selected role already exists; no overwrite, replay or implicit skip.' -or
        $fixtureRolePosts -ne 1 -or $receipt.cloud_write_attempts -ne 1) {
        throw 'Even an existing exact role must stop explicit creation without overwrite or silent skip.'
    }
    $roleDefaultsFixture = $savedDefaults
    $tests++
} finally {
    if (Test-Path -LiteralPath $fixtureDirectory) {
        Remove-Item -LiteralPath $fixtureDirectory -Recurse
    }
}
$fixture = Join-Path $PSScriptRoot ('fixture-' + [guid]::NewGuid().ToString('N') + '.json')
try {
    Write-NewJson $fixture @{ status = 'offline_fixture' }
    Expect-Rejection { Write-NewJson $fixture @{ status = 'must_not_overwrite' } }
    if ((Get-Content $fixture -Raw | ConvertFrom-Json).status -ne 'offline_fixture') {
        throw 'Exclusive local create failed.'
    }
    $tests++
} finally {
    if (Test-Path -LiteralPath $fixture) { [IO.File]::Delete($fixture) }
}
$inspectionFixtureRoot = Join-Path $PSScriptRoot ('role-inspection-fixture-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($inspectionFixtureRoot) | Out-Null
try {
    $reconcilePath = Join-Path $inspectionFixtureRoot 'reviewed-receipt.json'
    $fixtureGenerator = @'
import sys
from pathlib import Path
sys.path.insert(0, str(Path(sys.argv[1]).parent))
import prepare_native_authority_backend as m
import test_prepare_native_authority_backend as t
m.dump_new(Path(sys.argv[2]), t.role_inspection_receipt())
'@
    & python -c $fixtureGenerator $generator $reconcilePath
    if ($LASTEXITCODE -ne 0) { throw 'Readonly role receipt fixture generation failed.' }
    $ReconcileReceipt = $reconcilePath
    $ReviewedRoleReceiptSha256 = (Get-FileHash -LiteralPath $reconcilePath).Hash.ToLowerInvariant()
    $RoleId = 'e412ec1c-1252-5cad-ae57-20a63071f76f'
    $runnerSourcePath = $path
    $Phase = 'InspectRoleDefaults'
    Assert-RoleInspectionSelection
    $tests++
    $savedReviewHash = $ReviewedRoleReceiptSha256
    $ReviewedRoleReceiptSha256 = ''
    Expect-Rejection { Assert-RoleInspectionSelection }
    $ReviewedRoleReceiptSha256 = $savedReviewHash
    foreach ($response in @(
        [pscustomobject]@{ value = @(); '@odata.nextLink' = 'unresolved-next-page' },
        [pscustomobject]@{ value = @($null) },
        [pscustomobject]@{ value = @(); error = 'unresolved-response' }
    )) { Expect-Rejection { Get-AssociationPresenceProof $response } }
    foreach ($request in @(
        @{ method = 'POST'; relative_url = 'roles'; body = @{} },
        @{ method = 'POST'; relative_url = "roles($RoleId)/Microsoft.Dynamics.CRM.ReplacePrivilegesRole"; body = @{} },
        @{ method = 'POST'; relative_url = "roles($RoleId)/Microsoft.Dynamics.CRM.AddPrivilegesRole"; body = @{} },
        @{ method = 'POST'; relative_url = 'PublishXml'; body = @{} },
        @{ method = 'DELETE'; relative_url = "roles($RoleId)"; body = @{} }
    )) { Expect-Rejection { Assert-WriteAllowed $request } }
    foreach ($case in @('empty', 'personal-link', 'autogrant', 'template', 'http-failure',
            'missing-collection', 'wrong-identity', 'wrong-role-id', 'wrong-business-unit', 'missing-flags')) {
        $fixtureDirectory = Join-Path $inspectionFixtureRoot $case
        [IO.Directory]::CreateDirectory($fixtureDirectory) | Out-Null
        $runDirectory = $fixtureDirectory
        $fixtureSequence = 0
        $fixtureContextChecks = 0
        $fixtureSolutionChecks = 0
        $fixtureInspectionGets = [Collections.Generic.List[string]]::new()
        $fixtureInspectionWrites = 0
        $receipt = @{
            package_sha256 = ('a' * 64); token_helper_sha256 = ('b' * 64)
            cloud_write_attempts = 0; role_assignments = 0; publication_requests = 0
            native_authorization_complete = $false; authoritatively_validated_decisions = $false
        }
        function Assert-Contexts { $script:fixtureContextChecks++ }
        function Assert-Solution { $script:fixtureSolutionChecks++ }
        function Invoke-WebRequest {
            $script:fixtureInspectionWrites++
            throw 'No native write or network fallback permitted in readonly inspection fixtures.'
        }
        function Invoke-RestMethod {
            $script:fixtureInspectionWrites++
            throw 'No direct network fallback permitted in readonly inspection fixtures.'
        }
        function Get-Dataverse([string]$Path) {
            $fixtureInspectionGets.Add($Path)
            if ($Path -ceq ("roles($RoleId)?" +
                    '$select=roleid,name,_businessunitid_value,isautoassigned,_roletemplateid_value')) {
                $identity = [pscustomobject]@{
                    roleid = $RoleId; name = 'Capstone Authority Scope Submitter'
                    _businessunitid_value = $businessUnit; isautoassigned = 0; _roletemplateid_value = $null
                }
                if ($case -eq 'wrong-identity') { $identity.name = 'Administrator' }
                if ($case -eq 'wrong-role-id') { $identity.roleid = '11111111-2222-4333-8444-555555555555' }
                if ($case -eq 'wrong-business-unit') { $identity._businessunitid_value = '11111111-2222-4333-8444-555555555555' }
                if ($case -eq 'autogrant') { $identity.isautoassigned = 1 }
                if ($case -eq 'template') { $identity._roletemplateid_value = '11111111-2222-4333-8444-555555555555' }
                if ($case -eq 'missing-flags') { $identity.psobject.Properties.Remove('isautoassigned') }
                return $identity
            }
            if ($Path -ceq "RetrieveRolePrivilegesRole(RoleId=$RoleId)") { return $roleDefaultsFixture }
            if ($Path -cmatch ("^roles\(" + $RoleId +
                    '\)/(systemuserroles_association|teamroles_association|applicationuserrole|application_role)\?\$top=1$')) {
                if ($Matches[1] -eq 'systemuserroles_association') {
                    if ($case -eq 'http-failure') {
                        throw [System.Net.Http.HttpRequestException]::new(
                            'PRIVATE_ASSOCIATION_MARKER HTTP failure', $null, [Net.HttpStatusCode]::Forbidden)
                    }
                    if ($case -eq 'missing-collection') { return [pscustomobject]@{ error = 'PRIVATE_ASSOCIATION_MARKER' } }
                    if ($case -eq 'personal-link') {
                        return [pscustomobject]@{ value = @([pscustomobject]@{
                            systemuserid = '11111111-2222-4333-8444-555555555555'
                            fullname = 'PRIVATE_ASSOCIATION_MARKER'; internalemailaddress = 'private@example.invalid'
                        }) }
                    }
                }
                return [pscustomobject]@{ value = @() }
            }
            throw 'Unexpected offline inspection path.'
        }
        $failure = ''
        try { Invoke-ReadonlyRoleDefaultsInspection } catch { $failure = $_.Exception.Message }
        if ($fixtureContextChecks -ne 1 -or $fixtureSolutionChecks -ne 1 -or
            $fixtureInspectionWrites -ne 0 -or $receipt.cloud_write_attempts -ne 0 -or
            $receipt.role_assignments -ne 0 -or $receipt.publication_requests -ne 0 -or
            $receipt.native_authorization_complete -ne $false -or
            (($failure -eq '') -ne ($case -eq 'empty'))) {
            throw "Readonly inspection failed its context/zero-write/stop boundary: $case; $failure"
        }
        if ($case -notin @('wrong-identity', 'wrong-role-id', 'wrong-business-unit')) {
            $summary = $receipt.role_defaults_inspection
            if ($summary.association_proofs.Count -ne 4 -or
                $summary.zero_assignments_observed -ne ($case -eq 'empty') -or
                $summary.definition_validated -ne $false -or $summary.repair_authorized -ne $false) {
                throw "Readonly inspection lost four sanitized proofs or falsely claimed authority: $case"
            }
            if ($case -in @('http-failure', 'missing-collection')) {
                if ($summary.assignment_queries_resolved -ne $false -or
                    $summary.association_proofs[0].presence -ne $null -or
                    $summary.association_proofs[0].returned_count -ne $null) {
                    throw 'Failed/missing query was incorrectly represented as zero assignments.'
                }
                if ($case -eq 'http-failure' -and $summary.association_proofs[0].http_status -ne 403) {
                    throw 'HTTP failure must retain its safe status, not its personal error payload.'
                }
            }
            if ($case -eq 'personal-link' -and
                ($summary.association_proofs[0].returned_count -ne 1 -or
                 $summary.association_proofs[0].presence -ne $true -or
                 $summary.association_proofs[0].sample_sha256 -cnotmatch '^[0-9a-f]{64}$')) {
                throw 'Present association must have a count/hash proof without retaining personal rows.'
            }
            $tests++
        } elseif ($fixtureInspectionGets.Count -ne 1) {
            throw 'Unexpected role identity must stop before further role reads.'
        }
        foreach ($file in Get-ChildItem -LiteralPath $fixtureDirectory -File) {
            if ((Get-Content -LiteralPath $file.FullName -Raw) -match 'PRIVATE_ASSOCIATION_MARKER|private@example') {
                throw 'Personal association rows or native failure payload escaped into a local capture.'
            }
        }
        if ($failure -match 'PRIVATE_ASSOCIATION_MARKER') { throw 'Personal native error payload escaped diagnostics.' }
        $tests++
    }
} finally {
    if (Test-Path -LiteralPath $inspectionFixtureRoot) { Remove-Item -LiteralPath $inspectionFixtureRoot -Recurse }
}
$repairFixtureRoot = Join-Path $PSScriptRoot ('role-repair-fixture-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($repairFixtureRoot) | Out-Null
try {
    foreach ($repairCase in @('good', 'unchanged-204', 'extra-rights', 'depth-mismatch', 'uncertain-post',
            'assigned', 'unresolved', 'wrong-role', 'hash-mismatch', 'stale', 'drift', 'consumed', 'unauthorized',
            'post-assigned', 'post-unresolved', 'post-wrong-role', 'observed-six-after-204')) {
        $caseRoot = Join-Path $repairFixtureRoot $repairCase
        $fixtureGenerator = @'
import sys, hashlib
from pathlib import Path
from datetime import datetime, timezone, timedelta
sys.path.insert(0, str(Path(sys.argv[1]).parent))
import prepare_native_authority_backend as m
import test_prepare_native_authority_backend as t
root = Path(sys.argv[2])
fixture = t.write_role_repair_fixture(root, sys.argv[3], sys.argv[4],
    datetime.now(timezone.utc) - timedelta(minutes=17) if sys.argv[5] == "stale" else None)
m.dump_new(root / "fixture.json", fixture)
metadata = t.table_response()
if sys.argv[5] == "observed-six-after-204":
    actual = t.observed_partial_role_repair(fixture["business_unit"])
    intended = {p["PrivilegeName"]: p["PrivilegeId"] for p in actual["RolePrivileges"] if p["Depth"] == "Basic"}
    scope = next(row for row in metadata["value"] if row["LogicalName"] == m.SCOPE)
    for privilege in scope["Privileges"]:
        name = "prv" + privilege["PrivilegeType"] + "cap_BusinessScopeVersion"
        if name in intended:
            privilege["PrivilegeId"] = intended[name]
    m.dump_new(root / "observed-six.json", actual)
m.dump_new(root / "tables.json", metadata)
m.dump_new(root / "plans.json", m.resolve_roles(metadata, fixture["business_unit"]))
'@
        & python -c $fixtureGenerator $generator $caseRoot `
            (Get-FileHash -LiteralPath $path).Hash.ToLowerInvariant() `
            (Get-FileHash -LiteralPath $generator).Hash.ToLowerInvariant() $repairCase
        if ($LASTEXITCODE -ne 0) { throw 'Role repair fixture generation failed.' }
        $fixture = Get-Content -LiteralPath (Join-Path $caseRoot 'fixture.json') -Raw | ConvertFrom-Json
        $fixtureTargetPlan = @(Get-Content -LiteralPath (Join-Path $caseRoot 'plans.json') -Raw | ConvertFrom-Json)[0]
        $fixtureDirectory = Join-Path $caseRoot 'attempt'
        [IO.Directory]::CreateDirectory($fixtureDirectory) | Out-Null
        $runDirectory = $fixtureDirectory
        $packageDirectory = Join-Path $caseRoot 'package'
        [IO.Directory]::CreateDirectory($packageDirectory) | Out-Null
        $runsRoot = $caseRoot + [IO.Path]::DirectorySeparatorChar
        $runnerSourcePath = $path
        $Phase = 'RepairRolePrivileges'
        $AuthorizeScopedRoleRepair = $repairCase -ne 'unauthorized'
        $RoleId = $fixture.role_id
        $businessUnit = $fixture.business_unit
        $ReviewedInspectionReceipt = $fixture.receipt
        $ReviewedInspectionReceiptSha256 = $fixture.receipt_sha256
        if ($repairCase -eq 'hash-mismatch') { $ReviewedInspectionReceiptSha256 = 'd' * 64 }
        $reconcilePath = $fixture.creation
        $ReconcileReceipt = $reconcilePath
        $ReviewedRoleReceiptSha256 = $fixture.creation_sha256
        $receipt = @{
            package_sha256 = ('a' * 64); token_helper_sha256 = ('b' * 64)
            cloud_write_attempts = 0; role_assignments = 0; publication_requests = 0
            metadata_update_responses = @(); native_authorization_complete = $false
        }
        $createdIds = [Collections.Generic.List[object]]::new()
        $fixtureSequence = 0
        $fixtureReplacementPosts = 0
        $fixtureSnapshotNumber = 0
        $fixturePostReads = 0
        $fixtureNativePrivileges = $fixture.privileges
        $fixtureExpectedPrivileges = @($fixtureTargetPlan.replace_only_on_new_unassigned_role.body.Privileges |
            ForEach-Object {
                [pscustomobject]@{
                    PrivilegeId = $_.PrivilegeId; Depth = $_.Depth; BusinessUnitId = $_.BusinessUnitId
                    PrivilegeName = ('prvFixture' + $_.Depth)
                    RecordFilterId = '00000000-0000-0000-0000-000000000000'; RecordFilterUniqueName = ''
                }
            })
        function Assert-Contexts {}
        function Assert-Solution {}
        function Get-CheckedTables { return @{ path = (Join-Path $caseRoot 'tables.json') } }
        function Get-CheckedRelationships {}
        function Get-Dataverse([string]$Path) {
            if ($fixtureReplacementPosts -gt 0) { $script:fixturePostReads++ }
            if ($Path -ceq ("roles($RoleId)?" +
                    '$select=roleid,name,_businessunitid_value,isautoassigned,_roletemplateid_value')) {
                $script:fixtureSnapshotNumber++
                if ($repairCase -eq 'drift' -and $fixtureSnapshotNumber -eq 2) {
                    $fixtureNativePrivileges.RolePrivileges[0].Depth = 'Basic'
                }
                return [pscustomobject]@{
                    roleid = $RoleId
                    name = $(if ($repairCase -eq 'wrong-role' -or
                            ($repairCase -eq 'post-wrong-role' -and $fixtureReplacementPosts -gt 0)) {
                        'Administrator'
                    } else { $fixtureTargetPlan.name })
                    _businessunitid_value = $businessUnit; isautoassigned = 0; _roletemplateid_value = $null
                }
            }
            if ($Path -ceq "RetrieveRolePrivilegesRole(RoleId=$RoleId)") { return $fixtureNativePrivileges }
            if ($Path -cmatch ("^roles\(" + $RoleId +
                    '\)/(systemuserroles_association|teamroles_association|applicationuserrole|application_role)\?\$top=1$')) {
                if ($Matches[1] -eq 'systemuserroles_association') {
                    if ($repairCase -eq 'unresolved' -or
                        ($repairCase -eq 'post-unresolved' -and $fixtureReplacementPosts -gt 0)) {
                        throw 'Unresolved fixture association query.'
                    }
                    if ($repairCase -eq 'assigned' -or
                        ($repairCase -eq 'post-assigned' -and $fixtureReplacementPosts -gt 0)) {
                        return [pscustomobject]@{ value = @([pscustomobject]@{ fullname = 'PRIVATE_REPAIR_PERSON' }) }
                    }
                }
                return [pscustomobject]@{ value = @() }
            }
            throw 'Unexpected offline repair GET; no network fallback.'
        }
        function Invoke-WebRequest($Method, $Headers, $Uri, $Body, $TimeoutSec,
                $MaximumRetryCount, $MaximumRedirection) {
            if ($Method -cne 'POST' -or
                $Uri -cne ($base + "roles($RoleId)/Microsoft.Dynamics.CRM.ReplacePrivilegesRole") -or
                $fixtureReplacementPosts -ne 0 -or $MaximumRetryCount -ne 0 -or $MaximumRedirection -ne 0) {
                throw 'Unexpected native write or retry in one-role repair fixture.'
            }
            $payload = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
            if (($payload | ConvertTo-Json -Depth 30 -Compress) -cne
                ($fixtureTargetPlan.replace_only_on_new_unassigned_role.body | ConvertTo-Json -Depth 30 -Compress)) {
                throw 'Replacement body differs from exact native-ID manifest privileges.'
            }
            $script:fixtureReplacementPosts++
            if ($repairCase -ne 'unchanged-204') {
                $script:fixtureNativePrivileges = [pscustomobject]@{ RolePrivileges = $fixtureExpectedPrivileges }
            }
            if ($repairCase -eq 'extra-rights') {
                $fixtureNativePrivileges.RolePrivileges += $fixture.privileges.RolePrivileges[0]
            }
            if ($repairCase -eq 'observed-six-after-204') {
                $script:fixtureNativePrivileges = Get-Content -LiteralPath (Join-Path $caseRoot 'observed-six.json') -Raw |
                    ConvertFrom-Json
            }
            if ($repairCase -eq 'depth-mismatch') { $fixtureNativePrivileges.RolePrivileges[0].Depth = 'Global' }
            if ($repairCase -eq 'uncertain-post') { throw [TimeoutException]::new('Uncertain fixture POST, possibly applied.') }
            return [pscustomobject]@{ StatusCode = 204; Headers = @{} }
        }
        $reservation = Join-Path $packageDirectory ("role-privilege-repair-$RoleId.reservation.json")
        if ($repairCase -eq 'consumed') { Write-NewJson $reservation @{ state = 'consumed' } }
        $failure = ''
        try { Invoke-ExplicitRolePrivilegeRepair } catch { $failure = $_.Exception.Message }
        $shouldPost = $repairCase -in @('good', 'unchanged-204', 'extra-rights', 'depth-mismatch', 'uncertain-post',
            'post-assigned', 'post-unresolved', 'post-wrong-role', 'observed-six-after-204')
        if ($fixtureReplacementPosts -ne [int]$shouldPost -or
            $receipt.cloud_write_attempts -ne [int]$shouldPost -or $createdIds.Count -ne 0 -or
            $receipt.role_assignments -ne 0 -or $receipt.publication_requests -ne 0 -or
            (($failure -eq '') -ne ($repairCase -eq 'good'))) {
            throw "One-role repair boundary failed: $repairCase; $failure; posts=$fixtureReplacementPosts expected=$([int]$shouldPost) writes=$($receipt.cloud_write_attempts) created=$($createdIds.Count) assignments=$($receipt.role_assignments) publication=$($receipt.publication_requests)"
        }
        $minimumPostReads = $(if ($repairCase -eq 'post-wrong-role') { 1 } else { 6 })
        if ($shouldPost -and (-not $receipt.role_repair_post_get_attempted -or $fixturePostReads -lt $minimumPostReads -or
            -not (Test-Path -LiteralPath $reservation))) {
            throw 'Replacement must preserve consumed reservation and mandatory post identity/privilege/four-link reads.'
        }
        if ($repairCase -eq 'good' -and
            $receipt.role_repair_result -cne 'exact_table_only_privileges_and_unassigned_readback_verified') {
            throw 'Repair success requires exact readback, not merely HTTP 204.'
        }
        if ($shouldPost -and $repairCase -ne 'good' -and $receipt.role_repair_result -notmatch '^HOLD') {
            throw 'Uncertain POST or mismatching native readback must HOLD, never succeed.'
        }
        if ($repairCase -eq 'observed-six-after-204') {
            $actual = @($fixtureNativePrivileges.RolePrivileges)
            $basic = @($actual | Where-Object Depth -CEQ 'Basic')
            $extras = @($actual | Where-Object Depth -CEQ 'Global')
            $expectedIds = @($fixtureTargetPlan.replace_only_on_new_unassigned_role.body.Privileges.PrivilegeId)
            if ($receipt.role_repair_response.http_status -ne 204 -or $actual.Count -ne 6 -or
                $basic.Count -ne 2 -or $extras.Count -ne 4 -or
                @($basic | Where-Object { $_.PrivilegeId -cnotin $expectedIds }).Count -ne 0 -or
                @($extras | Where-Object { $_.PrivilegeName -cnotin @(
                    'prvReadSharePointDocument', 'prvReadSharePointData',
                    'prvWriteSharePointData', 'prvCreateSharePointData') }).Count -ne 0 -or
                $receipt.role_repair_result -cne 'HOLD_post_readback_failed_or_extra_privileges' -or
                $receipt.role_defaults_inspection.zero_assignments_observed -ne $true -or
                $receipt.role_defaults_inspection.association_proofs.Count -ne 4) {
                throw 'Actual six-entry native shape must HOLD despite 204, both intended Basic rights and no assignments.'
            }
            $tests++
        }
        if (Test-Path -LiteralPath $reservation) {
            $before = $fixtureReplacementPosts
            Expect-Rejection { Invoke-ExplicitRolePrivilegeRepair }
            if ($fixtureReplacementPosts -ne $before) { throw 'Consumed repair reservation was replayed.' }
        }
        foreach ($file in Get-ChildItem -LiteralPath $fixtureDirectory -File) {
            if ((Get-Content -LiteralPath $file.FullName -Raw) -match 'PRIVATE_REPAIR_PERSON') {
                throw 'Personal assignment rows escaped the repair proof boundary.'
            }
        }
        $tests++
    }
} finally {
    if (Test-Path -LiteralPath $repairFixtureRoot) { Remove-Item -LiteralPath $repairFixtureRoot -Recurse }
}
[pscustomobject]@{ ParserErrors = 0; OfflineAssertions = $tests; CloudOperations = 0 }
