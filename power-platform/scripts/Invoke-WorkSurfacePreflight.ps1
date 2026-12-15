#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputPath,
    [ValidateSet('Preflight', 'AppBindings', 'CreatePrivateTeam', 'VerifyPrivateTeam')][string]$Phase = 'Preflight',
    [switch]$AuthorizePrivateTeamCreation,
    [string]$ReviewedPreflightPath,
    [ValidatePattern('^[0-9a-f]{64}$')][string]$ReviewedPreflightSha256
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'WorkloadContext.ps1')
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$subscription = 'e0e0e0e0-0000-4000-8000-000000000002'
$environment = 'e0e0e0e0-0000-4000-8000-000000000003'
$organization = 'e0e0e0e0-0000-4000-8000-000000000004'
$actor = 'e0e0e0e0-0000-4000-8000-000000000005'
$resource = 'https://example-org.crm.dynamics.com'
$solutionName = 'CapstoneDiscoveryReviewProof'
$approvedTeamId = 'e0e0e0e0-0000-4000-8000-000000000011'
$stage = 'initialization'
$receipt = [ordered]@{
    schema_version = 1
    phase = $Phase
    started_at = [DateTimeOffset]::UtcNow.ToString('o')
    status = 'in_progress'
    cloud_write_attempts = 0
    licensing_checks = 0
    tenant_id = $tenant
    environment_id = $environment
    contexts = @()
    reads = @()
}

function Assert-PrivateTeamRequest($Request) {
    if ($Request.displayName -cne 'Capstone Agent Governance' -or
        $Request.visibility -cne 'Private' -or
        $Request.'template@odata.bind' -cne "https://graph.microsoft.com/v1.0/teamsTemplates('standard')" -or
        $Request.firstChannelName -cne 'Maker submissions' -or
        @($Request.members).Count -ne 1 -or
        $Request.members[0].'user@odata.bind' -cne "https://graph.microsoft.com/v1.0/users('$actor')" -or
        @($Request.members[0].roles).Count -ne 1 -or
        $Request.members[0].roles[0] -cne 'owner') {
        throw 'Team request differs from the approved private, owner-only target.'
    }
}

function Get-CheckedOperationUri([string]$Location) {
    if ($Location -cmatch "^/teams\('[0-9a-f-]{36}'\)/operations\('[0-9a-f-]{36}'\)$") {
        return 'https://graph.microsoft.com/v1.0' + $Location
    }
    if ($Location -cmatch "^https://graph\.microsoft\.com/v1\.0/teams\('[0-9a-f-]{36}'\)/operations\('[0-9a-f-]{36}'\)$") {
        return $Location
    }
    throw 'Unexpected Teams async-operation endpoint; preserve the acknowledged result.'
}

function Get-VerifiedHeader([string]$Audience, $Context) {
    $verified = Get-CapstoneWorkloadContext $Audience $Context $tenant $actor
    $receipt.contexts += $verified.Evidence
    return $verified.Headers
}

function Get-FixedJson([string]$Uri, [hashtable]$Headers) {
    $value = Invoke-RestMethod -Uri $Uri -Headers $Headers -Method Get `
        -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 60 `
        -Verbose:$false -Debug:$false
    $receipt.reads += [ordered]@{
        stage = $script:stage
        completed_at = [DateTimeOffset]::UtcNow.ToString('o')
    }
    return $value
}

function Get-CompleteCollection([string]$Uri, [hashtable]$Headers) {
    $origin = [uri]$Uri
    $items = [Collections.Generic.List[object]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new()
    do {
        if (-not $seen.Add($Uri) -or $seen.Count -gt 50) {
            throw 'Collection pagination exceeded the bounded inventory.'
        }
        $current = [uri]$Uri
        if ($current.Scheme -cne 'https' -or $current.Authority -ine $origin.Authority -or
            $current.AbsolutePath -cne $origin.AbsolutePath -or $current.UserInfo) {
            throw 'Collection continuation escaped the original endpoint.'
        }
        $page = Get-FixedJson $Uri $Headers
        if ($page.PSObject.Properties.Name -notcontains 'value' -or $page.value -isnot [array]) {
            throw 'Collection is missing its value array.'
        }
        foreach ($item in $page.value) { $items.Add($item) }
        if ($items.Count -gt 10000) { throw 'Collection exceeds bounded inventory size.' }
        $Uri = [string]$page.'@odata.nextLink'
        if (-not $Uri -and $page.nextLink) {
            throw 'Unimplemented service continuation; do not accept partial inventory.'
        }
    } while ($Uri)
    return ,$items.ToArray()
}

function Get-PrivateTeamReadback([string]$TeamId, [hashtable]$Headers) {
    $TeamId = ([guid]::ParseExact($TeamId, 'D')).ToString()
    $team = Get-FixedJson ("https://graph.microsoft.com/v1.0/teams/$TeamId" +
        '?$select=id,displayName,visibility,webUrl') $Headers
    if ($team.id -ne $TeamId -or $team.displayName -cne 'Capstone Agent Governance' -or
        $team.visibility -ine 'private') { throw 'Actual Team differs from the approved private target.' }
    $members = Get-CompleteCollection "https://graph.microsoft.com/v1.0/teams/$TeamId/members" $Headers
    if ($members.Count -ne 1 -or $members[0].userId -ne $actor -or
        @($members[0].roles).Count -ne 1 -or $members[0].roles[0] -cne 'owner') {
        throw 'Team membership differs from the approved single setup owner.'
    }
    $channels = Get-CompleteCollection ("https://graph.microsoft.com/v1.0/teams/$TeamId/channels?" +
        '$select=id,displayName,membershipType') $Headers
    if ($channels.Count -ne 1 -or $channels[0].displayName -cne 'Maker submissions' -or
        $channels[0].membershipType -cne 'standard') {
        throw 'Initial Team channel differs from the approved target.'
    }
    return [pscustomobject]@{
        team = $team | Select-Object id,displayName,visibility,webUrl
        channels = @($channels | Select-Object id,displayName,membershipType)
        member_count = $members.Count
    }
}

$output = [IO.Path]::GetFullPath($OutputPath)
if (Test-Path -LiteralPath $output) { throw 'Preflight receipt already exists; choose a fresh path.' }
if (-not (Test-Path -LiteralPath (Split-Path $output -Parent) -PathType Container)) {
    throw 'Receipt parent directory must already exist.'
}
if ($Phase -eq 'CreatePrivateTeam') {
    if (-not $AuthorizePrivateTeamCreation -or -not $ReviewedPreflightPath -or
        -not $ReviewedPreflightSha256) {
        throw 'Private Team creation requires explicit authorization and a reviewed preflight hash.'
    }
    if ((Get-FileHash -LiteralPath $ReviewedPreflightPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne
        $ReviewedPreflightSha256) { throw 'Reviewed preflight content changed.' }
    $reviewed = Get-Content -LiteralPath $ReviewedPreflightPath -Raw | ConvertFrom-Json
    if ($reviewed.status -cne 'read_only_reconciliation_complete' -or
        $reviewed.tenant_id -ne $tenant -or $reviewed.environment_id -ne $environment -or
        [DateTimeOffset]::Parse($reviewed.completed_at) -lt [DateTimeOffset]::UtcNow.AddMinutes(-30) -or
        [DateTimeOffset]::Parse($reviewed.completed_at) -gt [DateTimeOffset]::UtcNow) {
        throw 'Reviewed preflight scope, state or freshness differs.'
    }
} elseif ($AuthorizePrivateTeamCreation -or $ReviewedPreflightPath -or $ReviewedPreflightSha256) {
    throw 'Team creation arguments cannot accompany a read-only phase.'
}
try {
    $stage = 'azure-context'
    $raw = & az account show --query '{tenantId:tenantId,id:id}' -o json 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Azure CLI context unavailable.' }
    $cli = $raw | ConvertFrom-Json
    $context = Get-AzContext
    if ($cli.tenantId -ne $tenant -or $cli.id -ne $subscription -or
        $context.Tenant.Id -ne $tenant -or $context.Subscription.TenantId -ne $tenant -or
        $context.Subscription.Id -ne $subscription) {
        throw 'CLI/Az tenant or subscription differs; no context was changed.'
    }
    $stage = 'dataverse-context'
    $dv = Get-VerifiedHeader $resource $context
    $who = Get-FixedJson ($resource + '/api/data/v9.2/WhoAmI') $dv
    if ($who.OrganizationId -ne $organization -or
        $who.UserId -ne 'e0e0e0e0-0000-4000-8000-000000000006') {
        throw 'Actual Dataverse organization/caller differs.'
    }
    $receipt.organization_id = $who.OrganizationId
    $stage = 'powerapps-environment'
    $pa = Get-VerifiedHeader 'https://service.powerapps.com/' $context
    $envUri = "https://api.bap.microsoft.com/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments/$environment" +
        '?api-version=2021-04-01'
    $env = Get-FixedJson $envUri $pa
    if ($env.name -ne $environment -or $env.properties.tenantId -ne $tenant -or
        $env.properties.environmentSku -ne 'Sandbox' -or
        ([string]$env.properties.linkedEnvironmentMetadata.instanceUrl).TrimEnd('/') -ine $resource) {
        throw 'Power Apps environment/tenant/Sandbox/organization mismatch.'
    }
    $stage = 'solution'
    $solutions = Get-CompleteCollection ($resource +
        "/api/data/v9.2/solutions?`$filter=uniquename eq '$solutionName'&" +
        '$select=solutionid,uniquename,version,ismanaged,_publisherid_value') $dv
    if ($solutions.Count -ne 1 -or $solutions[0].ismanaged -cne $false) {
        throw 'Expected existing unmanaged solution is unresolved.'
    }
    $receipt.solution = $solutions[0] | Select-Object solutionid,uniquename,version,ismanaged,_publisherid_value
    $stage = 'solution-components'
    $components = Get-CompleteCollection ($resource +
        "/api/data/v9.2/solutioncomponents?`$filter=_solutionid_value eq $($solutions[0].solutionid)&" +
        '$select=componenttype,objectid,rootcomponentbehavior') $dv
    $receipt.solution_components = @($components | Select-Object componenttype,objectid,rootcomponentbehavior)
    $stage = 'canvas-apps'
    $apps = Get-CompleteCollection ($resource +
        '/api/data/v9.2/canvasapps?$select=canvasappid,name,displayname,appopenuri,lastpublishtime') $dv
    $receipt.canvas_apps = @($apps | Select-Object canvasappid,name,displayname,appopenuri,lastpublishtime)
    if ($Phase -eq 'AppBindings') {
        $stage = 'task-metadata'
        $receipt.task_metadata = Get-FixedJson ($resource +
            "/api/data/v9.2/EntityDefinitions(LogicalName='task')?" +
            '$select=LogicalName,SchemaName,EntitySetName,PrimaryIdAttribute,PrimaryNameAttribute,DisplayName,DisplayCollectionName') $dv
        $receipt.task_attributes = Get-CompleteCollection ($resource +
            "/api/data/v9.2/EntityDefinitions(LogicalName='task')/Attributes?" +
            '$select=LogicalName,SchemaName,AttributeType,DisplayName,IsValidForCreate,IsValidForUpdate,RequiredLevel&' +
            '$filter=' + ((@('activityid','subject','description','category','subcategory','statecode',
                'statuscode','ownerid','createdby') | ForEach-Object { "LogicalName eq '$_'" }) -join ' or ')) $dv
        $receipt.task_choices = @()
        foreach ($choice in @(
            @{ name = 'statecode'; type = 'StateAttributeMetadata' },
            @{ name = 'statuscode'; type = 'StatusAttributeMetadata' }
        )) {
            $receipt.task_choices += Get-FixedJson ($resource +
                "/api/data/v9.2/EntityDefinitions(LogicalName='task')/Attributes(LogicalName='$($choice.name)')/" +
                "Microsoft.Dynamics.CRM.$($choice.type)?`$expand=OptionSet") $dv
        }
        $stage = 'app-connections'
        $connections = Get-CompleteCollection (
            'https://api.powerapps.com/providers/Microsoft.PowerApps/connections?api-version=2016-11-01' +
            '&$filter=environment%20eq%20%27' + $environment + '%27') $pa
        $receipt.app_connections = @($connections | Where-Object {
            $_.properties.apiId -in @(
                '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps',
                '/providers/Microsoft.PowerApps/apis/shared_approvals'
            )
        } | ForEach-Object {
            [ordered]@{
                id = $_.id; name = $_.name; api_id = $_.properties.apiId
                environment_id = $_.properties.environment.name
                creator_id = $_.properties.createdBy.id
                statuses = @($_.properties.statuses | ForEach-Object status)
                authentication_type = $_.properties.connectionParametersSet.name
                is_expected_operator = $_.properties.createdBy.id -eq $actor
            }
        })
        $stage = 'app-connection-references'
        $receipt.app_connection_references = Get-CompleteCollection ($resource +
            '/api/data/v9.2/connectionreferences?' +
            '$select=connectionreferenceid,connectionreferencelogicalname,connectionid,connectorid,statecode&' +
            '$filter=startswith(connectionreferencelogicalname,''cap_'')') $dv
        $stage = 'existing-review-flows'
        $receipt.existing_flow_metadata = Get-CompleteCollection ($resource +
            '/api/data/v9.2/workflows?' +
            '$select=workflowid,name,category,statecode,_ownerid_value&' +
            '$filter=category eq 5 and startswith(name,''Capstone'')') $dv
        $receipt.status = 'complete'
        Write-Output 'Read-only app binding inventory complete; no Graph calls or cloud writes.'
        return
    }
    $stage = 'authority-schema'
    $tableFilter = @(
        'cap_businessscopeversion', 'cap_sponsorattestation', 'cap_boarddecision',
        'cap_authorityhead', 'cap_governanceobservation',
        'cap_standingpolicyrevision', 'cap_policyevaluationreceipt'
    ) | ForEach-Object { "LogicalName eq '$_'" }
    $tables = Get-CompleteCollection ($resource +
        '/api/data/v9.2/EntityDefinitions?$filter=' + ($tableFilter -join ' or ') + '&' +
        '$select=LogicalName,MetadataId,EntitySetName,IsOptimisticConcurrencyEnabled,IsAuditEnabled') $dv
    $receipt.capstone_tables = @($tables | Select-Object LogicalName,MetadataId,EntitySetName,
        IsOptimisticConcurrencyEnabled,IsAuditEnabled)
    $stage = 'authority-assembly'
    $assemblies = Get-CompleteCollection ($resource +
        '/api/data/v9.2/pluginassemblies?$filter=name eq ''Capstone.NativeAuthority''&' +
        '$select=pluginassemblyid,name,version,isolationmode,sourcetype') $dv
    $receipt.authority_assemblies = @($assemblies | Select-Object pluginassemblyid,name,version,isolationmode,sourcetype)
    $stage = 'capstone-flows'
    $flowIds = @($components | Where-Object { $_.componenttype -eq 29 } | ForEach-Object { $_.objectid })
    $receipt.solution_flows = @()
    foreach ($id in $flowIds) {
        $guid = [guid]::ParseExact($id, 'D')
        $flow = Get-FixedJson ($resource + "/api/data/v9.2/workflows($guid)?" +
            '$select=workflowid,name,category,statecode,statuscode,type') $dv
        $receipt.solution_flows += $flow | Select-Object workflowid,name,category,statecode,statuscode,type
    }
    $stage = 'graph-context'
    $graph = Get-VerifiedHeader 'https://graph.microsoft.com/' $context
    $orgs = Get-CompleteCollection 'https://graph.microsoft.com/v1.0/organization?$select=id' $graph
    if ($orgs.Count -ne 1 -or $orgs[0].id -ne $tenant) {
        throw 'Graph actual organization differs.'
    }
    $stage = 'capstone-teams'
    $groups = Get-CompleteCollection (
        'https://graph.microsoft.com/v1.0/groups?$filter=startswith(displayName,''Capstone'')&' +
        '$select=id,displayName,resourceProvisioningOptions') $graph
    $receipt.capstone_groups = @($groups | Select-Object id,displayName,resourceProvisioningOptions)
    $receipt.capstone_teams = @()
    foreach ($group in @($groups | Where-Object {
        $Phase -ne 'VerifyPrivateTeam' -and $_.resourceProvisioningOptions -contains 'Team'
    })) {
        $channels = Get-CompleteCollection (
            "https://graph.microsoft.com/v1.0/teams/$($group.id)/channels?" +
            '$select=id,displayName,membershipType') $graph
        $receipt.capstone_teams += [ordered]@{
            team_id = $group.id
            channels = @($channels | Select-Object id,displayName,membershipType)
        }
    }
    if ($Phase -eq 'CreatePrivateTeam') {
        $stage = 'private-team-create'
        if (@($groups | Where-Object { $_.displayName -ieq 'Capstone Agent Governance' }).Count -ne 0) {
            throw 'Named target already exists; reconcile it instead of creating another Team.'
        }
        $request = [ordered]@{
            'template@odata.bind' = "https://graph.microsoft.com/v1.0/teamsTemplates('standard')"
            displayName = 'Capstone Agent Governance'
            description = 'Restricted capstone maker submission and governance work surface.'
            visibility = 'Private'
            firstChannelName = 'Maker submissions'
            members = @(@{
                '@odata.type' = '#microsoft.graph.aadUserConversationMember'
                roles = @('owner')
                'user@odata.bind' = "https://graph.microsoft.com/v1.0/users('$actor')"
            })
        }
        Assert-PrivateTeamRequest $request
        $reservationPath = Join-Path (Split-Path $output -Parent) 'capstone-private-team-create.reservation.json'
        $reservation = [IO.File]::Open($reservationPath, [IO.FileMode]::CreateNew,
            [IO.FileAccess]::Write, [IO.FileShare]::Read)
        try {
            $intent = [ordered]@{
                tenant_id = $tenant
                phase = $Phase
                started_at = [DateTimeOffset]::UtcNow.ToString('o')
                reviewed_preflight_sha256 = $ReviewedPreflightSha256
                receipt_path = $output
                request = $request
            } | ConvertTo-Json -Depth 10
            $bytes = [Text.UTF8Encoding]::new($false).GetBytes($intent)
            $reservation.Write($bytes, 0, $bytes.Length)
            $reservation.Flush($true)
        } finally { $reservation.Dispose() }
        $receipt.cloud_write_attempts = 1
        $response = Invoke-WebRequest -Method Post -Uri 'https://graph.microsoft.com/v1.0/teams' `
            -Headers $graph -ContentType 'application/json' -Body ($request | ConvertTo-Json -Depth 10) `
            -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 60 -Verbose:$false -Debug:$false
        $receipt.create_http_status = [int]$response.StatusCode
        $receipt.operation_location = [string]($response.Headers.Location | Select-Object -First 1)
        $ackPath = $output + '.acknowledged.json'
        $ack = [IO.File]::Open($ackPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::Read)
        try {
            $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($receipt | ConvertTo-Json -Depth 20) + "`n")
            $ack.Write($bytes, 0, $bytes.Length)
            $ack.Flush($true)
        } finally { $ack.Dispose() }
        if ($response.StatusCode -ne 202) { throw 'Unexpected Team creation response; do not retry.' }
        $operationUri = Get-CheckedOperationUri $receipt.operation_location
        $stage = 'private-team-operation'
        $deadline = [DateTimeOffset]::UtcNow.AddMinutes(5)
        do {
            $operation = Get-FixedJson $operationUri $graph
            $receipt.team_operation = $operation | Select-Object id,status,targetResourceId,targetResourceLocation
            if ($operation.status -eq 'succeeded') { break }
            if ($operation.status -eq 'failed') { throw 'Native Teams creation operation failed; reconcile without retry.' }
            if ($operation.status -notin @('notStarted', 'inProgress')) {
                throw 'Unknown native Teams operation state.'
            }
            if ([DateTimeOffset]::UtcNow -ge $deadline) {
                throw 'Team operation exceeded its five-minute observation window; do not recreate.'
            }
            Start-Sleep -Seconds 5
        } while ($true)
        $teamId = ([guid]::ParseExact($operation.targetResourceId, 'D')).ToString()
        $stage = 'private-team-readback'
        $verified = Get-PrivateTeamReadback $teamId $graph
        $receipt.created_team = $verified.team
        $receipt.created_team_channels = $verified.channels
        $receipt.verified_member_count = $verified.member_count
        $receipt.status = 'private_team_target_verified_app_not_deployed'
    } elseif ($Phase -eq 'VerifyPrivateTeam') {
        $stage = 'existing-private-team-readback'
        if (@($groups | Where-Object {
            $_.id -eq $approvedTeamId -and $_.displayName -ceq 'Capstone Agent Governance' -and
            $_.resourceProvisioningOptions -contains 'Team'
        }).Count -ne 1) { throw 'Previously acknowledged Team is absent or differs; do not recreate it.' }
        $verified = Get-PrivateTeamReadback $approvedTeamId $graph
        $receipt.verified_team = $verified.team
        $receipt.verified_team_channels = $verified.channels
        $receipt.verified_member_count = $verified.member_count
        $receipt.status = 'private_team_target_verified_app_not_deployed'
    } else {
        $receipt.status = 'read_only_reconciliation_complete'
    }
} catch {
    $receipt.status = 'blocked'
    $receipt.blocked_stage = $stage
    $receipt.error_type = $_.Exception.GetType().FullName
    $status = $null
    if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
        $status = [int]$_.Exception.Response.StatusCode
    }
    $receipt.http_status = $status
    Write-Error "Work-surface $Phase blocked at $stage ($($receipt.error_type), HTTP $status)." -ErrorAction Continue
} finally {
    $receipt.completed_at = [DateTimeOffset]::UtcNow.ToString('o')
    $stream = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    try {
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($receipt | ConvertTo-Json -Depth 20) + "`n")
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
    $dv = $null; $pa = $null; $graph = $null
}
if ($receipt.status -eq 'blocked') { throw "Work-surface $Phase incomplete. Receipt: $output" }
Write-Output "Work-surface $Phase complete. Receipt: $output"
