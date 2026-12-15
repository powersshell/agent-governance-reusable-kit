#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$DefinitionPath,
    [Parameter(Mandatory)][string]$ExpectedDefinitionSha256,
    [Parameter(Mandatory)][string]$OutputPath,
    [switch]$AuthorizeEnableAndTest
)
$ErrorActionPreference = 'Stop'
if (-not $AuthorizeEnableAndTest) { throw 'User-directed enable-and-test approval is required.' }
. (Join-Path $PSScriptRoot 'WorkloadContext.ps1')
$output = [IO.Path]::GetFullPath($OutputPath)
$reservation = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
$reservation.Dispose()
$proof = [ordered]@{
    started_at = [DateTimeOffset]::UtcNow.ToString('o')
    authorization = 'User directed: Just enable it and test it; existing-account private-demo exception'
    status = 'preflight'; contexts = @(); requests = @()
    flow_id = 'e0e0e0e0-0000-4000-8000-000000000018'
    definition_sha256 = $ExpectedDefinitionSha256
    boundary = 'Enable this existing private demo workflow only. No app/agent publication, sharing, permissions or business decision.'
}
function Save-EnableProof {
    $proof | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $output -Encoding utf8NoBOM
}
try {
    Save-EnableProof
    & (Join-Path $PSScriptRoot 'Invoke-WorkSurfaceReviewStaging.ps1') -Phase Verify `
        -DefinitionPath $DefinitionPath -ExpectedDefinitionSha256 $ExpectedDefinitionSha256 `
        -OutputPath ($output + '.preflight.json')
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
        $context.Subscription.Id -ne $subscription) { throw 'Actual context mismatch.' }
    $flow = Get-CapstoneWorkloadContext 'https://service.flow.microsoft.com/' $context $tenant $actor
    $dv = Get-CapstoneWorkloadContext $resource $context $tenant $actor
    $proof.contexts = @($flow.Evidence, $dv.Evidence)
    $flowRoot = 'https://api.flow.microsoft.com/providers/Microsoft.ProcessSimple/environments/' +
        'e0e0e0e0-0000-4000-8000-000000000003/flows/' + $proof.flow_id
    $workflowUri = $resource + '/api/data/v9.2/workflows(' + $proof.flow_id + ')'
    $before = Invoke-RestMethod -Uri ($workflowUri + '?$select=statecode,statuscode,_ownerid_value,clientdata') `
        -Headers $dv.Headers -Method Get -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 60
    $preflight = Get-Content -LiteralPath ($output + '.preflight.json') -Raw | ConvertFrom-Json
    if ($preflight.status -cne 'review_definition_and_two_bindings_verified_inactive' -or
        [string]::IsNullOrWhiteSpace($preflight.workflow_etag) -or
        $before.'@odata.etag' -cne $preflight.workflow_etag -or
        $before.statecode -ne 0 -or $before.statuscode -ne 1 -or
        $before._ownerid_value -cne 'e0e0e0e0-0000-4000-8000-000000000006') {
        throw 'Exact inactive workflow unresolved.'
    }
    $proof.requests += @{ operation = 'flow/start'; state = 'reserved' }
    Save-EnableProof
    try {
        $response = Invoke-WebRequest -Uri ($flowRoot + '/start?api-version=2016-11-01') `
            -Headers $flow.Headers -Method Post -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 90
        $proof.requests[-1].state = 'response_received'
        $proof.requests[-1].http_status = [int]$response.StatusCode
    } catch {
        if ([int]$_.Exception.Response.StatusCode -ne 400 -or
            $_.ErrorDetails.Message -notmatch 'CannotStartUnpublishedSolutionFlow') { throw }
        $proof.requests[-1].state = 'rejected_unpublished_solution_flow'
        $proof.requests[-1].http_status = 400
        $current = Invoke-RestMethod -Uri ($workflowUri + '?$select=statecode,statuscode,_ownerid_value,clientdata') `
            -Headers $dv.Headers -Method Get -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 60
        if ($current.'@odata.etag' -cne $before.'@odata.etag' -or $current.clientdata -cne $before.clientdata -or
            $current.statecode -ne 0 -or $current.statuscode -ne 1) { throw 'Workflow changed before native activation.' }
        $headers = $dv.Headers.Clone()
        $headers['If-Match'] = $current.'@odata.etag'
        $proof.requests += @{ operation = 'workflow/activate_existing_definition'; state = 'reserved' }
        Save-EnableProof
        $response = Invoke-WebRequest -Uri $workflowUri -Headers $headers -Method Patch `
            -ContentType 'application/json' -Body '{"statecode":1,"statuscode":2}' `
            -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 90
        $proof.requests[-1].state = 'response_received'
        $proof.requests[-1].http_status = [int]$response.StatusCode
    }
    Save-EnableProof
    $actual = Invoke-RestMethod -Uri ($flowRoot + '?api-version=2016-11-01') -Headers $flow.Headers `
        -Method Get -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 60
    $proof.engine_state = $actual.properties.state
    $proof.workflow = Invoke-RestMethod -Uri ($workflowUri + '?$select=statecode,statuscode,_ownerid_value') `
        -Headers $dv.Headers -Method Get -MaximumRedirection 0 -MaximumRetryCount 0 -TimeoutSec 60
    if ($proof.engine_state -cne 'Started') { throw 'Native engine did not report Started; inspect before any resubmission.' }
    $proof.status = 'enabled_native_integration_test_pending'
    Write-Output 'Existing workbench review enabled; native engine Started. Business integration test pending.'
} catch {
    $proof.status = 'stopped_for_reconciliation'
    $proof.error = @{ message = $_.Exception.Message }
    if ($_.Exception.Response) { $proof.error.http_status = [int]$_.Exception.Response.StatusCode }
    if ($_.ErrorDetails.Message) {
        try {
            $native = $_.ErrorDetails.Message | ConvertFrom-Json
            $proof.error.native_code = $native.error.code
            $proof.error.native_message = $native.error.message
        } catch { $proof.error.native_body_parseable = $false }
    }
    throw 'Enable stopped; inspect the permanent receipt and native state before any further mutation.'
} finally {
    Save-EnableProof
}
