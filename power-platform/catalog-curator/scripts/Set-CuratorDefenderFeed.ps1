#requires -Version 7.0
<#
.SYNOPSIS
Stages an offline, bounded Defender extension of the approved existing Curator flow.
.DESCRIPTION
No cloud operations, authentication or overwrites. Requires the approved December 9
flow shape. Does not modify or invoke the configuration transform during staging.

The fixed environment mapping was independently admin-verified on 2026-12-09 using
BAP environment metadata and Dataverse WhoAmI (coordinator bootstrap, shell2797).
It is attached only inside the existing successful organization/exact-bot guards;
it is NOT a fresh runtime tenant verification or a hostname-derived mapping.

Native prerequisite: cap_CuratorDefenderRead must resolve the existing Defender
connector/connection in the verified environment. The connector's fixed Query
default AND single enum value must match the query below (single-quoted Deleted).
Source metadata alone does not prove runtime connection resolution or protection.

Only exact environment_bot SourceAgentId correlation is supported. A seven-day,
201-row sentinel result cannot establish complete inventory or definite absence.
At most 20 native risk-indicator strings are parsed independently. Only bounded
title, native severity, active flag and update time plus completeness flags leave
the secured parsing actions. No overall risk score or protection inference.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$OutputPath,
    [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSourceSha256
)

$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $SourcePath).Path
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if ($source -ieq $output -or (Test-Path -LiteralPath $output)) {
    throw 'Output must be a separate, new file; no original or existing output is overwritten.'
}
$bytes = [IO.File]::ReadAllBytes($source)
$sourceHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
if ($ExpectedSourceSha256 -and $sourceHash -ine $ExpectedSourceSha256) {
    throw 'ExpectedSourceSha256 does not match; the source is stale. No file was written.'
}

function ConvertTo-DefenderStableObject($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in @($Value.Keys | Sort-Object -CaseSensitive)) {
            $result[$key] = ConvertTo-DefenderStableObject $Value[$key]
        }
        return ,$result
    }
    if ($Value -is [array]) {
        return ,@(foreach ($child in $Value) { ,(ConvertTo-DefenderStableObject $child) })
    }
    return ,$Value
}

$flow = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff) | ConvertFrom-Json -AsHashtable
$canonical = ConvertTo-DefenderStableObject $flow | ConvertTo-Json -Depth 100 -Compress
$shapeHash = [Convert]::ToHexString(
    [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($canonical))).ToLowerInvariant()
if ($shapeHash -cne 'e6090099860667f68f669656f5842d1362e56f5f0ef80ebe8d7df78e434c5145') {
    throw ("Unexpected approved December 9 Curator flow shape. Observed shape SHA-256: $shapeHash. No file was written.")
}

function Get-DefenderAction {
    param([string]$Type, $Inputs, [string]$After, [switch]$Secure)
    $action = [ordered]@{ type = $Type; runAfter = @{}; inputs = $Inputs }
    if ($After) { $action.runAfter[$After] = @('Succeeded') }
    if ($Secure) {
        # Compose/ParseJson hide outputs through Secure Inputs; variable actions do not support either flag.
        $properties = switch ($Type) {
            { $_ -in @('Compose', 'ParseJson') } { 'inputs'; break }
            { $_ -in @('Query', 'Select', 'OpenApiConnection') } { 'inputs'; 'outputs'; break }
            default { throw "Unsupported secure-data action type '$Type'." }
        }
        $action.runtimeConfiguration = @{ secureData = @{ properties = @($properties) } }
    }
    return $action
}

function Get-DefenderCondition($Expression, $Actions, $Otherwise, [string]$After) {
    $condition = [ordered]@{
        type = 'If'; expression = $Expression; actions = $Actions
        else = @{ actions = $Otherwise }; runAfter = @{}
    }
    if ($After) { $condition.runAfter[$After] = @('Succeeded') }
    return $condition
}

$apiName = 'shared_new-5fcapstone-20defender-20read-5fe0e0e0e000000043'
$apiId = '/providers/Microsoft.PowerApps/apis/' + $apiName
$environmentId = 'e0e0e0e0-0000-4000-8000-000000000003'
$tenantId = 'e0e0e0e0-0000-4000-8000-000000000001'
$logicalName = 'cap_CuratorDefenderRead'
$fixedQuery = "AgentsInfo | where Timestamp > ago(7d) | summarize arg_max(Timestamp, *) by AgentId | where LifecycleStatus != 'Deleted' | project Timestamp, AgentId, AgentName=Name, Platform, SourceAgentId, EntraAgentId=EntraAgentID, PublishedStatus, LifecycleStatus, Availability, ToolsAuthenticationType, Permissions, DeclaredTools, DeclaredDataSources, Guardrails, RiskIndicators | take 201"
$actions = $flow.properties.definition.actions
$eligible = $actions.Enrich_configuration.actions.If_configuration_eligible
$metadata = $eligible.actions.If_safe_manifest_id.actions.If_expected_configuration_organization.actions.If_unique_manifest_binding.actions.Keep_bot_metadata.inputs.value
$metadata.source.environmentId = $environmentId
$metadata.source.tenantId = $tenantId
$metadata.source.mappingProvenance = @{
    basis = 'Independently admin-verified BAP environment -> Dataverse organization mapping'
    verifiedAt = '2026-12-09'
    evidence = 'Coordinator bootstrap shell2797: BAP tenantId/linkedEnvironmentMetadata.instanceUrl and Dataverse WhoAmI.OrganizationId'
    runtimeTenantVerification = $false
}
$metadata.limitations = @($metadata.limitations | ForEach-Object {
    if ($_ -ceq 'No Defender feed or custom risk score; security remains unavailable until independently verified native evidence is connected.') {
        'Defender telemetry and native per-indicator severity are bounded source evidence, not an overall risk score or proof of effective protection.'
    } else { $_ }
})
$flow.properties.connectionReferences[$apiName] = @{
    api = @{ name = $apiName }
    connection = @{ connectionReferenceLogicalName = $logicalName }
    runtimeSource = 'embedded'
}

$riskUnavailable = @{
    status = 'unavailable'; indicators = @(); reportedCount = $null; processedCount = 0
    truncated = $false; malformedCount = 0; incompleteIndicatorCount = 0
    errors = @(@{ code = 'NativeRiskIndicatorsNotCollected' })
}
$defaultEvidence = @{
    status = 'unavailable'; collectedAt = $null
    source = @{
        system = 'Microsoft Defender for AI Agents'; table = 'AgentsInfo'; window = 'P7D'
        returnedRows = $null; processedRowLimit = 201; sourceTruncated = $null
        inventoryCompleteness = 'not_established'
    }
    binding = @{ status = 'unavailable'; basis = 'Exact admin-verified source environment ID + manifest-bound Dataverse bot ID == SourceAgentId' }
    nativeRisk = $riskUnavailable
    protection = @{ status = 'not_verified'; basis = 'Telemetry, Guardrails and native risk indicators do not establish coverage, integration or effective protection.' }
    errors = @(@{ code = 'DefenderNotEligible' })
    limitations = @(
        'Seven-day bounded source; neither a miss nor an empty indicator array establishes absence of agents or risk.'
        'At most 201 source rows and 20 indicators for one exact unique match; no pagination, retries or arbitrary hunting query.'
        'Native per-indicator severity is not an overall risk level; protection and effective runtime permissions remain unverified.'
        'The independently admin-verified environment mapping is dated provenance, not a new runtime tenant claim.'
    )
}
$actions.Initialize_lookup.inputs.variables += @(
    @{ name = 'DefenderEvidence'; type = 'object'; value = $defaultEvidence },
    @{ name = 'DefenderIndicators'; type = 'array'; value = @() },
    @{ name = 'DefenderIndicatorIssues'; type = 'array'; value = @() }
)

$cfg = "variables('ConfigurationEvidence')"
$record = "variables('Evidence')?['records']?[0]"
$gate = '@and(' + $eligible.expression.Substring(1) + ',' +
    "equals($cfg`?['source']?['environmentId'],'$environmentId')," +
    "equals($cfg`?['source']?['tenantId'],'$tenantId')," +
    "equals($cfg`?['source']?['verifiedOrganizationId'],'e0e0e0e0-0000-4000-8000-000000000004')," +
    "equals($cfg`?['source']?['mappingProvenance']?['verifiedAt'],'2026-12-09')," +
    "not(empty($cfg`?['binding']?['botid']))," +
    "equals($cfg`?['binding']?['registryPackageId'],$record`?['id'])," +
    "equals($cfg`?['binding']?['manifestId'],toLower(string(coalesce($record`?['manifestId'],''))))," +
    "equals($cfg`?['binding']?['componentidunique'],$cfg`?['binding']?['manifestId']))"

$indicator = "body('Parse_defender_indicator')"
$incomplete = "or(empty($indicator`?['severity']),equals($indicator`?['isActive'],null),empty($indicator`?['lastUpdatedDateTime']))"
$textTruncated = "or(greater(length($indicator`?['title']),200),greater(length(coalesce($indicator`?['severity'],'')),32),greater(length(coalesce($indicator`?['lastUpdatedDateTime'],'')),64))"
$parseIndicator = [ordered]@{
    Parse_defender_indicator = (Get-DefenderAction ParseJson -Secure -Inputs @{
        content = "@json(first(skip(body('Validate_defender_risk_array'),items('For_each_defender_indicator'))))"
        schema = @{
            type = 'object'; required = @('title')
            properties = @{
                title = @{ type = 'string'; minLength = 1 }
                severity = @{ type = 'string' }
                isActive = @{ type = 'boolean' }
                lastUpdatedDateTime = @{ type = 'string' }
            }
        }
    })
    Append_normalized_defender_indicator = (Get-DefenderAction AppendToArrayVariable -After Parse_defender_indicator -Inputs @{
        name = 'DefenderIndicators'
        value = @{
            title = "@take($indicator`?['title'],200)"
            severity = "@if(empty($indicator`?['severity']),null,take(coalesce($indicator`?['severity'],''),32))"
            isActive = "@$indicator`?['isActive']"
            lastUpdatedDateTime = "@if(empty($indicator`?['lastUpdatedDateTime']),null,take(coalesce($indicator`?['lastUpdatedDateTime'],''),64))"
            fieldsMissing = "@$incomplete"
            textTruncated = "@$textTruncated"
        }
    })
}
$nativeRisk = @{
    status = "@if(empty(variables('DefenderIndicators')),'unavailable',if(or(not(empty(variables('DefenderIndicatorIssues'))),not(empty(body('Filter_incomplete_defender_indicators'))),greater(length(body('Validate_defender_risk_array')),20)),'partial','available'))"
    indicators = "@variables('DefenderIndicators')"
    reportedCount = "@length(body('Validate_defender_risk_array'))"
    processedCount = "@length(take(body('Validate_defender_risk_array'),20))"
    truncated = "@greater(length(body('Validate_defender_risk_array')),20)"
    malformedCount = "@length(variables('DefenderIndicatorIssues'))"
    incompleteIndicatorCount = "@length(body('Filter_incomplete_defender_indicators'))"
    errors = "@if(empty(variables('DefenderIndicators')),json('[{`"code`":`"NativeRiskIndicatorsEmptyOrUnusable`"}]'),if(not(empty(variables('DefenderIndicatorIssues'))),json('[{`"code`":`"MalformedNativeRiskIndicatorsOmitted`"}]'),json('[]')))"
}
$match = "body('Filter_exact_defender_match')?[0]"
$identity = @{
    status = 'available'
    basis = 'Exact composite SourceAgentId; exactly one match within at most 201 processed source rows'
    sourceAgentId = "@outputs('Defender_source_agent_id')"
    defenderAgentId = "@take(string(coalesce($match`?['AgentId'],'')),64)"
    entraAgentId = "@take(string(coalesce($match`?['EntraAgentId'],'')),64)"
    observedAt = "@take(string(coalesce($match`?['Timestamp'],'')),64)"
    metadataIncomplete = "@or(empty($match`?['AgentId']),empty($match`?['Timestamp']))"
}
$matchedActions = [ordered]@{
    Build_defender_identity = (Get-DefenderAction Compose -After Defender_identity_projection -Secure -Inputs "@setProperty(setProperty(variables('DefenderEvidence'),'binding',outputs('Defender_identity_projection')),'errors',json('[]'))")
    Keep_defender_identity = (Get-DefenderAction SetVariable -After Build_defender_identity -Inputs @{ name = 'DefenderEvidence'; value = "@outputs('Build_defender_identity')" })
    Validate_defender_risk_array = (Get-DefenderAction ParseJson -After Keep_defender_identity -Secure -Inputs @{
        content = "@$match`?['RiskIndicators']"
        schema = @{ type = 'array'; items = @{} }
    })
    Handle_invalid_defender_risk_array = @{
        type = 'Scope'; runAfter = @{ Validate_defender_risk_array = @('Failed', 'TimedOut') }
        actions = [ordered]@{
            Build_defender_risk_array_error = (Get-DefenderAction Compose -Secure -Inputs (
                "@setProperty(variables('DefenderEvidence'),'nativeRisk'," +
                "setProperty(variables('DefenderEvidence')?['nativeRisk'],'errors',json('[{`"code`":`"NativeRiskIndicatorsMissingOrInvalid`"}]')))"
            ))
            Keep_defender_risk_array_error = (Get-DefenderAction SetVariable -After Build_defender_risk_array_error -Inputs @{
                name = 'DefenderEvidence'; value = "@outputs('Build_defender_risk_array_error')"
            })
        }
    }
    For_each_defender_indicator = @{
        type = 'Foreach'; runAfter = @{ Validate_defender_risk_array = @('Succeeded') }
        foreach = "@range(0,length(take(body('Validate_defender_risk_array'),20)))"
        runtimeConfiguration = @{ concurrency = @{ repetitions = 1 } }
        actions = [ordered]@{
            Parse_one_defender_indicator = @{ type = 'Scope'; runAfter = @{}; actions = $parseIndicator }
            Append_malformed_defender_indicator = @{
                type = 'AppendToArrayVariable'
                runAfter = @{ Parse_one_defender_indicator = @('Failed', 'TimedOut') }
                inputs = @{ name = 'DefenderIndicatorIssues'; value = @{ code = 'MalformedNativeRiskIndicator'; index = "@items('For_each_defender_indicator')" } }
            }
        }
    }
    Filter_incomplete_defender_indicators = (Get-DefenderAction Query -Secure -Inputs @{
        from = "@variables('DefenderIndicators')"
        where = "@or(item()?['fieldsMissing'],item()?['textTruncated'])"
    })
    Defender_native_risk_projection = (Get-DefenderAction Compose -After Filter_incomplete_defender_indicators -Secure -Inputs $nativeRisk)
    Build_defender_risk_projection = (Get-DefenderAction Compose -After Defender_native_risk_projection -Secure -Inputs "@setProperty(setProperty(variables('DefenderEvidence'),'nativeRisk',outputs('Defender_native_risk_projection')),'status','partial')")
    Keep_defender_risk_projection = (Get-DefenderAction SetVariable -After Build_defender_risk_projection -Inputs @{
        name = 'DefenderEvidence'; value = "@outputs('Build_defender_risk_projection')"
    })
}
$matchedActions.Filter_incomplete_defender_indicators.runAfter = @{ For_each_defender_indicator = @('Succeeded', 'Failed', 'TimedOut') }

$sourceSummary = @{
    system = 'Microsoft Defender for AI Agents'; table = 'AgentsInfo'; window = 'P7D'
    returnedRows = "@length(body('Validate_defender_response')?['results'])"
    processedRows = "@length(take(body('Validate_defender_response')?['results'],201))"
    processedRowLimit = 201
    sourceTruncated = "@greater(length(body('Validate_defender_response')?['results']),200)"
    inventoryCompleteness = 'not_established'
}
$readActions = [ordered]@{
    Defender_source_agent_id = (Get-DefenderAction Compose -Secure -Inputs "@concat($cfg`?['source']?['environmentId'],'_',$cfg`?['binding']?['botid'])")
    Read_defender_configuration = (Get-DefenderAction OpenApiConnection -After Defender_source_agent_id -Secure -Inputs @{
        host = @{ apiId = $apiId; connectionName = $apiName; operationId = 'ReadDefenderConfiguration' }
        parameters = @{ 'body/Query' = $fixedQuery; 'body/Timespan' = 'P7D' }
        retryPolicy = @{ type = 'none' }
    })
    Validate_defender_response = (Get-DefenderAction ParseJson -After Read_defender_configuration -Secure -Inputs @{
        content = "@body('Read_defender_configuration')"
        schema = @{ type = 'object'; required = @('results'); properties = @{ results = @{ type = 'array'; items = @{ type = 'object' } } } }
    })
    Defender_source_projection = (Get-DefenderAction Compose -After Validate_defender_response -Secure -Inputs $sourceSummary)
    Build_defender_source_evidence = (Get-DefenderAction Compose -After Defender_source_projection -Secure -Inputs (
        "@setProperty(setProperty(setProperty(variables('DefenderEvidence'),'source',outputs('Defender_source_projection')),'collectedAt',utcNow())," +
        "'errors',json('[{`"code`":`"ExactDefenderSourceMatchUnavailable`"}]'))"
    ))
    Keep_defender_source_evidence = (Get-DefenderAction SetVariable -After Build_defender_source_evidence -Inputs @{
        name = 'DefenderEvidence'; value = "@outputs('Build_defender_source_evidence')"
    })
    Filter_exact_defender_match = (Get-DefenderAction Query -After Keep_defender_source_evidence -Secure -Inputs @{
        from = "@take(body('Validate_defender_response')?['results'],201)"
        where = "@equals(item()?['SourceAgentId'],outputs('Defender_source_agent_id'))"
    })
    If_unique_defender_source_match = (Get-DefenderCondition -After Filter_exact_defender_match -Expression "@equals(length(body('Filter_exact_defender_match')),1)" -Actions ([ordered]@{
        Defender_identity_projection = (Get-DefenderAction Compose -Secure -Inputs $identity)
    } + $matchedActions) -Otherwise ([ordered]@{
        Build_defender_match_error = (Get-DefenderAction Compose -Secure -Inputs (
            "@setProperty(variables('DefenderEvidence'),'errors',if(empty(body('Filter_exact_defender_match'))," +
            "json('[{`"code`":`"DefenderExactMatchNotObservedInBoundedSource`"}]'),json('[{`"code`":`"DefenderExactMatchAmbiguous`"}]')))"
        ))
        Keep_defender_match_error = (Get-DefenderAction SetVariable -After Build_defender_match_error -Inputs @{
            name = 'DefenderEvidence'; value = "@outputs('Build_defender_match_error')"
        })
    }))
}
$readActions.Read_defender_configuration.limit = @{ timeout = 'PT8S' }
$actions['Enrich_defender'] = @{
    type = 'Scope'
    runAfter = @{
        Enrich_configuration = @('Succeeded', 'Failed', 'TimedOut', 'Skipped')
        Handle_configuration_error = @('Succeeded', 'Skipped')
        Keep_source_error = @('Succeeded', 'Skipped')
    }
    actions = @{
        If_defender_eligible = (Get-DefenderCondition -Expression $gate -Actions $readActions -Otherwise @{})
    }
}
$actions['Handle_defender_error'] = @{
    type = 'Scope'; runAfter = @{ Enrich_defender = @('Failed', 'TimedOut') }
    actions = [ordered]@{
        Build_defender_error = (Get-DefenderAction Compose -Secure -Inputs (
            "@setProperty(setProperty(variables('DefenderEvidence'),'status'," +
            "if(equals(variables('DefenderEvidence')?['binding']?['status'],'available'),'partial','unavailable'))," +
            "'errors',union(if(equals(variables('DefenderEvidence')?['errors']?[0]?['code'],'DefenderNotEligible'),json('[]'),variables('DefenderEvidence')?['errors'])," +
            "json('[{`"code`":`"DefenderEnrichmentFailed`"}]')))"
        ))
        Keep_defender_error = (Get-DefenderAction SetVariable -After Build_defender_error -Inputs @{ name = 'DefenderEvidence'; value = "@outputs('Build_defender_error')" })
    }
}
$response = $actions.Respond_to_the_agent
$response.inputs.body.evidenceJson = $response.inputs.body.evidenceJson.Replace(
    "variables('ConfigurationEvidence')",
    "setProperty(variables('ConfigurationEvidence'),'security',variables('DefenderEvidence'))")
$response.runAfter.Enrich_defender = @('Succeeded', 'Failed', 'TimedOut', 'Skipped')
$response.runAfter.Handle_defender_error = @('Succeeded', 'Skipped')

$serialized = ConvertTo-DefenderStableObject $flow | ConvertTo-Json -Depth 100
$null = $serialized | ConvertFrom-Json -AsHashtable
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ine $sourceHash) {
    throw 'The source changed during transformation. No file was written.'
}
$stream = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
try {
    $outputBytes = [Text.UTF8Encoding]::new($false).GetBytes($serialized + "`n")
    $stream.Write($outputBytes, 0, $outputBytes.Length)
}
finally { $stream.Dispose() }

[pscustomobject]@{
    operation = 'local_defender_flow_staging_only'; cloud_write = $false
    source_path = $source; source_sha256 = $sourceHash; output_path = $output
    output_sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
    additional_external_read_actions = 1; maximum_additional_external_calls_per_lookup = 1
    maximum_additional_connector_timeout_seconds = 8; source_row_limit = 201; indicator_limit = 20
    native_connection_reference = @{
        connectionreferencelogicalname = $logicalName; connectorid = $apiId
        connectionid = 'e0e0e0e0-0000-4000-8000-0000-00000042'
        environmentid = $environmentId; tenantid = $tenantId
    }
    native_prerequisite = 'Connection-reference creation and resolution; fixed Query default/enum alignment; publication and runtime proof are coordinator-owned.'
}
