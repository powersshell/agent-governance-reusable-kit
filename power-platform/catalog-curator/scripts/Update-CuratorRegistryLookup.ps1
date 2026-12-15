[CmdletBinding(DefaultParameterSetName = 'Draft')]
param(
    [Parameter(ParameterSetName = 'Draft')][switch]$ApplyDraft,
    [Parameter(Mandatory, ParameterSetName = 'Inspect')][switch]$Inspect,
    [Parameter(Mandatory, ParameterSetName = 'Solution')][switch]$AddToSolution,
    [Parameter(Mandatory, ParameterSetName = 'Candidates')][switch]$Candidates,
    [Parameter(ParameterSetName = 'Candidates')][switch]$SaveCandidateDraft
)

$ErrorActionPreference = 'Stop'
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$subscription = 'e0e0e0e0-0000-4000-8000-000000000002'
$audience = 'https://example-org.crm.dynamics.com'
$org = 'e0e0e0e0-0000-4000-8000-000000000004'
$flowId = 'e0e0e0e0-0000-4000-8000-000000000024'
$flowName = 'Capstone Curator Registry Lookup'
$botId = 'e0e0e0e0-0000-4000-8000-000000000015'
$solutionId = 'e0e0e0e0-0000-4000-8000-000000000030'
$solutionName = 'CapstoneCatalogCurator'
$pilot = 'e0e0e0e0-0000-4000-8000-000000000010'
$alias = 'shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043'
$refName = 'cap_CapstoneCuratorRegistryRead'
$connection = 'e0e0e0e0-0000-4000-8000-0000-00000041'
$base = "$audience/api/data/v9.2"
$context = Get-AzContext
if ($context.Tenant.Id -ne $tenant -or $context.Subscription.Id -ne $subscription) {
    throw 'Az PowerShell tenant or subscription mismatch.'
}
$token = Get-AzAccessToken -TenantId $tenant -ResourceUrl "$audience/" -DefaultProfile $context
$plain = if ($token.Token -is [Security.SecureString]) {
    [Net.NetworkCredential]::new('', $token.Token).Password
} else { [string]$token.Token }
$parts = $plain.Split('.')
if ($parts.Count -ne 3) { throw 'Cannot verify Dataverse token claims.' }
$part = $parts[1].Replace('-', '+').Replace('_', '/')
$part = $part.PadRight($part.Length + ((4 - $part.Length % 4) % 4), '=')
$claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($part)) | ConvertFrom-Json
$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
if ($token.TenantId -ne $tenant -or $claims.tid -ne $tenant -or
    ([string]$claims.aud).TrimEnd('/') -cne $audience -or [long]$claims.exp -le $now + 120 -or
    ($claims.nbf -and [long]$claims.nbf -gt $now)) {
    throw 'Actual Dataverse token tenant, audience or time validity is unresolved.'
}
$headers = @{ Authorization = "Bearer $plain"; Accept = 'application/json'
    'OData-Version' = '4.0'; 'OData-MaxVersion' = '4.0' }
$plain = $null
$token = $null

function Read-Verified([string]$Relative) {
    Invoke-RestMethod "$base/$Relative" -Headers $headers -MaximumRedirection 0 -TimeoutSec 20
}

function Read-SolutionMembership([string]$ObjectId, [int]$ComponentType) {
    $filter = "_solutionid_value eq $solutionId and objectid eq $ObjectId and componenttype eq $ComponentType"
    $result = Read-Verified ('solutioncomponents?$select=solutioncomponentid&$filter=' + [uri]::EscapeDataString($filter))
    if ($result.'@odata.nextLink' -or @($result.value).Count -gt 1) {
        throw 'Ambiguous target solution membership.'
    }
    return @($result.value).Count -eq 1
}

if ((Read-Verified 'WhoAmI').OrganizationId -ne $org) { throw 'Dataverse organization mismatch.' }
$referenceQuery = 'connectionreferences?$select=connectionid,connectorid&$filter=' +
    [uri]::EscapeDataString("connectionreferencelogicalname eq '$refName'")
$ref = (Read-Verified $referenceQuery).value
if (@($ref).Count -ne 1 -or $ref.connectionid -cne $connection -or
    $ref.connectorid -cne "/providers/Microsoft.PowerApps/apis/$alias") {
    throw 'The existing approved Registry connection reference did not match exactly.'
}

$target = "workflows($flowId)"
$readDraft = "$target/Microsoft.Dynamics.CRM.RetrieveUnpublished()?`$select=name,statecode,category,workflowid,clientdata"
$draft = Read-Verified $readDraft
$etag = $draft.'@odata.etag'
if ($draft.workflowid -ne $flowId -or $draft.name -cne $flowName -or
    $draft.category -ne 5 -or $etag -notmatch '^(W/)?"[0-9]+"$') {
    throw 'The exact Registry flow or its concurrency guard is unavailable.'
}
if (!$Inspect -and !$AddToSolution -and !$Candidates -and $draft.statecode -ne 0) { throw 'The Registry flow is not off; no draft update.' }
$current = $draft.clientdata | ConvertFrom-Json -AsHashtable
$binding = $current.properties.connectionReferences[$alias]
if ($binding.connection.connectionReferenceLogicalName -cne $refName) {
    throw 'Flow binding does not identify the verified solution reference.'
}
if ($AddToSolution) {
    $solution = Read-Verified "solutions($solutionId)?`$select=uniquename,ismanaged"
    $published = Read-Verified "$target`?`$select=name,statecode,category,ismanaged"
    if ($solution.uniquename -cne $solutionName -or $solution.ismanaged -ne $false -or
        !(Read-SolutionMembership $botId 10226) -or $published.name -cne $flowName -or
        $published.category -ne 5 -or $published.statecode -ne 1 -or $published.ismanaged -ne $false) {
        throw 'Expected unmanaged Curator solution and active Registry flow could not be verified.'
    }
    $alreadyPresent = Read-SolutionMembership $flowId 29
    if (!$alreadyPresent) {
        $body = @{
            ComponentId = $flowId
            ComponentType = 29
            SolutionUniqueName = $solutionName
            AddRequiredComponents = $false
        } | ConvertTo-Json -Compress
        Invoke-RestMethod "$base/AddSolutionComponent" -Method Post -Headers $headers `
            -ContentType 'application/json' -Body $body -MaximumRedirection 0 -TimeoutSec 25 | Out-Null
        if (!(Read-SolutionMembership $flowId 29)) { throw 'Registry flow solution membership not verified after write.' }
    }
    [pscustomobject]@{ RegistryFlowInCuratorSolution = $true; AlreadyPresent = $alreadyPresent } | ConvertTo-Json
    return
}
if ($Inspect) {
    $definition = $current.properties.definition
    $route = $definition.actions.Search_registry
    $lookup = if ($route.else.actions.Search_by_name_or_id) {
        $route.else.actions.Search_by_name_or_id.actions
    } else { $route.actions }
    $listInputs = if ($lookup) { $lookup.Read_one_Registry_package_page.inputs }
        else { $definition.actions.Read_one_Registry_package_page.inputs }
    $live = $null
    try {
        $live = Read-Verified "$target`?`$select=workflowid,statecode,clientdata"
    } catch {
        if ([int]$_.Exception.Response.StatusCode -ne 404) { throw }
    }
    $liveDefinition = if ($live.clientdata) {
        ($live.clientdata | ConvertFrom-Json -AsHashtable).properties.definition
    }
    $liveRoute = $liveDefinition.actions.Search_registry
    $liveLookup = if ($liveRoute.else.actions.Search_by_name_or_id) {
        $liveRoute.else.actions.Search_by_name_or_id.actions
    } else { $liveRoute.actions }
    $bot = Read-Verified "bots($botId)?`$select=schemaname,authenticationmode,authenticationtrigger,accesscontrolpolicy,authorizedsecuritygroupids,publishedon"
    $components = Read-Verified ("botcomponents?`$select=botcomponentid,data&`$filter=" +
        [uri]::EscapeDataString("_parentbotid_value eq $botId"))
    if ($components.'@odata.nextLink') { throw 'Incomplete exact-bot component readback.' }
    $tools = @($components.value | Where-Object { $_.data -match [regex]::Escape($flowId) })
    $linked = @(
        foreach ($tool in $tools) {
            (Read-Verified "botcomponents($($tool.botcomponentid))/botcomponent_workflow?`$select=workflowid").value |
                Where-Object workflowid -EQ $flowId
        }
    )
    [pscustomobject]@{
        PublishedRecordVisible = $null -ne $live
        RegistryFlowInCuratorSolution = Read-SolutionMembership $flowId 29
        PublishedState = $live.statecode
        PublishedLookupMatchesDraft = $null -ne $live -and
            [bool]$lookup.Filter_matches.inputs.where -and
            $liveLookup.Filter_matches.inputs.where -ceq $lookup.Filter_matches.inputs.where
        CandidateRouteSaved = [bool]$route.actions.If_valid_candidate_page
        CandidateRoutePublished = [bool]$liveRoute.actions.If_valid_candidate_page
        AgentPilotAccessVerified = $bot.schemaname -ceq 'cap_catalogcurator_20261208' -and
            $bot.authenticationmode -eq 2 -and $bot.authenticationtrigger -eq 1 -and
            $bot.accesscontrolpolicy -eq 2 -and $bot.authorizedsecuritygroupids -eq $pilot
        AgentPublishedOn = $bot.publishedon
        ExactFlowToolCandidates = $tools.Count
        ExactFlowAssociations = $linked.Count
        ListHost = $listInputs.host
        ListParameters = @($listInputs.parameters.Keys | Where-Object { $_ })
        ShortlistSaved = [bool]$lookup.Filter_matches.inputs.where
        DetailSaved = [bool]$lookup.If_single_match.actions.Read_detail.inputs.parameters.id
        TriggerInputKeys = @($definition.triggers.Values[0].inputs.schema.properties.Keys)
        ResponseSchema = $definition.actions.Respond_to_the_agent.inputs.schema
        ResponseOptions = $definition.actions.Respond_to_the_agent.operationOptions
    } | ConvertTo-Json -Depth 12
    return
}
$generator = Join-Path $PSScriptRoot '..\new-curator\flows\prepare_flows.py'
if ($Candidates) {
    $liveUri = "$target`?`$select=workflowid,statecode,clientdata"
    $live = Read-Verified $liveUri
    if ($live.workflowid -ne $flowId -or $live.statecode -ne 1 -or
        $live.clientdata -cne $draft.clientdata -or !(Read-SolutionMembership $flowId 29) -or
        !(Read-SolutionMembership $botId 10226)) {
        throw 'Expected an active Registry lookup in the Curator solution with no separate saved draft.'
    }
    $candidateClientdata = $draft.clientdata | python -B $generator --add-registry-candidate-route
    if ($LASTEXITCODE -ne 0 -or !$candidateClientdata) { throw 'Candidate draft transformation rejected; no write.' }
    if ($SaveCandidateDraft) {
        $update = $headers.Clone()
        $update['If-Match'] = $etag
        $update['MSCRM.AsUnpublished'] = 'true'
        Invoke-RestMethod "$base/$target" -Method Patch -Headers $update `
            -ContentType 'application/json' -Body (@{clientdata = $candidateClientdata} | ConvertTo-Json -Compress) `
            -MaximumRedirection 0 -TimeoutSec 25 | Out-Null
        $publishedAfter = Read-Verified $liveUri
        $saved = Read-Verified $readDraft
        $comparison = @{ Expected = $candidateClientdata; Actual = $saved.clientdata } | ConvertTo-Json -Compress
        $comparison | python -B -c 'import json,sys; p=json.load(sys.stdin); sys.exit(json.loads(p["Expected"]) != json.loads(p["Actual"]))'
        $sameDraft = $LASTEXITCODE -eq 0
        if ($publishedAfter.clientdata -cne $live.clientdata -or $publishedAfter.statecode -ne 1 -or
            !$sameDraft) {
            throw 'Candidate draft or published revision did not read back as expected. Inspect before any retry.'
        }
    }
    [pscustomobject]@{ CandidateRouteGenerated = $true; CandidateDraftSaved = [bool]$SaveCandidateDraft
        PublishedFlowUnchanged = $true } | ConvertTo-Json
    return
}
$desired = $draft.clientdata | python -B $generator --configure-registry-lookup
if ($LASTEXITCODE -ne 0 -or !$desired) { throw 'Draft transformation rejected; no write.' }

if ($ApplyDraft) {
    $update = $headers.Clone()
    $update['If-Match'] = $etag
    $update['MSCRM.AsUnpublished'] = 'true'
    Invoke-RestMethod "$base/$target" -Method Patch -Headers $update `
        -ContentType 'application/json' -Body (@{clientdata = $desired} | ConvertTo-Json -Compress) `
        -MaximumRedirection 0 -TimeoutSec 25 | Out-Null
    $saved = Read-Verified $readDraft
    $savedDefinition = ($saved.clientdata | ConvertFrom-Json -AsHashtable).properties.definition
    $expected = ($desired | ConvertFrom-Json -AsHashtable).properties.definition
    if ($saved.statecode -ne 0 -or
        (Compare-Object @($savedDefinition.actions.Keys) @($expected.actions.Keys)) -or
        $savedDefinition.actions.Search_registry.actions.Filter_matches.inputs.where -cne
        $expected.actions.Search_registry.actions.Filter_matches.inputs.where -or
        $savedDefinition.actions.Respond_to_the_agent.inputs.body.evidenceJson -cne
        $expected.actions.Respond_to_the_agent.inputs.body.evidenceJson) {
        throw 'Draft save did not round-trip the expected workflow; do not publish or retry blindly.'
    }
}
[pscustomobject]@{ FlowId = $flowId; DraftSaved = [bool]$ApplyDraft; Status = 'Off'
    ExistingRegistryConnectionVerified = $true; Published = $false }
