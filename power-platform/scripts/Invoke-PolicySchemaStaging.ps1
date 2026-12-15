#requires -Version 7.0
<#
.SYNOPSIS
December 8 approved schema-only staging. Default Preflight is read-only.
.NOTES
No business rows, roles, identities, workflows, plug-ins or publication requests.
Every metadata POST has a durable single-use reservation. Never reset one to retry.
Creation is not atomic across objects; reconcile a partial/uncertain run read-only.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputPath,
    [ValidateSet('Preflight', 'Apply', 'Readback', 'CreateReceiptKeyOnce')][string]$Phase = 'Preflight',
    [switch]$AuthorizeSchemaStaging,
    [string]$ReviewedPreflightPath,
    [ValidatePattern('^[0-9a-f]{64}$')][string]$ReviewedPreflightSha256,
    [string]$ReviewedFailedApplyPath,
    [ValidatePattern('^[0-9a-f]{64}$')][string]$ReviewedFailedApplySha256
)

$ErrorActionPreference = 'Stop'
if ($MyInvocation.InvocationName -eq '.') { throw 'Execute this runner; do not dot-source it.' }
. (Join-Path $PSScriptRoot 'WorkloadContext.ps1')
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$generator = Join-Path $project 'power-platform\generators\prepare_policy_schema_staging.py'
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$subscription = 'e0e0e0e0-0000-4000-8000-000000000002'
$actor = 'e0e0e0e0-0000-4000-8000-000000000005'
$environment = 'e0e0e0e0-0000-4000-8000-000000000003'
$organization = 'e0e0e0e0-0000-4000-8000-000000000004'
$expectedUser = 'e0e0e0e0-0000-4000-8000-000000000006'
$resource = 'https://example-org.crm.dynamics.com'
$base = $resource + '/api/data/v9.2/'
$solution = 'CapstoneDiscoveryReviewProof'
$solutionId = 'e0e0e0e0-0000-4000-8000-000000000016'
$publisherId = 'e0e0e0e0-0000-4000-8000-000000000017'
$tables = @('cap_standingpolicyrevision', 'cap_policyevaluationreceipt', 'cap_authorityhead')
$output = [IO.Path]::GetFullPath($OutputPath)
$reservationDirectory = Join-Path $project '.local-data\policy-schema-staging-v1'
$writing = $Phase -in @('Apply', 'CreateReceiptKeyOnce')
$receipt = [ordered]@{
    phase = $Phase; started_at = [DateTimeOffset]::UtcNow.ToString('o')
    status = 'initializing'; tenant_id = $tenant; environment_id = $environment
    solution_id = $solutionId; cloud_write_attempts = 0; contexts = @()
    schema_complete = $false; runtime_authority_activated = $false
    business_record_writes = 0; role_assignments = 0; publication_requests = 0
}
$journal = $null; $lock = $null; $dv = $null

function Write-NewJson([string]$Path, $Value) {
    $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    try {
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes(
            (($Value | ConvertTo-Json -Depth 100) + [Environment]::NewLine))
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
}

function Get-TextHash([string]$Text) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
        [Text.Encoding]::UTF8.GetBytes($Text))).ToLowerInvariant()
}

function Get-SourceFingerprint {
    $paths = @(
        $PSCommandPath, (Join-Path $PSScriptRoot 'WorkloadContext.ps1'), $generator,
        (Join-Path $project 'discovery\prepare_discovery.py'),
        (Join-Path $project 'power-platform\generators\prepare_native_authority_backend.py')
    )
    Get-TextHash ((@($paths | ForEach-Object {
        (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    })) -join '|')
}

function Add-Event([string]$Kind, $Data) {
    $entry = @{ at = [DateTimeOffset]::UtcNow.ToString('o'); kind = $Kind; data = $Data }
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(
        (($entry | ConvertTo-Json -Depth 40 -Compress) + [Environment]::NewLine))
    $journal.Write($bytes, 0, $bytes.Length)
    $journal.Flush($true)
}

function Get-Json([string]$Path, [hashtable]$Headers = $dv) {
    if ($Path -match '^[a-zA-Z]+:' -or $Path.StartsWith('/') -or $Path.Contains('..')) {
        throw 'Only fixed relative Dataverse paths are permitted.'
    }
    Invoke-RestMethod -Method Get -Uri ($base + $Path) -Headers $Headers `
        -MaximumRetryCount 0 -MaximumRedirection 0 -TimeoutSec 120 -Verbose:$false -Debug:$false
}

function Get-Collection([string]$Path) {
    $result = Get-Json $Path
    if ($result.value -isnot [array] -or $result.'@odata.nextLink' -or $result.nextLink) {
        throw 'Incomplete bounded native collection; absence is not established.'
    }
    return ,$result.value
}

function Assert-Contexts {
    $cliRaw = & az account show --query '{tenantId:tenantId,id:id}' -o json 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Azure CLI context unavailable.' }
    $cli = $cliRaw | ConvertFrom-Json
    $context = Get-AzContext
    if ($cli.tenantId -ne $tenant -or $cli.id -ne $subscription -or
        $context.Tenant.Id -ne $tenant -or $context.Subscription.TenantId -ne $tenant -or
        $context.Subscription.Id -ne $subscription) {
        throw 'CLI/Az tenant or subscription mismatch; no shared context changed.'
    }
    $verified = Get-CapstoneWorkloadContext $resource $context $tenant $actor
    $script:dv = $verified.Headers
    $receipt.contexts += $verified.Evidence
    $who = Get-Json 'WhoAmI'
    if ($who.UserId -ne $expectedUser -or $who.OrganizationId -ne $organization) {
        throw 'Actual Dataverse organization/caller mismatch.'
    }
    $user = Get-Json ("systemusers($expectedUser)?" +
        '$select=systemuserid,azureactivedirectoryobjectid,isdisabled')
    if ($user.systemuserid -ne $expectedUser -or $user.azureactivedirectoryobjectid -ne $actor -or
        $user.isdisabled -cne $false) { throw 'Actual native caller binding is unresolved.' }
    $pa = Get-CapstoneWorkloadContext 'https://service.powerapps.com/' $context $tenant $actor
    $receipt.contexts += $pa.Evidence
    $env = Invoke-RestMethod -Method Get -Headers $pa.Headers -Uri (
        "https://api.bap.microsoft.com/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments/$environment" +
        '?api-version=2021-04-01') -MaximumRetryCount 0 -MaximumRedirection 0 -TimeoutSec 120 `
        -Verbose:$false -Debug:$false
    if ($env.name -ne $environment -or $env.properties.tenantId -ne $tenant -or
        $env.properties.environmentSku -ne 'Sandbox' -or
        ([string]$env.properties.linkedEnvironmentMetadata.instanceUrl).TrimEnd('/') -ine $resource) {
        throw 'Actual environment/tenant/Sandbox/organization mismatch.'
    }
    $nativeSolution = Get-Json ("solutions($solutionId)?" +
        '$select=solutionid,uniquename,ismanaged,_publisherid_value')
    $publisher = Get-Json ("publishers($publisherId)?" + '$select=publisherid,customizationprefix')
    if ($nativeSolution.solutionid -ne $solutionId -or $nativeSolution.uniquename -cne $solution -or
        $nativeSolution.ismanaged -cne $false -or $nativeSolution._publisherid_value -ne $publisherId -or
        $publisher.publisherid -ne $publisherId -or $publisher.customizationprefix -cne 'cap') {
        throw 'Existing solution/publisher differs.'
    }
    Add-Event 'actual_contexts_verified' @{ tenant = $tenant; actor = $actor; organization = $organization }
}

function Get-Snapshot {
    $filter = ($tables | ForEach-Object { "LogicalName eq '$_'" }) -join ' or '
    $rows = Get-Collection ("EntityDefinitions?`$filter=$filter&" +
        '$select=MetadataId,LogicalName,SchemaName,EntitySetName,OwnershipType,HasActivities,HasNotes,' +
        'IsActivity,IsOptimisticConcurrencyEnabled,IsAuditEnabled,IsManaged,IsCustomEntity,' +
        'PrimaryIdAttribute,PrimaryNameAttribute&$expand=Attributes,Keys')
    $components = Get-Collection ("solutioncomponents?`$filter=_solutionid_value eq $solutionId " +
        'and componenttype eq 1&$select=objectid')
    $presence = @{}
    foreach ($row in $rows) {
        if ($row.LogicalName -eq 'cap_authorityhead') { continue }
        if ($row.LogicalName -notin $tables -or $row.EntitySetName -cne ($row.LogicalName + 's') -or
            $row.PrimaryIdAttribute -cne ($row.LogicalName + 'id')) { throw 'Unexpected metadata binding.' }
        $first = Get-Collection ($row.EntitySetName + '?$select=' + $row.PrimaryIdAttribute + '&$top=1')
        $presence[$row.LogicalName] = $first.Count -gt 0
    }
    return @{ tables = @($rows); row_presence = $presence
        solution_table_ids = @($components | ForEach-Object { $_.objectid }) }
}

function Get-Plan($Snapshot, [string]$SnapshotPath) {
    Write-NewJson $SnapshotPath $Snapshot
    $raw = & python $generator --snapshot $SnapshotPath
    if ($LASTEXITCODE -ne 0) { throw 'Exact schema inspection failed; no implicit repairs are permitted.' }
    return ($raw | ConvertFrom-Json)
}

function Assert-StagingRequest($Request) {
    $table = [string]$Request.table
    if ($Request.kind -ceq 'table') {
        if ($table -notin $tables[0..1] -or $Request.path -cne 'EntityDefinitions' -or
            $Request.body.SchemaName.ToLowerInvariant() -cne $table) {
            throw 'Table creation escaped the approved scope.'
        }
    } elseif ($Request.kind -ceq 'attribute') {
        if ($table -cne 'cap_authorityhead' -or
            $Request.path -cne "EntityDefinitions(LogicalName='cap_authorityhead')/Attributes" -or
            $Request.body.SchemaName -cnotin @('cap_currentpolicyid', 'cap_currentpolicysequence')) {
            throw 'Column creation escaped the approved scope.'
        }
    } elseif ($Request.kind -ceq 'key') {
        if ($table -notin $tables[0..1] -or
            $Request.path -cne "EntityDefinitions(LogicalName='$table')/Keys") {
            throw 'Key creation escaped the approved scope.'
        }
    } else { throw 'Request kind is outside the approved schema scope.' }
}

function Send-Once($Request) {
    Assert-StagingRequest $Request
    $body = $Request.body | ConvertTo-Json -Depth 100 -Compress
    $intent = $Request.kind + '|' + $Request.table + '|' + $Request.body.SchemaName
    $suffix = if ($Phase -eq 'CreateReceiptKeyOnce') { '.fresh-receipt-key-01' } else { '' }
    $reservation = Join-Path $reservationDirectory ((Get-TextHash $intent) + $suffix + '.reservation.json')
    Write-NewJson $reservation @{
        tenant = $tenant; environment = $environment; solution = $solutionId
        intent = $intent; body_sha256 = Get-TextHash $body; source_fingerprint = $receipt.source_fingerprint
        started_at = [DateTimeOffset]::UtcNow.ToString('o'); receipt = $output
    }
    $headers = @{} + $dv
    $headers['MSCRM.SolutionUniqueName'] = $solution
    $headers['OData-Version'] = '4.0'
    $headers['OData-MaxVersion'] = '4.0'
    $receipt.cloud_write_attempts++
    Add-Event 'post_started_no_retry' @{ intent = $intent; path = $Request.path; body_sha256 = Get-TextHash $body }
    $response = Invoke-WebRequest -Method Post -Uri ($base + $Request.path) -Headers $headers `
        -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) `
        -MaximumRetryCount 0 -MaximumRedirection 0 -TimeoutSec 300 -Verbose:$false -Debug:$false
    $entityId = [string]($response.Headers['OData-EntityId'] | Select-Object -First 1)
    Add-Event 'post_acknowledged_not_verified' @{
        intent = $intent; http_status = [int]$response.StatusCode; entity_id = $entityId
    }
    if ([int]$response.StatusCode -notin @(200, 201, 204)) { throw 'Unexpected metadata response; reconcile without retry.' }
}

function Assert-ReceiptKeyRecoveryPlan($Plan, $Snapshot) {
    if (@($Plan.requests).Count -ne 1 -or @($Plan.pending_keys).Count -ne 0) {
        throw 'Recovery requires one missing key and four already Active revision keys.'
    }
    $request = $Plan.requests[0]
    Assert-StagingRequest $request
    $receiptTables = @($Snapshot.tables | Where-Object { $_.LogicalName -ceq 'cap_policyevaluationreceipt' })
    if ($request.kind -cne 'key' -or $request.table -cne 'cap_policyevaluationreceipt' -or
        $request.body.SchemaName -cne 'cap_PolicyReceiptRequestKey' -or
        @($request.body.KeyAttributes).Count -ne 1 -or $request.body.KeyAttributes[0] -cne 'cap_requestid' -or
        $receiptTables.Count -ne 1 -or
        $receiptTables[0].MetadataId -ne 'e0e0e0e0-0000-4000-8000-000000000036') {
        throw 'Fresh creation is restricted to the one acknowledged receipt table/request key.'
    }
}

function Assert-FailedReceiptKeyAttempt($Plan) {
    if ((Get-FileHash -LiteralPath $ReviewedFailedApplyPath).Hash.ToLowerInvariant() -cne
        $ReviewedFailedApplySha256) { throw 'Reviewed failed receipt changed.' }
    $failed = Get-Content -LiteralPath $ReviewedFailedApplyPath -Raw | ConvertFrom-Json
    if ($failed.phase -cne 'Apply' -or $failed.status -cne 'blocked' -or
        $failed.tenant_id -ne $tenant -or $failed.environment_id -ne $environment -or
        $failed.solution_id -ne $solutionId -or $failed.cloud_write_attempts -ne 9 -or
        $failed.plan.manifest_sha256 -cne $Plan.manifest_sha256 -or $failed.error -notmatch '\b400\b') {
        throw 'Original failed apply does not match the reviewed one-key recovery.'
    }
    $events = @(Get-Content -LiteralPath ($ReviewedFailedApplyPath + '.journal.jsonl') |
        ForEach-Object { $_ | ConvertFrom-Json })
    $starts = @($events | Where-Object { $_.kind -ceq 'post_started_no_retry' })
    $acks = @($events | Where-Object { $_.kind -ceq 'post_acknowledged_not_verified' })
    $intent = 'key|cap_policyevaluationreceipt|cap_PolicyReceiptRequestKey'
    $bodyHash = Get-TextHash ($Plan.requests[0].body | ConvertTo-Json -Depth 100 -Compress)
    if ($starts.Count -ne 9 -or $acks.Count -ne 8 -or
        $starts[-1].data.intent -cne $intent -or $starts[-1].data.body_sha256 -cne $bodyHash -or
        @($acks | Where-Object { $_.data.intent -ceq $intent }).Count -ne 0) {
        throw 'Original journal is not eight acknowledgments followed by this unacknowledged key.'
    }
    $originalPath = Join-Path $reservationDirectory ((Get-TextHash $intent) + '.reservation.json')
    $original = Get-Content -LiteralPath $originalPath -Raw | ConvertFrom-Json
    if ($original.intent -cne $intent -or $original.body_sha256 -cne $bodyHash -or
        $original.tenant -ne $tenant -or $original.environment -ne $environment -or
        $original.solution -ne $solutionId) { throw 'Original permanent reservation differs.' }
    $receipt.prior_failed_attempt = @{
        receipt_sha256 = $ReviewedFailedApplySha256
        journal_sha256 = (Get-FileHash -LiteralPath ($ReviewedFailedApplyPath + '.journal.jsonl')).Hash.ToLowerInvariant()
        original_reservation_sha256 = (Get-FileHash -LiteralPath $originalPath).Hash.ToLowerInvariant()
    }
}

if (Test-Path -LiteralPath $output) { throw 'Choose a new immutable receipt path.' }
if (-not (Test-Path -LiteralPath (Split-Path $output -Parent) -PathType Container)) {
    throw 'Receipt parent must already exist.'
}
if ($writing) {
    if (-not $AuthorizeSchemaStaging -or -not $ReviewedPreflightPath -or -not $ReviewedPreflightSha256) {
        throw 'Schema staging requires explicit authorization and a reviewed preflight hash.'
    }
    if ((Get-FileHash -LiteralPath $ReviewedPreflightPath).Hash.ToLowerInvariant() -cne $ReviewedPreflightSha256) {
        throw 'Reviewed preflight content changed.'
    }
    $reviewed = Get-Content -LiteralPath $ReviewedPreflightPath -Raw | ConvertFrom-Json
    $completed = [DateTimeOffset]::Parse($reviewed.completed_at)
    if ($reviewed.phase -cne 'Preflight' -or $reviewed.status -cne 'read_only_schema_preflight_complete' -or
        $reviewed.tenant_id -ne $tenant -or $reviewed.environment_id -ne $environment -or
        $reviewed.solution_id -ne $solutionId -or $reviewed.cloud_write_attempts -ne 0 -or
        $completed -lt [DateTimeOffset]::UtcNow.AddMinutes(-15) -or $completed -gt [DateTimeOffset]::UtcNow) {
        throw 'Reviewed preflight scope/state/freshness differs.'
    }
} elseif ($AuthorizeSchemaStaging -or $ReviewedPreflightPath -or $ReviewedPreflightSha256) {
    throw 'Write authorization arguments cannot accompany a read-only phase.'
}
if ($Phase -eq 'CreateReceiptKeyOnce') {
    if (-not $ReviewedFailedApplyPath -or -not $ReviewedFailedApplySha256) {
        throw 'Fresh receipt-key creation requires the reviewed failed apply and its SHA256.'
    }
} elseif ($ReviewedFailedApplyPath -or $ReviewedFailedApplySha256) {
    throw 'Failed-apply arguments require the explicit single receipt-key recovery phase.'
}

try {
    $journal = [IO.File]::Open(($output + '.journal.jsonl'), [IO.FileMode]::CreateNew,
        [IO.FileAccess]::Write, [IO.FileShare]::Read)
    $receipt.source_fingerprint = Get-SourceFingerprint
    if ($writing) {
        if ($reviewed.source_fingerprint -cne $receipt.source_fingerprint) { throw 'Reviewed source changed.' }
        [void][IO.Directory]::CreateDirectory($reservationDirectory)
        $lock = [IO.File]::Open((Join-Path $reservationDirectory 'writer.lock'),
            [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    }
    Assert-Contexts
    $snapshot = Get-Snapshot
    $plan = Get-Plan $snapshot ($output + '.before.json')
    $receipt.plan = $plan
    if ($Phase -eq 'Readback') {
        $receipt.key_jobs = @(foreach ($table in $snapshot.tables) {
            if ($table.LogicalName -eq 'cap_authorityhead') { continue }
            foreach ($key in $table.Keys) {
                $job = [guid]::Empty
                if (-not [guid]::TryParse([string]$key.AsyncJob, [ref]$job) -or $job -eq [guid]::Empty) {
                    [pscustomobject]@{
                        key = $key.SchemaName; native_index_status = $key.EntityKeyIndexStatus
                        job_diagnostic = 'No nonzero job reference returned; no job-level proof claimed.'
                    }
                    continue
                }
                Get-Json ("asyncoperations($job)?" +
                    '$select=asyncoperationid,statecode,statuscode,errorcode,createdon,startedon,completedon,postponeuntil')
            }
        })
    }
    if ($writing) {
        if ($plan.manifest_sha256 -cne $reviewed.plan.manifest_sha256 -or
            $plan.state_sha256 -cne $reviewed.plan.state_sha256) {
            throw 'Native state or exact reviewed schema changed; obtain a fresh preflight.'
        }
        if ($Phase -eq 'CreateReceiptKeyOnce') {
            Assert-ReceiptKeyRecoveryPlan $plan $snapshot
            Assert-FailedReceiptKeyAttempt $plan
            Add-Event 'separately_authorized_single_key_attempt' $receipt.prior_failed_attempt
        }
        foreach ($request in $plan.requests) { Send-Once $request }
        # Index creation is asynchronous. Observe only; never reactivate or recreate.
        for ($poll = 0; $poll -lt 40; $poll++) {
            $keyStates = @(foreach ($table in $tables[0..1]) {
                $nativeKeys = Get-Collection ("EntityDefinitions(LogicalName='$table')/Keys?" +
                    '$select=SchemaName,EntityKeyIndexStatus,KeyAttributes')
                foreach ($nativeKey in $nativeKeys) { $nativeKey }
            })
            if (@($keyStates | Where-Object { $_.EntityKeyIndexStatus -eq 'Failed' }).Count -gt 0) {
                throw 'Native key index failed; no repair/reactivation is authorized.'
            }
            if (@($keyStates).Count -eq 5 -and
                @($keyStates | Where-Object { $_.EntityKeyIndexStatus -ne 'Active' }).Count -eq 0) { break }
            if ($poll -eq 39) { throw 'Bounded index observation expired; preserve acknowledged objects.' }
            Start-Sleep -Seconds 5
        }
        Assert-Contexts
        $receipt.plan = Get-Plan (Get-Snapshot) ($output + '.after.json')
        if (-not $receipt.plan.schema_complete) { throw 'Native schema staging is incomplete.' }
    }
    $receipt.schema_complete = $receipt.plan.schema_complete
    $receipt.status = if ($Phase -eq 'Preflight') { 'read_only_schema_preflight_complete' }
        elseif ($receipt.schema_complete) { 'schema_definitions_verified_not_runtime_authority' }
        else { 'read_only_schema_incomplete' }
} catch {
    $receipt.status = 'blocked'
    $message = [regex]::Replace($_.Exception.Message,
        '\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b', '[redacted-token]')
    $receipt.error = $message
    throw
} finally {
    $receipt.completed_at = [DateTimeOffset]::UtcNow.ToString('o')
    Write-NewJson $output $receipt
    if ($journal) { $journal.Dispose() }
    if ($lock) { $lock.Dispose() }
    $dv = $null
}
[pscustomobject]$receipt | Select-Object phase,status,cloud_write_attempts,schema_complete,runtime_authority_activated
