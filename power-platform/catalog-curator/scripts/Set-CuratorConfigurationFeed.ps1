#requires -Version 7.0
<#
.SYNOPSIS
Stages a read-only configuration feed in a separate copy of the approved Curator flow.
.DESCRIPTION
Local JSON transformation only: no authentication, publication or cloud operations.
The approved source's canonical fingerprint guards its Registry actions, candidate
branch, trigger, response and connection shape. Existing files are never overwritten.

The three new Dataverse list operations are bounded, non-paginating reads. Their
organization parameter is an environment URL; the organizations read additionally
checks the expected organization ID before either configuration read. The caller
must separately verify the connection's tenant and authorize native deployment.
Connector contract: https://learn.microsoft.com/connectors/commondataserviceforapps/
Secure-data contract:
https://learn.microsoft.com/azure/logic-apps/set-up-security-permissions#secure-data-in-run-history-by-using-obfuscation

Configuration is not effective-behavior or security evidence. Flow-definition
projection and Defender integration are deliberately unavailable, not inferred.
Dataverse rows describe current saved configuration, not a proved published
execution snapshot; publishedon is metadata, not a version binding.
.PARAMETER ExpectedSourceSha256
Optional raw-file SHA256 precondition, in addition to the approved JSON-shape guard.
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
$flow = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff) |
    ConvertFrom-Json -AsHashtable
$canonical = $flow | ConvertTo-Json -Depth 100 -Compress
$shapeHash = [Convert]::ToHexString(
    [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($canonical))).ToLowerInvariant()
if ($shapeHash -cne 'a1a9a4979a7180045be71650b1ae1cb1370bde64dba37e9eb7880bca54242e4a') {
    throw ("Unexpected approved Registry connector/flow action shape. Observed shape SHA-256: $shapeHash. No file was written.")
}

function New-FeedAction {
    param([string]$Type, $Inputs, [string]$After, [switch]$Secure)
    $action = [ordered]@{ type = $Type; runAfter = @{}; inputs = $Inputs }
    if ($After) { $action.runAfter[$After] = @('Succeeded') }
    if ($Secure) {
        $properties = switch ($Type) {
            # These built-ins hide their outputs through Secure Inputs, not an outputs flag.
            { $_ -in @('Compose', 'ParseJson') } { 'inputs'; break }
            { $_ -in @('OpenApiConnection', 'Query', 'Select') } { 'inputs'; 'outputs'; break }
            # SetVariable supports neither flag; only bounded projections enter variables.
            'SetVariable' { break }
            default { throw "Secure-data support is not defined for action type '$Type'." }
        }
        if ($properties) {
            $action.runtimeConfiguration = @{ secureData = @{ properties = @($properties) } }
        }
    }
    return $action
}

function New-FeedRead {
    param([hashtable]$Parameters, [string]$After)
    $action = New-FeedAction -Type OpenApiConnection -After $After -Secure -Inputs @{
        host = @{
            apiId = '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps'
            operationId = 'ListRecordsWithOrganization'
            connectionName = 'shared_commondataserviceforapps'
        }
        parameters = (@{ organization = 'https://example-org.crm.dynamics.com' } + $Parameters)
        retryPolicy = @{ type = 'none' }
    }
    $action.limit = @{ timeout = 'PT8S' }
    return $action
}

function New-FeedCondition {
    param([string]$Expression, $Actions, $Otherwise, [string]$After)
    $condition = [ordered]@{
        type = 'If'; expression = $Expression; runAfter = @{}
        actions = $Actions; else = @{ actions = $Otherwise }
    }
    if ($After) { $condition.runAfter[$After] = @('Succeeded') }
    return $condition
}

function New-UnavailableEvidence {
    param([string]$Code)
    return [ordered]@{
        status = 'unavailable'
        source = @{
            system = 'Microsoft Dataverse'
            organizationUrl = 'https://example-org.crm.dynamics.com'
            expectedOrganizationId = 'e0e0e0e0-0000-4000-8000-000000000004'
            verifiedOrganizationId = $null
            stateBasis = 'Current saved Dataverse configuration; not a proved published execution snapshot'
        }
        version = @{ projection = '1.0' }
        collectedAt = '@utcNow()'
        binding = $null
        technicalOwner = @{ status = 'unavailable'; id = $null; name = $null; type = 'unknown'; basis = 'not collected' }
        security = @{
            status = 'unavailable'; source = 'Microsoft Defender for AI Agents'
            code = 'DefenderFeedNotConnected'
            basis = 'No Defender inventory, findings, coverage or protection evidence collected; no security assessment inferred.'
        }
        errors = @(@{ code = $Code })
        limitations = @('No business-owner acceptance, effective behavior, autonomy or security conclusion is established.')
    }
}

function Get-GuidGuard {
    param([string]$Value)
    # WDL has no regex function. Whitelist all characters AND check every UUID separator.
    # Padding makes substring safe even when the source ID is missing or malformed.
    $residue = $Value
    foreach ($character in '0123456789abcdef-'.ToCharArray()) {
        $residue = "replace($residue,'$character','')"
    }
    $conditions = @("equals(length($Value),36)", "empty($residue)")
    foreach ($position in @(8, 13, 18, 23)) {
        $conditions += "equals(substring(concat($Value,'000000000000000000000000000000000000'),$position,1),'-')"
    }
    $conditions += "equals(length(split($Value,'-')),5)"
    return '@and(' + ($conditions -join ',') + ')'
}

function ConvertTo-StableFlowObject {
    param($Value)
    if ($Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in @($Value.Keys | Sort-Object -CaseSensitive)) {
            $result[$key] = ConvertTo-StableFlowObject $Value[$key]
        }
        return ,$result
    }
    if ($Value -is [array]) {
        $items = @(foreach ($child in $Value) { ,(ConvertTo-StableFlowObject $child) })
        return ,$items
    }
    return ,$Value
}

$definition = $flow.properties.definition
$actions = $definition.actions
$flow.properties.connectionReferences['shared_commondataserviceforapps'] = @{
    api = @{ name = 'shared_commondataserviceforapps' }
    connection = @{ connectionReferenceLogicalName = 'cap_CuratorConfigurationRead' }
    runtimeSource = 'embedded'
}
$instructionsUnavailable = @{
    status = 'unavailable'
    source = 'bots.configuration.agentSettings.instructions.segments[].value (StaticSegment only)'
    segments = @()
    truncated = $false
    errors = @(@{ code = 'InstructionConfigurationUnavailable' })
}
$actions.Initialize_lookup.inputs.variables += @(
    @{ name = 'ConfigurationEvidence'; type = 'object'; value = (New-UnavailableEvidence 'ConfigurationNotEligible') },
    @{ name = 'InstructionEvidence'; type = 'object'; value = $instructionsUnavailable }
)

$record = "variables('Evidence')?['records']?[0]"
$manifest = "toLower(string(coalesce($record`?['manifestId'],'')))"
$bot = "body('Read_bound_bot')?['value']?[0]"
$botId = "toLower(string(coalesce($bot`?['botid'],'')))"
$eligible = "@and(empty(variables('LookupError')),equals(variables('Evidence')?['collectionState'],'succeeded')," +
    "not(startsWith(outputs('Normalize_query'),'catalog candidates'))," +
    "not(equals(variables('Evidence')?['operation'],'catalogCandidates'))," +
    "equals(length(variables('Evidence')?['records']),1),equals(variables('Evidence')?['matchedOnReturnedPage'],1)," +
    "not(empty($record`?['id'])),equals(variables('Detail')?['id'],$record`?['id'])," +
    "or(equals(toLower(trim(coalesce($record`?['displayName'],''))),outputs('Normalize_query'))," +
    "equals(toLower(trim(coalesce($record`?['id'],''))),outputs('Normalize_query'))))"

$parseInstructions = [ordered]@{
    Parse_bot_configuration = (New-FeedAction Compose -Secure -Inputs "@json(coalesce($bot`?['configuration'],'{}'))")
    Filter_static_instruction_segments = (New-FeedAction Query -After Parse_bot_configuration -Secure -Inputs @{
        from = "@coalesce(outputs('Parse_bot_configuration')?['agentSettings']?['instructions']?['segments'],json('[]'))"
        where = "@and(equals(coalesce(item()?['`$kind'],item()?['kind'],''),'StaticSegment'),not(empty(item()?['value'])))"
    })
    Project_instruction_segments = (New-FeedAction Select -After Filter_static_instruction_segments -Secure -Inputs @{
        from = "@take(body('Filter_static_instruction_segments'),3)"
        select = @{
            value = "@take(string(item()?['value']),3000)"
            truncated = "@greater(length(string(item()?['value'])),3000)"
        }
    })
    Filter_truncated_instruction_segments = (New-FeedAction Query -After Project_instruction_segments -Secure -Inputs @{
        from = "@body('Project_instruction_segments')"
        where = "@item()?['truncated']"
    })
    Keep_instruction_projection = (New-FeedAction SetVariable -After Filter_truncated_instruction_segments -Secure -Inputs @{
        name = 'InstructionEvidence'
        value = @{
            status = "@if(empty(body('Filter_static_instruction_segments')),'unavailable',if(or(greater(length(body('Filter_static_instruction_segments')),3),not(empty(body('Filter_truncated_instruction_segments'))),not(equals(length(coalesce(outputs('Parse_bot_configuration')?['agentSettings']?['instructions']?['segments'],json('[]'))),length(body('Filter_static_instruction_segments'))))),'partial','available'))"
            source = $instructionsUnavailable.source
            segments = "@body('Project_instruction_segments')"
            truncated = "@or(greater(length(body('Filter_static_instruction_segments')),3),not(empty(body('Filter_truncated_instruction_segments'))))"
            unsupportedSegmentsOmitted = "@not(equals(length(coalesce(outputs('Parse_bot_configuration')?['agentSettings']?['instructions']?['segments'],json('[]'))),length(body('Filter_static_instruction_segments'))))"
            errors = "@if(empty(body('Filter_static_instruction_segments')),json('[{`"code`":`"StaticInstructionsNotObserved`"}]'),json('[]'))"
        }
    })
}

$botMetadata = New-UnavailableEvidence 'ComponentReadFailed'
$botMetadata.status = 'partial'
$botMetadata.source.verifiedOrganizationId = 'e0e0e0e0-0000-4000-8000-000000000004'
$botMetadata.source.tables = @('bots', 'botcomponents')
$botMetadata.version.botModifiedOn = "@$bot`?['modifiedon']"
$botMetadata.version.botPublishedOn = "@$bot`?['publishedon']"
$botMetadata.binding = @{
    basis = 'Registry.records[0].manifestId == bots.componentidunique; exactly one returned bot; no continuation'
    registryPackageId = "@$record`?['id']"
    manifestId = "@$manifest"
    componentidunique = "@$bot`?['componentidunique']"
    botid = "@$botId"
    botName = "@take(coalesce($bot`?['name'],''),160)"
}
$botMetadata.technicalOwner = @{
    status = "@if(empty($bot`?['_ownerid_value']),'unavailable',if(and(empty($bot`?['owninguser']?['systemuserid']),empty($bot`?['owningteam']?['teamid'])),'partial','available'))"
    id = "@$bot`?['_ownerid_value']"
    name = "@take(coalesce($bot`?['owninguser']?['fullname'],$bot`?['owningteam']?['name'],''),160)"
    type = "@if(not(empty($bot`?['owninguser']?['systemuserid'])),'user',if(not(empty($bot`?['owningteam']?['teamid'])),'team','unknown'))"
    basis = 'Dataverse technical record owner via owninguser/owningteam; NOT accepted business ownership'
}
$botMetadata.instructions = $instructionsUnavailable
$botMetadata.components = @()
$botMetadata.knowledge = @{
    status = 'unavailable'
    basis = 'Not collected; component type or filename alone does not establish a knowledge-source category.'
}
$botMetadata.actions = @{
    status = 'unavailable'; code = 'AssociatedFlowDetailsUnsupported'
    basis = 'No associated flow definitions, operation IDs, approvals or effective action behavior have been collected.'
}
$botMetadata.triggers = @{
    status = 'unavailable'; code = 'AssociatedFlowDetailsUnsupported'
    basis = 'No trigger definitions collected; absence of projected tools is not proof of advisory-only behavior.'
}
$botMetadata.limitations = @(
    'Configured metadata only, not observed runtime behavior or accepted business ownership.'
    'Current saved Dataverse configuration is not a proved published execution snapshot; bots.publishedon does not bind these definitions to published runtime.'
    'Effective permissions and runtime behavior are unknown; neither agent names nor instruction claims establish the categories or public availability of all sources.'
    'Only configuration.agentSettings.instructions StaticSegment values are supported; other instruction sources are unavailable.'
    'At most 3 instruction segments of 3000 characters and 100 components; no automatic continuation.'
    'Only the exact structural WebsiteKnowledgeSource kind is recognized; uploaded-file category otherwise remains unknown.'
    'Website-source recognition checks exact YAML lines at common indentation levels, not arbitrary YAML semantics or source reachability.'
    'Associated flow details are unsupported; approval presence would not establish a gate on every action.'
    'No Defender feed or custom risk score; security remains unavailable until independently verified native evidence is connected.'
    'Organization-ID verification is not tenant proof; the deployed connection requires separate tenant verification.'
)

$componentLines = "split(replace(coalesce(item()?['data'],''),decodeUriComponent('%0D'),''),decodeUriComponent('%0A'))"
$websiteChecks = foreach ($indent in @(0, 2, 4, 6, 8)) {
    "contains($componentLines,'$(' ' * $indent)kind: WebsiteKnowledgeSource')"
}
$websiteKind = 'or(' + ($websiteChecks -join ',') + ')'
$boundActions = [ordered]@{
    Keep_bot_metadata = (New-FeedAction SetVariable -Secure -Inputs @{ name = 'ConfigurationEvidence'; value = $botMetadata })
    Read_instruction_projection = @{
        type = 'Scope'; runAfter = @{ Keep_bot_metadata = @('Succeeded') }; actions = $parseInstructions
    }
    Handle_instruction_error = (New-FeedAction SetVariable -Secure -Inputs @{
        name = 'InstructionEvidence'; value = $instructionsUnavailable
    })
    Build_instruction_evidence = (New-FeedAction Compose -Secure -Inputs "@setProperty(variables('ConfigurationEvidence'),'instructions',variables('InstructionEvidence'))")
    Keep_instruction_evidence = (New-FeedAction SetVariable -After Build_instruction_evidence -Secure -Inputs @{
        name = 'ConfigurationEvidence'; value = "@outputs('Build_instruction_evidence')"
    })
    Read_bound_components = (New-FeedRead -After Keep_instruction_evidence -Parameters @{
        entityName = 'botcomponents'
        '$select' = 'botcomponentid,componenttype,schemaname,description,data,modifiedon'
        '$filter' = "@concat('_parentbotid_value eq ',$botId)"
        '$top' = 100
    })
    Validate_component_response = (New-FeedAction ParseJson -After Read_bound_components -Secure -Inputs @{
        content = "@body('Read_bound_components')"
        schema = @{
            type = 'object'
            required = @('value')
            properties = @{ value = @{ type = 'array'; items = @{ type = 'object' } } }
        }
    })
    Handle_component_response_error = @{
        type = 'Scope'
        runAfter = @{ Validate_component_response = @('Failed', 'TimedOut') }
        actions = [ordered]@{
            Build_component_response_error = (New-FeedAction Compose -Secure -Inputs (
                "@setProperty(setProperty(variables('ConfigurationEvidence'),'componentCollection'," +
                "json('{`"status`":`"unavailable`"}')),'errors',json('[{`"code`":`"ComponentResponseInvalid`"}]'))"
            ))
            Keep_component_response_error = (New-FeedAction SetVariable -After Build_component_response_error -Secure -Inputs @{
                name = 'ConfigurationEvidence'; value = "@outputs('Build_component_response_error')"
            })
        }
    }
    Project_bound_components = (New-FeedAction Select -After Validate_component_response -Secure -Inputs @{
        from = "@take(body('Validate_component_response')?['value'],100)"
        select = @{
            botcomponentid = "@item()?['botcomponentid']"
            componentType = "@item()?['componenttype']"
            schemaName = "@take(coalesce(item()?['schemaname'],''),160)"
            description = "@take(coalesce(item()?['description'],''),400)"
            metadataTruncated = "@or(greater(length(coalesce(item()?['schemaname'],'')),160),greater(length(coalesce(item()?['description'],'')),400))"
            modifiedOn = "@item()?['modifiedon']"
            configuredWebsiteSource = "@$websiteKind"
            sourceKind = "@if($websiteKind,'WebsiteKnowledgeSource','unknown')"
        }
    })
    Build_configuration_projection = (New-FeedAction Compose -After Project_bound_components -Secure -Inputs (
        "@setProperty(setProperty(setProperty(setProperty(setProperty(variables('ConfigurationEvidence')," +
        "'components',body('Project_bound_components')),'componentCollection'," +
        "setProperty(setProperty(setProperty(json('{}'),'returnedCount',length(coalesce(body('Read_bound_components')?['value'],json('[]'))))," +
        "'sourcePageHasContinuation',not(empty(body('Read_bound_components')?['@odata.nextLink'])))," +
        "'truncated',or(not(empty(body('Read_bound_components')?['@odata.nextLink'])),greater(length(coalesce(body('Read_bound_components')?['value'],json('[]'))),100))))," +
        "'knowledge',json('{`"status`":`"partial`",`"basis`":`"Only projected exact structural source-kind facts; component type and filenames do not prove source category, availability or content.`"}'))," +
        "'errors',union(variables('InstructionEvidence')?['errors'],if(or(not(empty(body('Read_bound_components')?['@odata.nextLink']))," +
        "greater(length(coalesce(body('Read_bound_components')?['value'],json('[]'))),100)),json('[{`"code`":`"ComponentListTruncated`"}]'),json('[]'))))," +
        "'status','partial')"
    ))
    Keep_configuration_projection = (New-FeedAction SetVariable -After Build_configuration_projection -Secure -Inputs @{
        name = 'ConfigurationEvidence'; value = "@outputs('Build_configuration_projection')"
    })
}
$boundActions.Handle_instruction_error.runAfter = @{ Read_instruction_projection = @('Failed', 'TimedOut') }
$boundActions.Build_instruction_evidence.runAfter = @{
    Read_instruction_projection = @('Succeeded', 'Failed', 'TimedOut')
    Handle_instruction_error = @('Succeeded', 'Skipped')
}

$botBindingGuard = "@and(equals(length(coalesce(body('Read_bound_bot')?['value'],json('[]'))),1)," +
    "empty(body('Read_bound_bot')?['@odata.nextLink']),equals(toLower(string(coalesce($bot`?['componentidunique'],''))),$manifest)," +
    (Get-GuidGuard $botId).Substring(1) + ')'
$orgGuard = "@and(equals(length(coalesce(body('Read_configuration_organization')?['value'],json('[]'))),1)," +
    "empty(body('Read_configuration_organization')?['@odata.nextLink'])," +
    "equals(toLower(string(coalesce(body('Read_configuration_organization')?['value']?[0]?['organizationid'],''))),'e0e0e0e0-0000-4000-8000-000000000004'))"
$organizationActions = [ordered]@{
    Read_bound_bot = (New-FeedRead -Parameters @{
        entityName = 'bots'
        '$select' = 'botid,name,componentidunique,_ownerid_value,publishedon,modifiedon,configuration'
        '$expand' = 'owninguser($select=fullname,systemuserid),owningteam($select=name,teamid)'
        '$filter' = "@concat('componentidunique eq ',$manifest)"
        '$top' = 2
    })
    If_unique_manifest_binding = (New-FeedCondition -After Read_bound_bot -Expression $botBindingGuard -Actions $boundActions -Otherwise @{
        Keep_binding_unavailable = (New-FeedAction SetVariable -Inputs @{
            name = 'ConfigurationEvidence'; value = (New-UnavailableEvidence 'AgentBindingNotUniqueOrInvalid')
        })
    })
}
$manifestActions = [ordered]@{
    Read_configuration_organization = (New-FeedRead -Parameters @{
        entityName = 'organizations'; '$select' = 'organizationid'; '$top' = 2
    })
    If_expected_configuration_organization = (New-FeedCondition -After Read_configuration_organization -Expression $orgGuard -Actions $organizationActions -Otherwise @{
        Keep_organization_unavailable = (New-FeedAction SetVariable -Inputs @{
            name = 'ConfigurationEvidence'; value = (New-UnavailableEvidence 'OrganizationIdentityMismatch')
        })
    })
}
$actions['Enrich_configuration'] = [ordered]@{
    type = 'Scope'
    runAfter = @{ Keep_source_error = @('Succeeded', 'Skipped'); Search_registry = @('Succeeded', 'Failed', 'TimedOut') }
    actions = @{
        If_configuration_eligible = (New-FeedCondition -Expression $eligible -Actions @{
            If_safe_manifest_id = (New-FeedCondition -Expression (Get-GuidGuard $manifest) -Actions $manifestActions -Otherwise @{
                Keep_manifest_unavailable = (New-FeedAction SetVariable -Inputs @{
                    name = 'ConfigurationEvidence'; value = (New-UnavailableEvidence 'InvalidRegistryManifestId')
                })
            })
        } -Otherwise @{})
    }
}
$actions['Handle_configuration_error'] = @{
    type = 'Scope'
    runAfter = @{ Enrich_configuration = @('Failed', 'TimedOut') }
    actions = [ordered]@{
        Build_configuration_error = (New-FeedAction Compose -Secure -Inputs (
            "@setProperty(setProperty(variables('ConfigurationEvidence'),'status'," +
            "if(empty(variables('ConfigurationEvidence')?['binding']),'unavailable','partial'))," +
            "'errors',union(coalesce(variables('ConfigurationEvidence')?['errors'],json('[]'))," +
            "json('[{`"code`":`"ConfigurationEnrichmentFailed`"}]')))"
        ))
        Keep_configuration_error = (New-FeedAction SetVariable -After Build_configuration_error -Secure -Inputs @{
            name = 'ConfigurationEvidence'; value = "@outputs('Build_configuration_error')"
        })
    }
}
$response = $actions.Respond_to_the_agent
$originalResponse = $response.inputs.body.evidenceJson
# Wrap, rather than rebuild, the Registry expression: LookupError semantics remain unchanged.
$response.inputs.body.evidenceJson = '@string(setProperty(' +
    $originalResponse.Substring(8, $originalResponse.Length - 9) +
    ",'configurationEvidence',variables('ConfigurationEvidence')))"
$response.runAfter = @{
    Keep_source_error = @('Succeeded', 'Skipped')
    Enrich_configuration = @('Succeeded', 'Failed', 'TimedOut', 'Skipped')
    Handle_configuration_error = @('Succeeded', 'Skipped')
}

$serialized = ConvertTo-StableFlowObject $flow | ConvertTo-Json -Depth 100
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
    operation = 'local_configuration_flow_staging_only'
    cloud_write = $false
    source_path = $source
    source_sha256 = $sourceHash
    output_path = $output
    output_sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
    additional_external_read_actions = 3
    maximum_additional_external_calls_per_lookup = 3
    maximum_additional_connector_timeout_seconds = 24
    associated_flow_details = 'unsupported'
    defender_feed = 'not_connected'
}
