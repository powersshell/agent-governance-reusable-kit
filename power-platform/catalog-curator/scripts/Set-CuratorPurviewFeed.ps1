#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][AllowEmptyCollection()][hashtable]$SnapshotBindings,
    [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSourceSha256
)
$ErrorActionPreference = 'Stop'
function Test-PurviewBindingGuid($Value) {
    $parsed = [guid]::Empty
    return ($Value -is [string] -and $Value.Length -eq 36 -and
        [guid]::TryParseExact($Value, 'D', [ref]$parsed) -and $parsed -ne [guid]::Empty -and
        $Value -ceq $parsed.ToString('D'))
}
if ($SnapshotBindings.Count -gt 50) { throw 'SnapshotBindings is limited to 50 explicit bot/query UUID pairs.' }
$bindings = [ordered]@{}
foreach ($key in $SnapshotBindings.Keys) {
    if (-not (Test-PurviewBindingGuid $key) -or -not (Test-PurviewBindingGuid $SnapshotBindings[$key])) {
        throw 'SnapshotBindings requires canonical lowercase nonzero bot and query UUID strings.'
    }
    $bindings[$key] = $SnapshotBindings[$key]
}
$source = (Resolve-Path -LiteralPath $SourcePath).ProviderPath
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if ($source -ieq $output -or (Test-Path -LiteralPath $output)) {
    throw 'Output must be a separate, new file; no original or existing output is overwritten.'
}
$bytes = [IO.File]::ReadAllBytes($source)
$sourceHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
if ($ExpectedSourceSha256 -and $sourceHash -ine $ExpectedSourceSha256) {
    throw 'ExpectedSourceSha256 does not match; the source is stale. No file was written.'
}
function ConvertTo-PurviewStableObject($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in @($Value.Keys | Sort-Object -CaseSensitive)) { $result[$key] = ConvertTo-PurviewStableObject $Value[$key] }
        return ,$result
    }
    if ($Value -is [array]) { return ,@(foreach ($child in $Value) { ,(ConvertTo-PurviewStableObject $child) }) }
    return ,$Value
}
$flow = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff) | ConvertFrom-Json -AsHashtable
$canonical = ConvertTo-PurviewStableObject $flow | ConvertTo-Json -Depth 100 -Compress
$shapeHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($canonical))).ToLowerInvariant()
if ($shapeHash -cne '874be684de23402ee8edc8330214b0ca42e4a9b985fb80975b5d6219b5c9733c') {
    throw ("Unexpected approved December 9 Advisor flow shape. Observed shape SHA-256: $shapeHash. No file was written.")
}
function New-PurviewAction([string]$Type, $Inputs, [string]$After) {
    $action = @{ type = $Type; runAfter = @{}; inputs = $Inputs }
    if ($After) { $action.runAfter[$After] = @('Succeeded') }
    if ($Type -in @('Compose', 'ParseJson')) {
        $action.runtimeConfiguration = @{ secureData = @{ properties = @('inputs') } }
    } elseif ($Type -in @('OpenApiConnection', 'Query')) {
        $action.runtimeConfiguration = @{ secureData = @{ properties = @('inputs', 'outputs') } }
    } elseif ($Type -ne 'SetVariable') { throw 'Unsupported Purview action type.' }
    return $action
}
function New-PurviewCondition($Expression, $Actions, $Otherwise, [string]$After) {
    $value = @{ type = 'If'; expression = $Expression; actions = $Actions; else = @{ actions = $Otherwise }; runAfter = @{} }
    if ($After) { $value.runAfter[$After] = @('Succeeded') }
    return $value
}
function New-PurviewFailure([string]$Suffix, [string]$Code) {
    $build = "Build_purview_$Suffix"
    return @{
        $build = (New-PurviewAction Compose (
            "@setProperty(setProperty(variables('PurviewEvidence'),'status','failed'),'errors',json('[{`"code`":`"$Code`"}]'))"))
        "Keep_purview_$Suffix" = (New-PurviewAction SetVariable @{ name = 'PurviewEvidence'; value = "@outputs('$build')" } $build)
    }
}
function New-PurviewObject($Properties, $Required = $null) {
    if ($null -eq $Required) { $Required = @($Properties.Keys) }
    $value = @{ type = 'object'; additionalProperties = $false; properties = $Properties }
    if (@($Required).Count -gt 0) { $value.required = @($Required) }
    return $value
}
function New-PurviewEnum([string[]]$Values) { return @{ type = 'string'; enum = $Values } }
function New-PurviewGuidCheck([string]$Value) {
    $text = "string(coalesce($Value,''))"
    $residue = $text
    foreach ($character in '0123456789abcdef-'.ToCharArray()) { $residue = "replace($residue,'$character','')" }
    $checks = @("equals(length($text),36)", "empty($residue)",
        "not(equals($text,'00000000-0000-0000-0000-000000000000'))", "equals(length(split($text,'-')),5)")
    foreach ($position in @(8, 13, 18, 23)) {
        $checks += "equals(substring(concat($text,'000000000000000000000000000000000000'),$position,1),'-')"
    }
    return 'and(' + ($checks -join ',') + ')'
}
function New-PurviewUtcCheck([string]$Value) {
    $text = "string($Value)"
    $residue = $text
    foreach ($character in '0123456789-T:.Z+'.ToCharArray()) { $residue = "replace($residue,'$character','')" }
    $checks = @("greater(length($text),19)", "not(greater(length($text),33))", "empty($residue)",
        "or(endsWith($text,'Z'),endsWith($text,'+00:00'))")
    foreach ($entry in @(@(4, '-'), @(7, '-'), @(10, 'T'), @(13, ':'), @(16, ':'))) {
        $checks += "equals(substring(concat($text,'000000000000000000000000000000000000'),$($entry[0]),1),'$($entry[1])')"
    }
    $noZone = "replace(replace($text,'Z',''),'+00:00','')"
    $parts = "split($noZone,'.')"
    $fraction = "last($parts)"
    $checks += "or(and(equals(length($parts),1),equals(length($noZone),19))," +
        "and(equals(length($parts),2),greater(length($fraction),0),not(greater(length($fraction),7))))"
    return 'and(' + ($checks -join ',') + ')'
}
$guid = @{ type = 'string'; minLength = 36; maxLength = 36 }
$date = @{ type = 'string'; minLength = 20; maxLength = 33 }
$count = @{ type = 'integer'; minimum = 0; maximum = 50 }
$policies = @{ type = 'array'; maxItems = 10; items = $guid }
$resource = New-PurviewObject @{
    sensitivityLabelId = $guid
    action = (New-PurviewEnum @('read', 'write', 'access', 'blocked', 'allowed', 'Read', 'Write', 'Access', 'Blocked', 'Allowed'))
    status = (New-PurviewEnum @('success', 'failure', 'blocked', 'allowed', 'Success', 'Failure', 'Blocked', 'Allowed'))
    policyIds = $policies
} @()
$record = New-PurviewObject @{
    operation = (New-PurviewEnum @('CopilotInteraction', 'ConnectedAIAppInteraction'))
    createdDateTime = $date
    agentId = @{ type = 'string'; minLength = 63; maxLength = 63 }
    bindingStatus = (New-PurviewEnum @('candidate_exact_match'))
    resources = @{ type = 'array'; maxItems = 10; items = $resource }
    policyIds = $policies
    projectionStatus = (New-PurviewEnum @('partial', 'metadata_only'))
}
$sourceProperties = @{
    system = (New-PurviewEnum @('Microsoft Purview Audit'))
    apiVersion = (New-PurviewEnum @('v1.0'))
    tenantId = $guid; environmentId = $guid; botId = $guid
    window = (New-PurviewObject @{ start = $date; end = $date })
    selection = (New-PurviewEnum @('explicit_query_id'))
    snapshotBasis = (New-PurviewEnum @('Saved historical audit-query window; not current protection.'))
    isRecordCountLimitExceeded = @{ type = @('boolean', 'null') }
    recordLimit = @{ type = 'integer'; enum = @(50) }
    identitySemantics = (New-PurviewEnum @('candidate_not_native_verified'))
}
$nativeSource = New-PurviewObject $sourceProperties
$errorCodes = @(
    'PurviewRequestTimedOut', 'PurviewResponseSchemaUnsupported', 'PurviewRequestFailed',
    'UnsupportedPurviewOperation', 'UnexpectedPurviewRequestRoute', 'InvalidPurviewRequestBody',
    'InvalidPurviewIdentity',
    'PurviewQueryBindingRejected', 'PurviewQueryFailed', 'PurviewQueryCancelled',
    'PurviewRecordTenantRejected', 'PurviewRecordWindowRejected', 'PurviewAccessDenied',
    'PurviewSourceAbsent', 'PurviewThrottled', 'PurviewBackendFailed'
)
$nativeError = New-PurviewObject @{ code = (New-PurviewEnum $errorCodes) }
$fullProperties = @{
    status = (New-PurviewEnum @('available', 'pending', 'no_events', 'unbound', 'partial', 'truncated', 'failed'))
    queryId = $guid
    queryStatus = (New-PurviewEnum @('notStarted', 'running', 'succeeded', 'failed', 'cancelled'))
    source = $nativeSource
    schemaStatus = (New-PurviewEnum @('not_observed', 'partial_or_unsupported', 'supported_projection_only'))
    projectionStatus = (New-PurviewEnum @('not_collected', 'empty_window', 'empty_page_incomplete', 'no_bound_records', 'metadata_only'))
    bindingStatus = (New-PurviewEnum @('not_observed', 'unbound', 'candidate_exact_match'))
    truncated = @{ type = 'boolean' }
    records = @{ type = 'array'; maxItems = 50; items = $record }
    processedCount = $count; unboundCount = $count; unsupportedCount = $count
    error = $nativeError
}
$commonRequired = @($fullProperties.Keys | Where-Object { $_ -notin @('error', 'processedCount', 'unboundCount', 'unsupportedCount') })
$full = New-PurviewObject $fullProperties $commonRequired
$full.allOf = @(@{ oneOf = @(
    @{ required = @('processedCount', 'unboundCount', 'unsupportedCount'); properties = @{
        queryStatus = (New-PurviewEnum @('succeeded'))
        status = (New-PurviewEnum @('available', 'no_events', 'unbound', 'partial', 'truncated'))
    } },
    @{ properties = @{
        queryStatus = (New-PurviewEnum @('notStarted', 'running')); status = (New-PurviewEnum @('pending'))
        records = @{ maxItems = 0 }; schemaStatus = (New-PurviewEnum @('not_observed'))
        projectionStatus = (New-PurviewEnum @('not_collected')); bindingStatus = (New-PurviewEnum @('not_observed'))
    } },
    @{ required = @('error'); properties = @{
        queryStatus = (New-PurviewEnum @('failed', 'cancelled')); status = (New-PurviewEnum @('failed'))
        records = @{ maxItems = 0 }; schemaStatus = (New-PurviewEnum @('not_observed'))
        projectionStatus = (New-PurviewEnum @('not_collected')); bindingStatus = (New-PurviewEnum @('not_observed'))
        error = (New-PurviewObject @{ code = (New-PurviewEnum @('PurviewQueryFailed', 'PurviewQueryCancelled')) })
    } }
) })
$full.allOf += @{ oneOf = @(
    @{ properties = @{ status = (New-PurviewEnum @('pending', 'failed')) } },
    @{ properties = @{
        status = (New-PurviewEnum @('no_events')); truncated = @{ enum = @($false) }
        records = @{ maxItems = 0 }; processedCount = @{ maximum = 0 }; unboundCount = @{ maximum = 0 }; unsupportedCount = @{ maximum = 0 }
        bindingStatus = (New-PurviewEnum @('unbound')); schemaStatus = (New-PurviewEnum @('not_observed'))
        projectionStatus = (New-PurviewEnum @('empty_window'))
    } },
    @{ properties = @{
        status = (New-PurviewEnum @('unbound')); records = @{ maxItems = 0 }; processedCount = @{ minimum = 1 }
        bindingStatus = (New-PurviewEnum @('unbound')); projectionStatus = (New-PurviewEnum @('no_bound_records'))
    } },
    @{ properties = @{
        status = (New-PurviewEnum @('truncated')); truncated = @{ enum = @($true) }
    } },
    @{ properties = @{
        status = (New-PurviewEnum @('available')); truncated = @{ enum = @($false) }; records = @{ minItems = 1 }
        unboundCount = @{ maximum = 0 }; unsupportedCount = @{ maximum = 0 }
        bindingStatus = (New-PurviewEnum @('candidate_exact_match')); projectionStatus = (New-PurviewEnum @('metadata_only'))
    } },
    @{ properties = @{
        status = (New-PurviewEnum @('partial')); records = @{ minItems = 1 }
        bindingStatus = (New-PurviewEnum @('candidate_exact_match')); projectionStatus = (New-PurviewEnum @('metadata_only'))
    } }
) }
$failure = New-PurviewObject @{
    status = (New-PurviewEnum @('failed', 'denied', 'absent'))
    error = $nativeError
}
$schema = @{ oneOf = @($full, $failure) }

$apiName = 'shared_capstone-20purview-20read-5fe0e0e0e000000043-5fe0e0e0e000000044'
$environment = 'e0e0e0e0-0000-4000-8000-000000000003'
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$actions = $flow.properties.definition.actions
$defenderGate = $actions.Enrich_defender.actions.If_defender_eligible
$defenderIdentity = $defenderGate.actions.If_valid_defender_source_identity
$cfg = "variables('ConfigurationEvidence')"
$p = "body('Validate_purview_response')"
$default = @{
    status = 'unavailable'; collectedAt = $null; bindingStatus = 'not_observed'
    source = @{
        system = 'Microsoft Purview Audit'; apiVersion = 'v1.0'
        tenantId = $tenant; environmentId = $environment; botId = $null; window = $null
        selection = 'explicit_query_id'
        snapshotBasis = 'Saved historical audit-query window; not current protection.'
        identitySemantics = 'candidate_not_native_verified'
    }
    schemaStatus = 'not_observed'; projectionStatus = 'not_collected'; truncated = $false; records = @()
    errors = @(@{ code = 'PurviewNotEligible' })
    limitations = @('Historical bounded snapshot, not current protection or a safety/risk conclusion.',
        'Bot-keyword and candidate exact AgentId matches do not establish native identity semantics.',
        'No events or labels observed is not evidence that no data risk exists.')
}
$actions.Initialize_lookup.inputs.variables += @{ name = 'PurviewEvidence'; type = 'object'; value = $default }
$actions.Initialize_lookup.inputs.variables += @{ name = 'PurviewSnapshotBindings'; type = 'object'; value = $bindings }
$flow.properties.connectionReferences[$apiName] = @{
    api = @{ name = $apiName }; connection = @{ connectionReferenceLogicalName = 'cap_CuratorPurviewRead' }; runtimeSource = 'embedded'
}
function New-PurviewProjection([string]$Suffix) {
    $build = "Project_purview_$Suffix"
    return @{
        $build = (New-PurviewAction Compose @{
            status = "@$p`?['status']"; collectedAt = '@utcNow()'
            queryId = "@$p`?['queryId']"; queryStatus = "@$p`?['queryStatus']"
            source = "@if(empty($p`?['source']),variables('PurviewEvidence')?['source'],$p`?['source'])"
            schemaStatus = "@coalesce($p`?['schemaStatus'],'not_observed')"
            projectionStatus = "@coalesce($p`?['projectionStatus'],'not_collected')"
            bindingStatus = "@coalesce($p`?['bindingStatus'],'not_observed')"
            truncated = "@coalesce($p`?['truncated'],false)"
            records = "@coalesce($p`?['records'],json('[]'))"
            processedCount = "@$p`?['processedCount']"; unboundCount = "@$p`?['unboundCount']"; unsupportedCount = "@$p`?['unsupportedCount']"
            errors = "@if(empty($p`?['error']),json('[]'),createArray(setProperty(json('{}'),'code',$p`?['error']?['code'])))"
            limitations = $default.limitations
        })
        "Keep_purview_$Suffix" = (New-PurviewAction SetVariable @{ name = 'PurviewEvidence'; value = "@outputs('$build')" } $build)
    }
}
$sourceMatches = "@or(empty($p`?['source']),and(" +
    "equals($p`?['source']?['tenantId'],'$tenant'),equals($p`?['source']?['environmentId'],'$environment')," +
    "equals($p`?['source']?['botId'],toLower(string($cfg`?['binding']?['botid'])))," +
    "equals($p`?['queryId'],outputs('Selected_purview_query_id'))))"
$window = "$p`?['source']?['window']"
# Only a schema-validated error-only envelope lacks a window. Safe sentinels keep
# eager WDL argument evaluation valid without manufacturing returned source dates.
$start = "outputs('Parse_purview_window_dates')?['start']"
$end = "outputs('Parse_purview_window_dates')?['end']"
$windowValid = "@and(greater(ticks($end),ticks($start))," +
    "not(greater(sub(ticks($end),ticks($start)),mul(604800,10000000)))," +
    "not(greater(ticks($end),ticks(utcNow()))))"
$recordUnsafe = "@or(not(equals(item()?['agentId'],concat('CopilotStudio.CustomEngine.',toLower(string($cfg`?['binding']?['botid'])))))," +
    "greater(ticks($window`?['start']),ticks(item()?['createdDateTime'])),greater(ticks(item()?['createdDateTime']),ticks($window`?['end'])))"
$recordsSafe = "@and(empty(body('Filter_unsafe_purview_records'))," +
    "not(greater(add(length(coalesce($p`?['records'],json('[]'))),coalesce($p`?['unboundCount'],0)),coalesce($p`?['processedCount'],0)))," +
    "not(greater(coalesce($p`?['unsupportedCount'],0),coalesce($p`?['processedCount'],0)))," +
    "or(not(equals($p`?['source']?['isRecordCountLimitExceeded'],true)),equals($p`?['truncated'],true)))"
$assertTrue = @{ type = 'boolean'; enum = @($true) }
$recordItem = "$p`?['records']?[items('For_each_purview_record_metadata')]"
$resourceItem = "$recordItem`?['resources']?[items('For_each_purview_resource_metadata')]"
$metadataValidation = @{
    Purview_window_text = (New-PurviewAction Compose @{
        start = "@coalesce($window`?['start'],'1900-01-01T00:00:00Z')"
        end = "@coalesce($window`?['end'],'1900-01-02T00:00:00Z')"
    })
    Assert_purview_window_utc = (New-PurviewAction ParseJson @{
        content = '@and(' + (New-PurviewUtcCheck "outputs('Purview_window_text')?['start']") + ',' +
            (New-PurviewUtcCheck "outputs('Purview_window_text')?['end']") + ')'
        schema = $assertTrue
    } Purview_window_text)
    Parse_purview_window_dates = (New-PurviewAction Compose @{
        start = "@formatDateTime(outputs('Purview_window_text')?['start'],'o')"
        end = "@formatDateTime(outputs('Purview_window_text')?['end'],'o')"
    } Assert_purview_window_utc)
    For_each_purview_record_metadata = @{
        type = 'Foreach'; foreach = "@range(0,length(coalesce($p`?['records'],json('[]'))))"
        runAfter = @{ Parse_purview_window_dates = @('Succeeded') }
        runtimeConfiguration = @{ concurrency = @{ repetitions = 1 } }
        actions = @{
            Purview_record_time = (New-PurviewAction Compose "@$recordItem`?['createdDateTime']")
            Assert_purview_record_utc = (New-PurviewAction ParseJson @{
                content = '@' + (New-PurviewUtcCheck "outputs('Purview_record_time')")
                schema = $assertTrue
            } Purview_record_time)
            Parse_purview_record_date = (New-PurviewAction Compose "@formatDateTime(outputs('Purview_record_time'),'o')" Assert_purview_record_utc)
            Filter_bad_record_policy_ids = (New-PurviewAction Query @{
                from = "@$recordItem`?['policyIds']"
                where = '@not(' + (New-PurviewGuidCheck 'item()') + ')'
            } Parse_purview_record_date)
            Assert_purview_record_policy_ids = (New-PurviewAction ParseJson @{
                content = "@empty(body('Filter_bad_record_policy_ids'))"; schema = $assertTrue
            } Filter_bad_record_policy_ids)
            For_each_purview_resource_metadata = @{
                type = 'Foreach'; foreach = "@range(0,length($recordItem`?['resources']))"
                runAfter = @{ Assert_purview_record_policy_ids = @('Succeeded') }
                runtimeConfiguration = @{ concurrency = @{ repetitions = 1 } }
                actions = @{
                    Purview_resource_label_id = (New-PurviewAction Compose "@coalesce($resourceItem`?['sensitivityLabelId'],'')")
                    Assert_purview_resource_label_id = (New-PurviewAction ParseJson @{
                        content = "@or(empty(outputs('Purview_resource_label_id'))," +
                            (New-PurviewGuidCheck "outputs('Purview_resource_label_id')") + ')'
                        schema = $assertTrue
                    } Purview_resource_label_id)
                    Filter_bad_resource_policy_ids = (New-PurviewAction Query @{
                        from = "@coalesce($resourceItem`?['policyIds'],json('[]'))"
                        where = '@not(' + (New-PurviewGuidCheck 'item()') + ')'
                    } Assert_purview_resource_label_id)
                    Assert_purview_resource_policy_ids = (New-PurviewAction ParseJson @{
                        content = "@empty(body('Filter_bad_resource_policy_ids'))"; schema = $assertTrue
                    } Filter_bad_resource_policy_ids)
                }
            }
        }
    }
}
$read = @{
    Read_purview_snapshot = (New-PurviewAction OpenApiConnection @{
        host = @{ apiId = "/providers/Microsoft.PowerApps/apis/$apiName"; connectionName = $apiName; operationId = 'ReadAgentAuditQuery' }
        parameters = @{
            'body/environmentId' = $environment; 'body/botId' = "@toLower(string($cfg`?['binding']?['botid']))"
            'body/queryId' = "@outputs('Selected_purview_query_id')"
        }
        retryPolicy = @{ type = 'none' }
    })
    Validate_purview_response = (New-PurviewAction ParseJson @{
        content = "@body('Read_purview_snapshot')"; schema = $schema
    } Read_purview_snapshot)
    Validate_purview_metadata = @{
        type = 'Scope'; runAfter = @{ Validate_purview_response = @('Succeeded') }; actions = $metadataValidation
    }
    If_purview_source_matches = (New-PurviewCondition $sourceMatches @{
        If_purview_window_valid = (New-PurviewCondition $windowValid @{
                Filter_unsafe_purview_records = (New-PurviewAction Query @{
                    from = "@coalesce($p`?['records'],json('[]'))"; where = $recordUnsafe
                })
                If_purview_records_bound = (New-PurviewCondition $recordsSafe `
                    (New-PurviewProjection 'snapshot') (New-PurviewFailure 'record_error' 'PurviewRecordProjectionRejected') Filter_unsafe_purview_records)
        } (New-PurviewFailure 'window_error' 'PurviewSnapshotWindowRejected'))
    } (New-PurviewFailure 'source_error' 'PurviewReturnedSourceIdentityMismatch') Validate_purview_metadata)
    Handle_purview_read_failure = @{
        type = 'Scope'; runAfter = @{ Read_purview_snapshot = @('Failed', 'TimedOut') }
        actions = (New-PurviewFailure 'read_error' 'PurviewReadFailed')
    }
    Handle_purview_schema_failure = @{
        type = 'Scope'; runAfter = @{ Validate_purview_response = @('Failed', 'TimedOut') }
        actions = (New-PurviewFailure 'schema_error' 'PurviewResponseMalformed')
    }
    Handle_purview_metadata_failure = @{
        type = 'Scope'; runAfter = @{ Validate_purview_metadata = @('Failed', 'TimedOut') }
        actions = (New-PurviewFailure 'metadata_error' 'PurviewMetadataMalformed')
    }
}
$read.Read_purview_snapshot.limit = @{ timeout = 'PT8S' }
$unmapped = $default | ConvertTo-Json -Depth 50 | ConvertFrom-Json -AsHashtable
$unmapped.status = 'not_collected'
$unmapped.collectedAt = '@utcNow()'
$unmapped.source.botId = "@toLower(string($cfg`?['binding']?['botid']))"
$unmapped.errors = @(@{ code = 'PurviewSnapshotNotCollected' })
$actions.Enrich_purview = @{
    type = 'Scope'
    runAfter = ($actions.Enrich_defender.runAfter | ConvertTo-Json -Compress | ConvertFrom-Json -AsHashtable)
    actions = @{
        If_purview_eligible = (New-PurviewCondition $defenderGate.expression @{
            If_valid_purview_source_identity = (New-PurviewCondition $defenderIdentity.expression @{
                Selected_purview_query_id = (New-PurviewAction Compose (
                    "@variables('PurviewSnapshotBindings')?[toLower(string($cfg`?['binding']?['botid']))]"))
                If_purview_snapshot_selected = (New-PurviewCondition "@not(empty(outputs('Selected_purview_query_id')))" $read @{
                    Build_purview_unmapped = (New-PurviewAction Compose $unmapped)
                    Keep_purview_unmapped = (New-PurviewAction SetVariable @{
                        name = 'PurviewEvidence'; value = "@outputs('Build_purview_unmapped')"
                    } Build_purview_unmapped)
                } Selected_purview_query_id)
            } `
                (New-PurviewFailure 'identity_error' 'InvalidPurviewSourceIdentity'))
        } @{})
    }
}
$actions.Handle_purview_error = @{
    type = 'Scope'; runAfter = @{ Enrich_purview = @('Failed', 'TimedOut') }
    actions = @{
        Build_purview_scope_error = (New-PurviewAction Compose (
            "@setProperty(setProperty(variables('PurviewEvidence'),'status','failed'),'errors'," +
            "if(or(empty(variables('PurviewEvidence')?['errors']),equals(variables('PurviewEvidence')?['errors']?[0]?['code'],'PurviewNotEligible'))," +
            "json('[{`"code`":`"PurviewEnrichmentFailed`"}]'),variables('PurviewEvidence')?['errors']))"))
        Keep_purview_scope_error = (New-PurviewAction SetVariable @{
            name = 'PurviewEvidence'; value = "@outputs('Build_purview_scope_error')"
        } Build_purview_scope_error)
    }
}
$response = $actions.Respond_to_the_agent
$response.inputs.body.evidenceJson = $response.inputs.body.evidenceJson.Replace(
    "setProperty(variables('ConfigurationEvidence'),'security',variables('DefenderEvidence'))",
    "setProperty(setProperty(variables('ConfigurationEvidence'),'security',variables('DefenderEvidence')),'purview',variables('PurviewEvidence'))")
$response.runAfter.Enrich_purview = @('Succeeded', 'Failed', 'TimedOut', 'Skipped')
$response.runAfter.Handle_purview_error = @('Succeeded', 'Skipped')
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ine $sourceHash) { throw 'Source changed while staging.' }
$serialized = ConvertTo-PurviewStableObject $flow | ConvertTo-Json -Depth 100
$stream = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
try {
    $outputBytes = [Text.UTF8Encoding]::new($false).GetBytes($serialized + "`n")
    $stream.Write($outputBytes, 0, $outputBytes.Length)
}
finally { $stream.Dispose() }
[pscustomobject]@{
    operation = 'local_purview_flow_staging_only'; cloud_write = $false
    source_sha256 = $sourceHash; canonical_source_sha256 = $shapeHash
    output_path = $output; output_sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
    native_prerequisite = 'Parent verifies connection tenant, supplied bot/query ownership, resolves the new reference and proves direct-read native runtime behavior before deployment. No query discovery or creation is configured; local fixtures establish no native protection.'
}
