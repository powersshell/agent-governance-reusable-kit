#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputPath
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'WorkloadContext.ps1')
$output = [IO.Path]::GetFullPath($OutputPath)
$reservation = [IO.File]::Open($output, [IO.FileMode]::CreateNew)
$reservation.Dispose()
$proof = [ordered]@{
    started_at = [DateTimeOffset]::UtcNow.ToString('o')
    status = 'reading'
    boundary = 'Read-only existing workbench app, current-operator tagged Tasks and exact review flow; no payload or signed-link collection.'
}
function Get-RuntimeJson([string]$Uri, [hashtable]$Headers) {
    Invoke-RestMethod -Uri $Uri -Headers $Headers -Method Get `
        -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 60
}
try {
    $tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
    $actor = 'e0e0e0e0-0000-4000-8000-000000000005'
    $subscription = 'e0e0e0e0-0000-4000-8000-000000000002'
    $resource = 'https://example-org.crm.dynamics.com'
    $raw = az account show --query '{tenantId:tenantId,id:id}' -o json
    if ($LASTEXITCODE -ne 0) { throw 'CLI context unavailable.' }
    $cli = $raw | ConvertFrom-Json
    $context = Get-AzContext
    if ($cli.tenantId -ne $tenant -or $cli.id -ne $subscription -or
        $context.Tenant.Id -ne $tenant -or $context.Subscription.TenantId -ne $tenant -or
        $context.Subscription.Id -ne $subscription) {
        throw 'CLI/Az context mismatch; no context was changed.'
    }
    $dv = Get-CapstoneWorkloadContext $resource $context $tenant $actor
    $flow = Get-CapstoneWorkloadContext 'https://service.flow.microsoft.com/' $context $tenant $actor
    $proof.contexts = @($dv.Evidence, $flow.Evidence)
    $who = Get-RuntimeJson ($resource + '/api/data/v9.2/WhoAmI') $dv.Headers
    if ($who.OrganizationId -ne 'e0e0e0e0-0000-4000-8000-000000000004' -or
        $who.UserId -ne 'e0e0e0e0-0000-4000-8000-000000000006') {
        throw 'Actual Dataverse caller/organization mismatch.'
    }
    $apps = Get-RuntimeJson ($resource +
        '/api/data/v9.2/canvasapps?$select=canvasappid,name,displayname,appopenuri,lastpublishtime&' +
        '$filter=name%20eq%20%27cap_capstonegovernanceworkbench_65491%27') $dv.Headers
    if (@($apps.value).Count -ne 1 -or $apps.'@odata.nextLink' -or
        $apps.value[0].canvasappid -ne 'e0e0e0e0-0000-4000-8000-000000000019') {
        throw 'Exact workbench app is unresolved.'
    }
    $proof.canvas_app = $apps.value[0]
    $tasks = Get-RuntimeJson ($resource +
        '/api/data/v9.2/tasks?$select=activityid,subject,subcategory,statecode,statuscode&' +
        '$filter=category%20eq%20%27capstone.agent-review.v1%27%20and%20_createdby_value%20eq%20' +
        $who.UserId + '&$top=2&$orderby=createdon%20desc') $dv.Headers
    $proof.tagged_tasks = @($tasks.value)
    $proof.task_query_bound = 2
    $proof.more_tasks = -not [string]::IsNullOrWhiteSpace($tasks.'@odata.nextLink')
    $root = 'https://api.flow.microsoft.com/providers/Microsoft.ProcessSimple/environments/' +
        'e0e0e0e0-0000-4000-8000-000000000003/flows/e0e0e0e0-0000-4000-8000-000000000018'
    $nativeFlow = Get-RuntimeJson ($root + '?api-version=2016-11-01') $flow.Headers
    $proof.engine_state = $nativeFlow.properties.state
    $runs = Get-RuntimeJson ($root + '/runs?api-version=2016-11-01&$top=2') $flow.Headers
    $proof.runs = @($runs.value | ForEach-Object {
        [ordered]@{
            id = $_.name
            status = $_.properties.status
            start_time = $_.properties.startTime
            end_time = $_.properties.endTime
            error_code = $_.properties.error.code
        }
    })
    $proof.run_query_bound = 2
    $proof.more_runs = -not [string]::IsNullOrWhiteSpace($runs.nextLink)
    $proof.status = 'native_read_completed_not_business_acceptance'
} catch {
    $proof.status = 'read_stopped'
    $proof.error = $_.Exception.Message
    throw
} finally {
    $proof.completed_at = [DateTimeOffset]::UtcNow.ToString('o')
    $proof | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $output -Encoding utf8NoBOM
}
Write-Output "Read-only native workbench receipt: $output"
