#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputPath,
    [ValidateSet('Stage', 'Verify', 'ConfigureOff')][string]$Phase = 'Verify',
    [switch]$AuthorizeOffStaging,
    [switch]$AuthorizeConfigureOff,
    [string]$DefinitionPath,
    [string]$ExpectedDefinitionSha256,
    [string]$ExpectedCurrentDefinitionPath,
    [string]$ExpectedCurrentDefinitionSha256
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'WorkloadContext.ps1')

function Get-WorkSurfaceReviewDraft {
    $dataverseApi = '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps'
    $approvalsApi = '/providers/Microsoft.PowerApps/apis/shared_approvals'
    $references = @(
        [ordered]@{
            connectionreferenceid = 'e0e0e0e0-0000-4000-8000-000000000020'
            connectionreferencelogicalname = 'cap_WorkbenchDataverse'
            connectionreferencedisplayname = 'Capstone Workbench Dataverse'
            connectionid = 'shared-commondataser-e0e0e0e0-0000-4000-8000-000000000022'
            connectorid = $dataverseApi
            description = 'Dedicated workbench demo binding; no protected authority operations.'
        },
        [ordered]@{
            connectionreferenceid = 'e0e0e0e0-0000-4000-8000-000000000021'
            connectionreferencelogicalname = 'cap_WorkbenchApprovals'
            connectionreferencedisplayname = 'Capstone Workbench Standard Approvals'
            connectionid = 'e0e0e0e0000040008000000000000040'
            connectorid = $approvalsApi
            description = 'Existing explicitly approved setup-owned connection; staging sends no requests.'
        }
    )
    $connectionReferences = [ordered]@{}
    foreach ($reference in $references) {
        $apiName = $reference.connectorid.Split('/')[-1]
        $connectionReferences[$apiName] = [ordered]@{
            impersonation = @{}
            runtimeSource = 'embedded'
            connection = @{
                name = $reference.connectionid
                connectionReferenceLogicalName = $reference.connectionreferencelogicalname
            }
            api = @{ name = $apiName }
        }
    }
    $definition = [ordered]@{
        '$schema' = 'https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#'
        contentVersion = '1.0.0.0'
        parameters = @{
            '$connections' = @{ defaultValue = @{}; type = 'Object' }
            '$authentication' = @{ defaultValue = @{}; type = 'SecureObject' }
        }
        triggers = @{
            manual = @{
                type = 'Request'; kind = 'Button'
                inputs = @{ schema = @{ type = 'object'; properties = @{}; required = @() } }
            }
        }
        actions = @{
            Draft_only = @{
                type = 'Compose'; runAfter = @{}
                inputs = 'Draft scaffold only. No Task trigger, approval request, decision or status write is configured.'
            }
        }
        outputs = @{}
    }
    return [ordered]@{
        references = $references
        workflow = [ordered]@{
            workflowid = 'e0e0e0e0-0000-4000-8000-000000000018'
            name = 'Capstone Workbench - Native Review'
            category = 5; type = 1; primaryentity = 'none'; statecode = 0; statuscode = 1
            description = 'Off draft scaffold for native Approvals schema inspection. Review routing is not implemented or authorized to run.'
            clientdata = ([ordered]@{
                properties = @{
                    connectionReferences = $connectionReferences
                    definition = $definition
                }
                schemaVersion = '1.0.0.0'
            } | ConvertTo-Json -Depth 30 -Compress)
        }
    }
}

function ConvertTo-ReviewCanonicalJson([string]$Json) {
    function Convert-ReviewJsonValue($Value) {
        if ($Value -is [Collections.IDictionary]) {
            $sorted = [ordered]@{}
            foreach ($key in @($Value.Keys | Sort-Object -CaseSensitive)) {
                $sorted[$key] = Convert-ReviewJsonValue $Value[$key]
            }
            return $sorted
        }
        if ($Value -is [array]) {
            $items = [Collections.Generic.List[object]]::new()
            foreach ($item in $Value) { $items.Add((Convert-ReviewJsonValue $item)) }
            return ,$items.ToArray()
        }
        return $Value
    }
    return (Convert-ReviewJsonValue ($Json | ConvertFrom-Json -AsHashtable)) |
        ConvertTo-Json -Depth 50 -Compress
}

function Get-WorkSurfaceReviewConfiguredDraft([string]$DefinitionJson) {
    $definition = $DefinitionJson | ConvertFrom-Json -AsHashtable
    $trigger = $definition.triggers.When_demo_case_is_added
    if ($definition.triggers.Count -ne 1 -or $trigger.type -cne 'OpenApiConnectionWebhook' -or
        $trigger.inputs.host.operationId -cne 'SubscribeWebhookTrigger' -or
        $trigger.inputs.host.connectionName -cne 'shared_commondataserviceforapps' -or
        $trigger.inputs.host.apiId -cne '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps' -or
        $trigger.inputs.parameters.'subscriptionRequest/entityname' -cne 'task' -or
        $trigger.inputs.parameters.'subscriptionRequest/message' -ne 1 -or
        $trigger.inputs.parameters.'subscriptionRequest/scope' -ne 1 -or
        $trigger.inputs.parameters.'subscriptionRequest/filterexpression' -cne
            "category eq 'capstone.agent-review.v1' and subcategory eq 'Submitted' and statecode eq 0" -or
        $trigger.runtimeConfiguration.concurrency.runs -ne 1) {
        throw 'Only the reviewed create-only, User-scope demo Task trigger is allowed.'
    }
    $actions = [Collections.Generic.List[object]]::new()
    function Add-ReviewActions($Container) {
        foreach ($node in $Container.Values) {
            $actions.Add($node)
            if ($node.actions) { Add-ReviewActions $node.actions }
            if ($node.else.actions) { Add-ReviewActions $node.else.actions }
        }
    }
    Add-ReviewActions $definition.actions
    $approvals = @()
    $writes = @()
    foreach ($node in $actions) {
        if ($node.type -notin @('Compose', 'ParseJson', 'If', 'Scope', 'Terminate',
            'OpenApiConnection', 'OpenApiConnectionWebhook')) { throw 'Unapproved action type.' }
        if ($node.type -notin @('OpenApiConnection', 'OpenApiConnectionWebhook')) { continue }
        $inputs = $node.inputs
        if ($inputs.Contains('authentication') -or $inputs.retryPolicy.type -cne 'none') {
            throw 'Connector authentication must use reviewed references; retries must be disabled.'
        }
        $hostData = $inputs.host
        if ($hostData.connectionName -ceq 'shared_approvals') {
            if ($node.type -cne 'OpenApiConnectionWebhook' -or
                $hostData.apiId -cne '/providers/Microsoft.PowerApps/apis/shared_approvals' -or
                $hostData.operationId -cne 'StartAndWaitForAnApproval' -or
                $inputs.parameters.approvalType -cne 'Basic' -or
                $inputs.parameters.'WebhookApprovalCreationInput/enableReassignment' -cne $false -or
                $node.limit.timeout -cne 'PT30M') { throw 'Unapproved approval action.' }
            $approvals += $node
        } elseif ($hostData.connectionName -ceq 'shared_commondataserviceforapps') {
            if ($node.type -cne 'OpenApiConnection' -or
                $hostData.apiId -cne '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps' -or
                $inputs.parameters.organization -cne 'https://example-org.crm.dynamics.com') {
                throw 'Unapproved Dataverse binding.'
            }
            if ($hostData.operationId -ceq 'UpdateOnlyRecordWithOrganization') {
                if ($inputs.parameters.entityName -cne 'tasks' -or
                    $inputs.parameters.'If-Match' -cnotmatch "^@body\('Read_[a-z_]+'\)\?\['@odata.etag'\]$" -or
                    $inputs.parameters.recordId -cne "@body('Validate_trigger')?['activityid']") {
                    throw 'Writes must be version-conditional, update-only demo Task projections.'
                }
                foreach ($key in $inputs.parameters.Keys) {
                    if ($key.StartsWith('item/') -and $key -cnotin @(
                        'item/description', 'item/subcategory', 'item/statecode', 'item/statuscode')) {
                        throw 'Unapproved Task field mutation.'
                    }
                }
                $writes += $node
            } elseif ($hostData.operationId -cne 'GetItemWithOrganization' -or
                $inputs.parameters.entityName -cnotin @('tasks', 'bots')) { throw 'Unapproved Dataverse operation.' }
        } else { throw 'Unapproved connector reference.' }
    }
    if ($approvals.Count -ne 1 -or $writes.Count -ne 3) { throw 'Expected one native review and three bounded Task projections.' }
    $draft = Get-WorkSurfaceReviewDraft
    $client = $draft.workflow.clientdata | ConvertFrom-Json -AsHashtable
    $client.properties.definition = $definition
    $draft.workflow.clientdata = $client | ConvertTo-Json -Depth 80 -Compress
    $draft.workflow.description = 'Private single-operator demo review; Task projections are non-authoritative. Keep Off except during separately approved execution.'
    $draft.reviewer_upn = $approvals[0].inputs.parameters.'WebhookApprovalCreationInput/assignedTo'
    if ($draft.reviewer_upn -cnotmatch '^[^@\s]+@[^@\s]+$') { throw 'Reviewer UPN unresolved.' }
    return $draft
}

if ($Phase -eq 'Stage' -and -not $AuthorizeOffStaging) {
    throw 'Explicit approval for one Off flow and two references is required.'
}
if ($Phase -ne 'Stage' -and $AuthorizeOffStaging) { throw 'Creation authorization is limited to Stage.' }
if (($Phase -eq 'ConfigureOff') -ne [bool]$AuthorizeConfigureOff) { throw 'ConfigureOff requires its own exact approval.' }
if (($DefinitionPath -or $ExpectedDefinitionSha256) -and
    (-not $DefinitionPath -or $ExpectedDefinitionSha256 -cnotmatch '^[0-9a-f]{64}$' -or $Phase -eq 'Stage')) {
    throw 'Only ConfigureOff/Verify accept an exact definition path and SHA256 pair.'
}
if ($Phase -eq 'ConfigureOff' -and -not $DefinitionPath) { throw 'ConfigureOff needs the approved definition artifact.' }
if (($ExpectedCurrentDefinitionPath -or $ExpectedCurrentDefinitionSha256) -and
    ($Phase -ne 'ConfigureOff' -or -not $ExpectedCurrentDefinitionPath -or
     $ExpectedCurrentDefinitionSha256 -cnotmatch '^[0-9a-f]{64}$')) {
    throw 'Replacing a configured Off definition requires the exact current artifact and SHA256 pair.'
}
$output = [IO.Path]::GetFullPath($OutputPath)
if (-not (Test-Path -LiteralPath (Split-Path $output -Parent) -PathType Container)) {
    throw 'Receipt parent must already exist.'
}
$reservation = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
$reservation.Dispose()

$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$subscription = 'e0e0e0e0-0000-4000-8000-000000000002'
$actor = 'e0e0e0e0-0000-4000-8000-000000000005'
$user = 'e0e0e0e0-0000-4000-8000-000000000006'
$environment = 'e0e0e0e0-0000-4000-8000-000000000003'
$organization = 'e0e0e0e0-0000-4000-8000-000000000004'
$resource = 'https://example-org.crm.dynamics.com'
$base = $resource + '/api/data/v9.2/'
$solutionName = 'CapstoneDiscoveryReviewProof'
$plan = Get-WorkSurfaceReviewDraft
$originalClientdata = $plan.workflow.clientdata
if ($ExpectedCurrentDefinitionPath) {
    if ((Get-FileHash -LiteralPath $ExpectedCurrentDefinitionPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne
        $ExpectedCurrentDefinitionSha256) { throw 'Expected current definition artifact changed.' }
    $currentPlan = Get-WorkSurfaceReviewConfiguredDraft (Get-Content -LiteralPath $ExpectedCurrentDefinitionPath -Raw)
    $originalClientdata = $currentPlan.workflow.clientdata
}
if ($DefinitionPath) {
    if ((Get-FileHash -LiteralPath $DefinitionPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne $ExpectedDefinitionSha256) {
        throw 'Definition artifact changed; no cloud operation is allowed.'
    }
    $plan = Get-WorkSurfaceReviewConfiguredDraft (Get-Content -LiteralPath $DefinitionPath -Raw)
}
$flowRoot = "https://api.flow.microsoft.com/providers/Microsoft.ProcessSimple/environments/$environment/flows/$($plan.workflow.workflowid)"
$stage = 'context'
$proof = [ordered]@{
    started_at = [DateTimeOffset]::UtcNow.ToString('o')
    tenant_id = $tenant; environment_id = $environment
    phase = $Phase
    authorization = if ($Phase -eq 'Stage') { 'approve-off-staging' }
        elseif ($Phase -eq 'ConfigureOff') { 'separately_approved_exact_off_definition_update' }
        else { 'read_only_verification' }
    status = 'preflight'; contexts = @(); write_requests = @()
    flow_id = $plan.workflow.workflowid
    activation_requests = 0; flow_runs_requested = 0; approval_requests = 0; publication_requests = 0
    boundary = if ($DefinitionPath) { 'Off demo review definition only; no activation, requests, decisions or publication.' }
        else { 'Off draft scaffold and two dedicated references only; no functional review route yet.' }
    definition_sha256 = $ExpectedDefinitionSha256
    expected_current_definition_sha256 = $ExpectedCurrentDefinitionSha256
}

function Save-ReviewStagingProof {
    $proof.updated_at = [DateTimeOffset]::UtcNow.ToString('o')
    [IO.File]::WriteAllText($output, ($proof | ConvertTo-Json -Depth 50), [Text.UTF8Encoding]::new($false))
}

function Read-ReviewStagingJson([string]$Uri, [hashtable]$Headers, [switch]$AllowMissingFlow) {
    try {
        return Invoke-RestMethod -Uri $Uri -Headers $Headers -Method Get `
            -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 60 -Verbose:$false -Debug:$false
    } catch {
        if ($AllowMissingFlow -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        throw
    }
}

function New-ReviewStagingRecord([string]$EntitySet, $Payload, [string]$Id) {
    if ($EntitySet -notin @('connectionreferences', 'workflows')) { throw 'Unapproved write surface.' }
    $proof.write_requests += [ordered]@{ entity_set = $EntitySet; id = $Id; state = 'reserved' }
    Save-ReviewStagingProof
    Invoke-RestMethod -Uri ($base + $EntitySet) -Method Post -Headers $writeHeaders `
        -ContentType 'application/json' -Body ($Payload | ConvertTo-Json -Depth 40 -Compress) `
        -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 90 -Verbose:$false -Debug:$false | Out-Null
    $proof.write_requests[-1].state = 'response_received'
    Save-ReviewStagingProof
}

try {
    Save-ReviewStagingProof
    $cliRaw = az account show --query '{tenantId:tenantId,id:id}' -o json 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'CLI context unavailable.' }
    $cli = $cliRaw | ConvertFrom-Json
    $context = Get-AzContext
    if ($cli.tenantId -ne $tenant -or $cli.id -ne $subscription -or
        $context.Tenant.Id -ne $tenant -or $context.Subscription.TenantId -ne $tenant -or
        $context.Subscription.Id -ne $subscription) { throw 'Actual CLI/Az context differs; nothing was switched.' }
    $dv = Get-CapstoneWorkloadContext $resource $context $tenant $actor
    $pa = Get-CapstoneWorkloadContext 'https://service.powerapps.com/' $context $tenant $actor
    $flow = Get-CapstoneWorkloadContext 'https://service.flow.microsoft.com/' $context $tenant $actor
    $proof.contexts = @($dv.Evidence, $pa.Evidence, $flow.Evidence)
    $who = Read-ReviewStagingJson ($base + 'WhoAmI') $dv.Headers
    if ($who.UserId -ne $user -or $who.OrganizationId -ne $organization) { throw 'Dataverse caller/organization mismatch.' }
    $env = Read-ReviewStagingJson (
        "https://api.bap.microsoft.com/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments/$environment" +
        '?api-version=2021-04-01') $pa.Headers
    if ($env.name -ne $environment -or $env.properties.tenantId -ne $tenant -or
        $env.properties.environmentSku -ne 'Sandbox' -or
        ([string]$env.properties.linkedEnvironmentMetadata.instanceUrl).TrimEnd('/') -ine $resource) {
        throw 'Power Platform tenant/environment/Sandbox/organization mismatch.'
    }
    $stage = 'bindings-and-collisions'
    $connections = Read-ReviewStagingJson (
        'https://api.powerapps.com/providers/Microsoft.PowerApps/connections?api-version=2016-11-01' +
        '&$filter=environment%20eq%20%27' + $environment + '%27') $pa.Headers
    if ($connections.value -isnot [array] -or $connections.nextLink -or $connections.'@odata.nextLink') {
        throw 'Connection metadata is incomplete.'
    }
    foreach ($reference in $plan.references) {
        $matches = @($connections.value | Where-Object { $_.name -ceq $reference.connectionid })
        if ($matches.Count -ne 1 -or $matches[0].properties.apiId -cne $reference.connectorid -or
            $matches[0].properties.environment.name -cne $environment -or
            $matches[0].properties.createdBy.id -cne $actor -or
            @($matches[0].properties.statuses).Count -ne 1 -or
            $matches[0].properties.statuses[0].status -cne 'Connected') { throw 'Exact approved owned connection unresolved.' }
        $existing = Read-ReviewStagingJson ($base + 'connectionreferences?' +
            '$select=connectionreferenceid&$top=2&$filter=' +
            "connectionreferenceid eq $($reference.connectionreferenceid) or " +
            "connectionreferencelogicalname eq '$($reference.connectionreferencelogicalname)'") $dv.Headers
        $expectedCount = if ($Phase -eq 'Stage') { 0 } else { 1 }
        if ($existing.value.Count -ne $expectedCount -or $existing.'@odata.nextLink' -or
            ($Phase -ne 'Stage' -and $existing.value[0].connectionreferenceid -ne $reference.connectionreferenceid)) {
            throw 'Reference existence differs from phase; preserve existing objects.'
        }
    }
    $solution = Read-ReviewStagingJson ($base + 'solutions?$select=solutionid,uniquename,ismanaged&$filter=' +
        "uniquename eq '$solutionName'") $dv.Headers
    if ($solution.value.Count -ne 1 -or $solution.value[0].ismanaged -cne $false -or
        $solution.value[0].solutionid -ne 'e0e0e0e0-0000-4000-8000-000000000016' -or
        $solution.'@odata.nextLink') { throw 'Exact existing unmanaged solution unresolved.' }
    $existingFlow = Read-ReviewStagingJson ($base + 'workflows?$select=workflowid&$top=2&$filter=' +
        "workflowid eq $($plan.workflow.workflowid) or name eq '$($plan.workflow.name)'") $dv.Headers
    $expectedCount = if ($Phase -eq 'Stage') { 0 } else { 1 }
    if ($existingFlow.value.Count -ne $expectedCount -or $existingFlow.'@odata.nextLink' -or
        ($Phase -ne 'Stage' -and $existingFlow.value[0].workflowid -ne $plan.workflow.workflowid)) {
        throw 'Flow existence differs from phase; preserve existing objects.'
    }
    $controlBefore = Read-ReviewStagingJson ($flowRoot + '?api-version=2016-11-01') $flow.Headers -AllowMissingFlow
    if ($Phase -eq 'Stage' -and $null -ne $controlBefore) { throw 'Flow engine already knows this ID; reconcile before writing.' }
    if ($Phase -ne 'Stage' -and $null -ne $controlBefore -and $controlBefore.properties.state -cne 'Stopped') {
        throw 'Existing flow engine is not Stopped.'
    }
    if ($Phase -eq 'ConfigureOff') {
        $stage = 'checking-exact-off-update'
        $proof.engine_before = if ($null -eq $controlBefore) { 'not_registered_http_404' } else { $controlBefore.properties.state }
        $graph = Get-CapstoneWorkloadContext 'https://graph.microsoft.com/' $context $tenant $actor
        $proof.contexts += $graph.Evidence
        $me = Read-ReviewStagingJson 'https://graph.microsoft.com/v1.0/me?$select=id,userPrincipalName' $graph.Headers
        if ($me.id -cne $actor -or $me.userPrincipalName -cne $plan.reviewer_upn) { throw 'Reviewer is not the verified existing actor.' }
        $before = Read-ReviewStagingJson ($base + "workflows($($plan.workflow.workflowid))?" +
            '$select=workflowid,name,category,type,statecode,statuscode,_ownerid_value,clientdata') $dv.Headers
        if ($before.name -cne $plan.workflow.name -or $before.category -ne 5 -or $before.type -ne 1 -or
            $before.statecode -ne 0 -or $before.statuscode -ne 1 -or $before._ownerid_value -ne $user -or
            [string]::IsNullOrWhiteSpace($before.'@odata.etag') -or $before.'@odata.etag' -ceq '*' -or
            (ConvertTo-ReviewCanonicalJson $before.clientdata) -cne
            (ConvertTo-ReviewCanonicalJson $originalClientdata)) { throw 'Existing Off definition changed; reconcile instead of overwriting.' }
        if ($null -ne $controlBefore) {
            $runsBefore = Read-ReviewStagingJson ($flowRoot + '/runs?api-version=2016-11-01&$top=1') $flow.Headers
            if ($runsBefore.value -isnot [array] -or $runsBefore.value.Count -ne 0 -or $runsBefore.nextLink) {
                throw 'ConfigureOff expected zero prior runs.'
            }
            $proof.run_history_before = 'zero_observed'
        } else {
            $proof.run_history_before = 'unavailable_http_404; not asserted empty'
        }
        $proof.write_requests += @{ entity_set = 'workflows'; id = $plan.workflow.workflowid; state = 'reserved' }
        $stage = 'conditional-off-update'
        $latest = Read-ReviewStagingJson ($base + "workflows($($plan.workflow.workflowid))?" +
            '$select=workflowid,statecode,statuscode,clientdata') $dv.Headers
        if ($latest.'@odata.etag' -cne $before.'@odata.etag' -or
            $latest.statecode -ne 0 -or $latest.statuscode -ne 1 -or
            (ConvertTo-ReviewCanonicalJson $latest.clientdata) -cne
            (ConvertTo-ReviewCanonicalJson $originalClientdata)) { throw 'Final Off definition version changed; no update allowed.' }
        $proof.definition_update_concurrency = @{
            strategy = 'Microsoft reference existing-only update after final version/definition check'
            atomic_compare_and_swap = $false
            checked_etag = $latest.'@odata.etag'
            boundary = 'Flow ALM definition only. Runtime Task updates still require the exact row ETag.'
        }
        Save-ReviewStagingProof
        $configurationHeaders = $dv.Headers.Clone()
        $configurationHeaders['If-Match'] = '*'
        Invoke-RestMethod -Uri ($base + "workflows($($plan.workflow.workflowid))") -Method Patch `
            -Headers $configurationHeaders -ContentType 'application/json' `
            -Body (@{ clientdata = $plan.workflow.clientdata; description = $plan.workflow.description } | ConvertTo-Json -Depth 90) `
            -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 90 -Verbose:$false -Debug:$false | Out-Null
        $proof.write_requests[-1].state = 'response_received'
        Save-ReviewStagingProof
    }
    if ($Phase -eq 'Stage') {
        $writeHeaders = @{}
        foreach ($key in $dv.Headers.Keys) { $writeHeaders[$key] = $dv.Headers[$key] }
        $writeHeaders['MSCRM.SolutionUniqueName'] = $solutionName
        $stage = 'creating-off-draft'
        foreach ($reference in $plan.references) {
            New-ReviewStagingRecord 'connectionreferences' $reference $reference.connectionreferenceid
        }
        New-ReviewStagingRecord 'workflows' $plan.workflow $plan.workflow.workflowid
    }
    $stage = 'readback'
    $proof.references = @()
    foreach ($reference in $plan.references) {
        $actual = Read-ReviewStagingJson ($base + "connectionreferences($($reference.connectionreferenceid))?" +
            '$select=connectionreferenceid,connectionreferencelogicalname,connectionid,connectorid,_ownerid_value') $dv.Headers
        if ($actual.connectionreferencelogicalname -cne $reference.connectionreferencelogicalname -or
            $actual.connectionid -cne $reference.connectionid -or $actual.connectorid -cne $reference.connectorid -or
            $actual._ownerid_value -ne $user) { throw 'Dedicated reference readback mismatch.' }
        $proof.references += $actual | Select-Object connectionreferenceid,connectionreferencelogicalname,connectionid,connectorid,_ownerid_value
    }
    $actualFlow = Read-ReviewStagingJson ($base + "workflows($($plan.workflow.workflowid))?" +
        '$select=workflowid,name,category,type,statecode,statuscode,_ownerid_value,clientdata') $dv.Headers
    if ($actualFlow.name -cne $plan.workflow.name -or $actualFlow.category -ne 5 -or $actualFlow.type -ne 1 -or
        $actualFlow.statecode -ne 0 -or $actualFlow.statuscode -ne 1 -or $actualFlow._ownerid_value -ne $user -or
        (ConvertTo-ReviewCanonicalJson $actualFlow.clientdata) -cne
        (ConvertTo-ReviewCanonicalJson $plan.workflow.clientdata)) { throw 'Exact Draft/Off workflow readback mismatch.' }
    $proof.workflow = $actualFlow | Select-Object workflowid,name,category,type,statecode,statuscode,_ownerid_value
    $proof.workflow_etag = $actualFlow.'@odata.etag'
    $components = Read-ReviewStagingJson ($base + 'solutioncomponents?$select=componenttype,objectid&$filter=' +
        "_solutionid_value eq $($solution.value[0].solutionid) and (objectid eq $($plan.workflow.workflowid) or " +
        "objectid eq $($plan.references[0].connectionreferenceid) or objectid eq $($plan.references[1].connectionreferenceid))") $dv.Headers
    if ($components.'@odata.nextLink') { throw 'Solution membership readback incomplete.' }
    foreach ($id in @($plan.workflow.workflowid, $plan.references[0].connectionreferenceid, $plan.references[1].connectionreferenceid)) {
        if (@($components.value | Where-Object { $_.objectid -eq $id }).Count -ne 1) { throw 'Exact solution membership missing.' }
    }
    $proof.solution_components = @($components.value | Select-Object componenttype,objectid)
    $controlAfter = Read-ReviewStagingJson ($flowRoot + '?api-version=2016-11-01') $flow.Headers -AllowMissingFlow
    $proof.engine_state = if ($null -eq $controlAfter) { 'not_registered' } else { $controlAfter.properties.state }
    if ($proof.engine_state -notin @('not_registered', 'Stopped')) { throw 'Flow engine is not demonstrably inactive; stop and report.' }
    if ($null -ne $controlAfter) {
        $runs = Read-ReviewStagingJson ($flowRoot + '/runs?api-version=2016-11-01&$top=1') $flow.Headers
        if ($runs.value -isnot [array] -or $runs.value.Count -ne 0 -or $runs.nextLink -or $runs.'@odata.nextLink') {
            throw 'Unexpected flow run history; preserve and report.'
        }
        $proof.observed_run_count = 0
    }
    $proof.status = if ($DefinitionPath) { 'review_definition_and_two_bindings_verified_inactive' }
        else { 'draft_scaffold_and_two_bindings_verified_inactive' }
    Write-Output "Exact Off definition and two references verified; engine state: $($proof.engine_state). No execution requested."
} catch {
    $proof.status = 'stopped_preserve_partial_state'
    $proof.failed_stage = $stage
    $proof.error = [ordered]@{ message = $_.Exception.Message }
    if ($_.Exception.Response) { $proof.error.http_status = [int]$_.Exception.Response.StatusCode }
    if ($_.ErrorDetails.Message) {
        try {
            $nativeError = $_.ErrorDetails.Message | ConvertFrom-Json
            $proof.error.native_code = $nativeError.error.code
            $proof.error.native_message = $nativeError.error.message
        } catch { $proof.error.native_body_parseable = $false }
    }
    throw "Review staging stopped at $stage. Preserve partial state and inspect $output; never replay."
} finally {
    Save-ReviewStagingProof
}
