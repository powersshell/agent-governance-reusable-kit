#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSourceSha256
)
$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $SourcePath).ProviderPath
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if ($source -ieq $output -or (Test-Path -LiteralPath $output)) {
    throw 'Output must be a separate, new file; no source or existing output is overwritten.'
}
$bytes = [IO.File]::ReadAllBytes($source)
$sourceHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
if ($sourceHash -ine $ExpectedSourceSha256) { throw 'ExpectedSourceSha256 does not match; the source is stale. No file was written.' }

function ConvertTo-ProfileStableObject($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in @($Value.Keys | Sort-Object -CaseSensitive)) { $result[$key] = ConvertTo-ProfileStableObject $Value[$key] }
        return ,$result
    }
    if ($Value -is [array]) { return ,@(foreach ($child in $Value) { ,(ConvertTo-ProfileStableObject $child) }) }
    return ,$Value
}
function Get-ProfileShapeHash($Value) {
    $json = ConvertTo-ProfileStableObject $Value | ConvertTo-Json -Depth 100 -Compress
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($json))).ToLowerInvariant()
}
$flow = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff) | ConvertFrom-Json -AsHashtable
if ((Get-ProfileShapeHash $flow) -cne '7f0d80fd8de98a1945cf0888836143d6463d96a269a9d6579e04233f9bca04a7') {
    throw ("Unexpected approved Advisor/Purview flow envelope. Observed shape SHA-256: $(Get-ProfileShapeHash $flow). No file was written.")
}
$sourceDefinitionHash = Get-ProfileShapeHash $flow.properties.definition
function New-ProfileAction([string]$Type, $Inputs, [string]$After) {
    $action = @{ type = $Type; runAfter = @{}; inputs = $Inputs }
    if ($After) { $action.runAfter[$After] = @('Succeeded') }
    if ($Type -in @('Compose', 'ParseJson')) {
        $action.runtimeConfiguration = @{ secureData = @{ properties = @('inputs') } }
    } elseif ($Type -in @('Select', 'Query')) {
        $action.runtimeConfiguration = @{ secureData = @{ properties = @('inputs', 'outputs') } }
    } elseif ($Type -ne 'SetVariable') { throw 'Unsupported profile action type.' }
    return $action
}
function New-ProfileCondition($Expression, $Actions, $Otherwise, [string]$After) {
    $condition = @{ type = 'If'; expression = $Expression; actions = $Actions; else = @{ actions = $Otherwise }; runAfter = @{} }
    if ($After) { $condition.runAfter[$After] = @('Succeeded') }
    return $condition
}
function Set-ProfileText([string]$Text) {
    New-ProfileAction SetVariable @{ name = 'ProfileMarkdown'; value = $Text }
}
function Get-ProfileGuidGuard([string]$Value) {
    $residue = $Value
    foreach ($character in '0123456789abcdef-'.ToCharArray()) { $residue = "replace($residue,'$character','')" }
    $checks = @("equals(length($Value),36)", "empty($residue)", "equals(length(split($Value,'-')),5)",
        "not(equals($Value,'00000000-0000-0000-0000-000000000000'))")
    foreach ($position in @(8, 13, 18, 23)) {
        $checks += "equals(substring(concat($Value,'000000000000000000000000000000000000'),$position,1),'-')"
    }
    'and(' + ($checks -join ',') + ')'
}
function Get-ProfileCell([string]$Value) {
    $escaped = "take(coalesce($Value,''),600)"
    foreach ($pair in @(@('\', '\\'), @('&', '&amp;'), @('<', '&lt;'), @('>', '&gt;'),
            @('|', '\|'), @('*', '\*'), @('_', '\_'), @('`', '\`'), @('[', '\['), @(']', '\]'))) {
        $escaped = "replace($escaped,'$($pair[0])','$($pair[1])')"
    }
    foreach ($code in @('%0D', '%0A', '%09')) { $escaped = "replace($escaped,decodeUriComponent('$code'),' ')" }
    "concat($escaped,if(greater(length(coalesce($Value,'')),600),' (text shortened)',''))"
}
function Get-ProfileRow([string]$Dimension, [string]$Cell) {
    "concat('**',$(Get-ProfileCell $Dimension),'**',decodeUriComponent('%0A'),$(Get-ProfileCell $Cell))"
}
$actions = $flow.properties.definition.actions
$response = $actions.Respond_to_the_agent
$settled = $response.runAfter | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
$originalEvidenceExpression = $response.inputs.body.evidenceJson
$failure = 'The lookup evidence could not be formatted. No profile was rendered; owner, security and protection remain unverified. A human must review the source/formatting failure. This is not a no-match or safety finding.'
$actions.Initialize_lookup.inputs.variables += @{ name = 'ProfileMarkdown'; type = 'string'; value = $failure }
$cfg = "variables('ConfigurationEvidence')"
$def = "variables('DefenderEvidence')"
$pur = "variables('PurviewEvidence')"
$records = "coalesce(variables('Evidence')?['records'],json('[]'))"
# The sentinel makes first() safe even when WDL eagerly evaluates guard operands.
$record = "first(union($records,json('[{}]')))"
$manifestExpression = "toLower(string(coalesce($record`?['manifestId'],'')))"
$botExpression = "toLower(string(coalesce($cfg`?['binding']?['botid'],'')))"
$environmentExpression = "toLower(string(coalesce($cfg`?['source']?['environmentId'],'')))"
$manifest = "outputs('Profile_manifest_id')"
$bot = "outputs('Profile_bot_id')"
$envId = "outputs('Profile_environment_id')"
$configurationBound = '@and(' +
    "or(equals($cfg`?['status'],'available'),equals($cfg`?['status'],'partial'))," +
    "equals($cfg`?['source']?['tenantId'],'e0e0e0e0-0000-4000-8000-000000000001')," +
    "equals($envId,'e0e0e0e0-0000-4000-8000-000000000003')," +
    "equals($cfg`?['source']?['verifiedOrganizationId'],'e0e0e0e0-0000-4000-8000-000000000004')," +
    "equals($cfg`?['binding']?['registryPackageId'],$record`?['id'])," +
    "equals(toLower(string(coalesce($cfg`?['binding']?['manifestId'],''))),$manifest)," +
    "equals(toLower(string(coalesce($cfg`?['binding']?['componentidunique'],''))),$manifest)," +
    (Get-ProfileGuidGuard $manifest) + ',' + (Get-ProfileGuidGuard $bot) + ')'
$ownerBound = "@and(outputs('Profile_configuration_bound'),equals($cfg`?['technicalOwner']?['status'],'available')," +
    "not(empty($cfg`?['technicalOwner']?['id'])),not(empty($cfg`?['technicalOwner']?['name']))," +
    "or(equals($cfg`?['technicalOwner']?['type'],'user'),equals($cfg`?['technicalOwner']?['type'],'team')))"
$defenderBound = "@and(outputs('Profile_configuration_bound'),equals($def`?['binding']?['status'],'available')," +
    "equals($def`?['source']?['scope'],'single_agent')," +
    "equals(toLower(string(coalesce($def`?['binding']?['sourceAgentId'],''))),concat($envId,'_',$bot)))"
$savedQuery = "variables('PurviewSnapshotBindings')?[$bot]"
$purviewBound = "@and(outputs('Profile_configuration_bound')," +
    "equals($pur`?['source']?['tenantId'],$cfg`?['source']?['tenantId'])," +
    "equals(toLower(string(coalesce($pur`?['source']?['environmentId'],''))),$envId)," +
    "equals(toLower(string(coalesce($pur`?['source']?['botId'],''))),$bot)," +
    "equals($pur`?['source']?['selection'],'explicit_query_id')," +
    "or(and(empty($savedQuery),empty($pur`?['queryId']),equals($pur`?['status'],'not_collected'))," +
    "and(not(empty($savedQuery)),equals($pur`?['queryId'],$savedQuery))))"
$native = "$def`?['nativeRisk']"
$countCfgErrors = "string(length(coalesce($cfg`?['errors'],json('[]'))))"
$countDefErrors = "string(add(length(coalesce($def`?['errors'],json('[]'))),length(coalesce($native`?['errors'],json('[]')))))"
$countPurErrors = "string(length(coalesce($pur`?['errors'],json('[]'))))"
$rows = @(
    @{ dimension = 'Agent'; cell = "@coalesce(body('Validate_profile_display_fields')?['agentName'],'Name not reported')" },
    @{ dimension = 'Declared purpose'; cell = "@concat(if(empty(body('Validate_profile_display_fields')?['declaredPurpose']),'Not documented',body('Validate_profile_display_fields')?['declaredPurpose']),' (Listed in the Registry, not verified behavior)')" },
    @{ dimension = 'Data accessed'; cell = "@if(outputs('Profile_configuration_bound'),concat('Configuration ',coalesce($cfg`?['status'],'unavailable'),'; source errors: ',$countCfgErrors,'; ',string(length(body('Profile_website_sources'))),' website source(s) listed. Other data sources may exist. Data sensitivity has not been assessed.'),'Configuration unavailable/unbound; no source categories accepted. Data sensitivity has not been assessed.')" },
    @{ dimension = 'What it can do'; cell = 'Actual permissions and actions are not verified. Listed settings do not prove that triggers or approval checks are enforced.' },
    @{ dimension = 'Impact on people'; cell = 'Not documented in this evidence. Saved settings do not show whether the agent influences decisions or recommendations about people.' },
    @{ dimension = 'Owner'; cell = "@if(outputs('Profile_owner_bound'),concat(body('Validate_profile_display_fields')?['technicalOwnerName'],' (technical owner)'),'Not documented')" },
    @{ dimension = 'Security (Defender)'; cell = "@if(outputs('Profile_defender_bound'),concat('Source ',coalesce($def`?['status'],'unavailable'),'; native indicators ',coalesce($native`?['status'],'unavailable'),'; source errors: ',$countDefErrors,'; malformed indicators: ',string(coalesce($native`?['malformedCount'],'not reported')),'; incomplete indicators: ',string(coalesce($native`?['incompleteIndicatorCount'],'not reported')),if(or(equals($native`?['truncated'],true),equals($def`?['source']?['sourceTruncated'],true)),'; truncated',''),'; protection unverified.'),concat('Unavailable/unbound Defender source; no native indicators accepted; source errors: ',$countDefErrors,'; protection unverified.'))" }
)
$indicatorTitle = "concat('Defender - ',if(empty(item()?['title']),'Title not reported',item()?['title']))"
$indicatorCell = "concat(if(empty(item()?['severity']),'Unscored (native not assigned)',item()?['severity']),'; '," +
    "if(equals(item()?['isActive'],null),'Status not reported',if(equals(item()?['isActive'],true),'Active','Inactive'))," +
    "if(equals(item()?['fieldsMissing'],true),'; incomplete native fields','')," +
    "if(equals(item()?['textTruncated'],true),'; source text truncated',''))"
$purviewCell = "if(outputs('Profile_purview_bound'),concat('Historical ',coalesce($pur`?['status'],'unavailable')," +
    "'; query ',coalesce($pur`?['queryStatus'],'not reported'),'; window: ',coalesce($pur`?['source']?['window']?['start'],'not collected'),' to ',coalesce($pur`?['source']?['window']?['end'],'not collected')," +
    "'; binding ',coalesce($pur`?['bindingStatus'],'unbound'),'; projection ',coalesce($pur`?['projectionStatus'],'not collected')," +
    "'; source errors: ',$countPurErrors," +
    "if(or(equals($pur`?['truncated'],true),equals($pur`?['source']?['isRecordCountLimitExceeded'],true)),'; truncated','')," +
    "if(equals($pur`?['status'],'no_events'),'; no matches in this query/window, not no data risk','')," +
    "'. The link between audit records and this agent is unverified; not current protection.')," +
    "concat('Unavailable/unbound Purview source; no historical snapshot accepted; source errors: ',$countPurErrors,'; protection unverified.'))"
$nullableString = @{ type = @('string', 'null') }
$nullableBoolean = @{ type = @('boolean', 'null') }
$render = [ordered]@{
    Profile_manifest_id = (New-ProfileAction Compose ('@' + $manifestExpression))
    Profile_bot_id = (New-ProfileAction Compose ('@' + $botExpression) 'Profile_manifest_id')
    Profile_environment_id = (New-ProfileAction Compose ('@' + $environmentExpression) 'Profile_bot_id')
    Profile_configuration_bound = (New-ProfileAction Compose $configurationBound 'Profile_environment_id')
    Profile_owner_bound = (New-ProfileAction Compose $ownerBound 'Profile_configuration_bound')
    Profile_defender_bound = (New-ProfileAction Compose $defenderBound 'Profile_owner_bound')
    Profile_purview_bound = (New-ProfileAction Compose $purviewBound 'Profile_defender_bound')
    Validate_profile_display_fields = (New-ProfileAction ParseJson @{
        content = @{
            agentName = "@$record`?['displayName']"
            declaredPurpose = "@variables('Detail')?['shortDescription']"
            technicalOwnerName = "@if(outputs('Profile_owner_bound'),$cfg`?['technicalOwner']?['name'],null)"
        }
        schema = @{ type = 'object'; additionalProperties = $false; required = @('agentName', 'declaredPurpose', 'technicalOwnerName'); properties = @{
            agentName = $nullableString; declaredPurpose = $nullableString; technicalOwnerName = $nullableString
        } }
    } 'Profile_purview_bound')
    Validate_profile_indicators = (New-ProfileAction ParseJson @{
        content = "@if(outputs('Profile_defender_bound'),coalesce($native`?['indicators'],json('[]')),json('[]'))"
        schema = @{ type = 'array'; maxItems = 20; items = @{ type = 'object'; properties = @{
            title = $nullableString; severity = $nullableString; isActive = $nullableBoolean
            fieldsMissing = $nullableBoolean; textTruncated = $nullableBoolean
        } } }
    } 'Validate_profile_display_fields')
    Profile_website_sources = (New-ProfileAction Query @{
        from = "@if(outputs('Profile_configuration_bound'),coalesce($cfg`?['components'],json('[]')),json('[]'))"
        where = "@and(equals(item()?['configuredWebsiteSource'],true),equals(item()?['sourceKind'],'WebsiteKnowledgeSource'))"
    } 'Validate_profile_indicators')
    Profile_executive_summary = (New-ProfileAction Compose (
        "@concat('Owner: '," +
        (Get-ProfileCell "if(outputs('Profile_owner_bound'),concat(body('Validate_profile_display_fields')?['technicalOwnerName'],' (technical owner; business accountability not confirmed)'),'Not documented; business accountability not confirmed')") +
        ",decodeUriComponent('%0A%0A'),'Native risk signals: '," +
        "if(outputs('Profile_defender_bound'),concat('Defender reports ',string(length(body('Validate_profile_indicators'))),' native indicator(s); see details. This is not an overall risk rating or proof of protection.'),'Defender evidence could not be linked to this agent; no native indicators accepted. Protection is not verified.')," +
        "decodeUriComponent('%0A%0A'),'What is missing: Business accountability, actual permissions, effects on people, data sensitivity and current protection are not verified. A human must review these gaps.')"
    ) 'Profile_website_sources')
    Build_profile_base_rows = (New-ProfileAction Compose $rows 'Profile_executive_summary')
    Format_profile_base_rows = (New-ProfileAction Select @{
        from = "@outputs('Build_profile_base_rows')"
        select = ('@' + (Get-ProfileRow "item()?['dimension']" "item()?['cell']"))
    } 'Build_profile_base_rows')
    Format_profile_indicator_rows = (New-ProfileAction Select @{
        from = "@body('Validate_profile_indicators')"
        select = ('@' + (Get-ProfileRow $indicatorTitle $indicatorCell))
    } 'Format_profile_base_rows')
    Format_profile_purview_row = (New-ProfileAction Compose ('@' + (Get-ProfileRow "'Purview (audit snapshot)'" $purviewCell)) 'Format_profile_indicator_rows')
    Profile_markdown_text = (New-ProfileAction Compose (
        "@concat(outputs('Profile_executive_summary'),decodeUriComponent('%0A%0A'),'Agent evidence details',decodeUriComponent('%0A%0A')," +
        "join(body('Format_profile_base_rows'),decodeUriComponent('%0A%0A'))," +
        "if(empty(body('Format_profile_indicator_rows')),'',concat(decodeUriComponent('%0A%0A'),join(body('Format_profile_indicator_rows'),decodeUriComponent('%0A%0A'))))," +
        "decodeUriComponent('%0A%0A'),outputs('Format_profile_purview_row'),decodeUriComponent('%0A%0A')," +
        "'These are saved settings and records, not proof of how the published agent runs. Business accountability not confirmed; protection unverified. " +
        "Native severities are not overall risk; no custom score or safety approval. This lookup covers one requested agent, not the full inventory. " +
        "Empty sources do not establish absence or safety. Labels/policy IDs are metadata, not content-wide classification. Material gaps require human review.')"
    ) 'Format_profile_purview_row')
    If_profile_text_fits = (New-ProfileCondition "@not(greater(length(outputs('Profile_markdown_text')),16384))" @{
        Keep_profile_markdown = (Set-ProfileText "@outputs('Profile_markdown_text')")
    } @{
        Keep_profile_output_limit = (Set-ProfileText 'The escaped profile exceeds the presentation limit. No partial profile was rendered; a human must review the source evidence. This is not a no-match or safety finding.')
    } 'Profile_markdown_text')
}
$withinBounds = "@and(not(greater(length(coalesce($cfg`?['components'],json('[]'))),100))," +
    "not(greater(length(coalesce($native`?['indicators'],json('[]'))),20)))"
$identityExact = "@and(equals(length($records),1),equals(variables('Evidence')?['matchedOnReturnedPage'],1)," +
    "not(empty($record`?['id'])),equals(variables('Detail')?['id'],$record`?['id'])," +
    "or(equals(toLower(trim(coalesce($record`?['displayName'],''))),outputs('Normalize_query'))," +
    "equals(toLower(string(coalesce($record`?['id'],''))),outputs('Normalize_query'))))"
$ready = "@and(empty(variables('LookupError')),equals(variables('Evidence')?['tool'],'ReadRegistryCatalog')," +
    "equals(variables('Evidence')?['collectionState'],'succeeded'),empty(variables('Evidence')?['errors'])," +
    "not(equals(variables('Evidence')?['records'],null)),not(equals(variables('Evidence')?['errors'],null))," +
    "not(equals(variables('Evidence')?['matchedOnReturnedPage'],null))," +
    "not(equals(variables('Evidence')?['operation'],'catalogCandidates')))"
$formatActions = @{
    If_profile_registry_ready = (New-ProfileCondition $ready @{
        If_profile_page_complete = (New-ProfileCondition "@equals(coalesce(variables('Evidence')?['sourcePageHasContinuation'],true),false)" @{
            If_profile_no_match = (New-ProfileCondition "@and(equals(length($records),0),equals(variables('Evidence')?['matchedOnReturnedPage'],0))" @{
                Keep_profile_no_match = (Set-ProfileText 'No match in the returned Registry results. Unknown coverage cannot establish absence; no profile or safety conclusion was produced.')
            } @{
                If_profile_identity_exact = (New-ProfileCondition $identityExact @{
                    If_profile_metadata_bounded = (New-ProfileCondition $withinBounds $render @{
                        Keep_profile_metadata_limit = (Set-ProfileText 'Configuration or indicator metadata exceeds its supported bounds. No profile was rendered; a human must review the source contract. This is not a safety finding.')
                    })
                } @{
                    Keep_profile_identity_ambiguous = (Set-ProfileText 'The returned Registry identity is ambiguous, mismatched or not an exact name/ID match. Please provide one exact package ID. No combined or guessed profile was rendered.')
                })
            })
        } @{
            Keep_profile_incomplete_page = (Set-ProfileText 'The returned Registry page is incomplete or its continuation state is unknown. Please provide an exact package ID for source review; no unique profile or absence is established.')
        })
    } @{
        Keep_profile_registry_failure = (Set-ProfileText 'The Registry evidence is failed, partial or malformed. No profile was rendered. Owner, native-source details and protection remain unverified; a human must review the source failure. This is not a no-match or safety finding.')
    })
}
$actions['Format_profile'] = @{ type = 'Scope'; runAfter = $settled; actions = $formatActions }
$actions['Handle_profile_error'] = @{
    type = 'Scope'; runAfter = @{ Format_profile = @('Failed', 'TimedOut') }
    actions = @{ Keep_profile_format_failure = (Set-ProfileText $failure) }
}
$response.inputs.schema.properties['profileMarkdown'] = @{
    title = 'profileMarkdown'; type = 'string'; 'x-ms-content-hint' = 'TEXT'; 'x-ms-dynamically-added' = $true
}
$response.inputs.body['profileMarkdown'] = "@variables('ProfileMarkdown')"
$response.runAfter['Format_profile'] = @('Succeeded', 'Failed', 'TimedOut', 'Skipped')
$response.runAfter['Handle_profile_error'] = @('Succeeded', 'Failed', 'TimedOut', 'Skipped')
if ($response.inputs.body.evidenceJson -cne $originalEvidenceExpression) { throw 'Existing evidenceJson expression changed.' }
$serialized = ConvertTo-ProfileStableObject $flow | ConvertTo-Json -Depth 100
$null = $serialized | ConvertFrom-Json -AsHashtable
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ine $sourceHash) { throw 'Source changed during staging. No file was written.' }
$stream = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
try { $data = [Text.UTF8Encoding]::new($false).GetBytes($serialized + "`n"); $stream.Write($data, 0, $data.Length) }
finally { $stream.Dispose() }
[pscustomobject]@{
    operation = 'local_additive_profile_markdown_staging_only'
    cloud_write = $false
    source_sha256 = $sourceHash
    source_canonical_envelope_sha256 = '7f0d80fd8de98a1945cf0888836143d6463d96a269a9d6579e04233f9bca04a7'
    source_canonical_definition_sha256 = $sourceDefinitionHash
    output_path = $output
    output_sha256 = (Get-FileHash $output -Algorithm SHA256).Hash.ToLowerInvariant()
    output_canonical_envelope_sha256 = Get-ProfileShapeHash $flow
    output_canonical_definition_sha256 = Get-ProfileShapeHash $flow.properties.definition
    additional_external_reads = 0
    evidence_json_expression_unchanged = $true
    profile_character_limit = 16384
}
