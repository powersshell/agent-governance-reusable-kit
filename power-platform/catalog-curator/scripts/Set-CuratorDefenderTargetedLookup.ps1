#requires -Version 7.0
<#
.SYNOPSIS
Stages the published Defender-enriched Curator flow for a single-agent lookup.
.DESCRIPTION
Local only: no authentication, connector changes, publication or network calls.
Accepts only the canonical December 9 native readback (including api.logicalName).
Preserves the original Registry, configuration, owner and native-indicator paths.

The same connector must independently validate SourceAgentId, use fixed P7D,
summarize the latest row per AgentId before exact source-identity filtering, and
filter before take 2. This script neither implements nor proves that prerequisite.
Two rows are a duplicate sentinel, not inventory. Zero rows mean the exact identity
was not observed within the window, not that it is absent or safe. Native indicator
severity is not overall risk; protection remains not_verified.
An observed native null severity is retained as incomplete evidence, not malformed
or replaced with an inferred severity. Other indicator field types stay strict.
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

function ConvertTo-TargetedStableObject($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in @($Value.Keys | Sort-Object -CaseSensitive)) {
            $result[$key] = ConvertTo-TargetedStableObject $Value[$key]
        }
        return ,$result
    }
    if ($Value -is [array]) {
        return ,@(foreach ($child in $Value) { ,(ConvertTo-TargetedStableObject $child) })
    }
    return ,$Value
}

$flow = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff) | ConvertFrom-Json -AsHashtable
$canonical = ConvertTo-TargetedStableObject $flow | ConvertTo-Json -Depth 100 -Compress
$shapeHash = [Convert]::ToHexString(
    [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($canonical))).ToLowerInvariant()
# Pins all identity/organization/manifest gates, the original fixed query/read,
# connection references, tool I/O and every other action before any mutation.
if ($shapeHash -cne 'a53468b2f1380b7b575b2ec3636286b3e5dbefaa76020e472d612924fde07665') {
    throw ("Unexpected approved December 9 published Defender-enriched flow shape. Observed shape SHA-256: $shapeHash. No file was written.")
}

function New-TargetedCompose($Inputs, $RunAfter = @{}) {
    return @{
        type = 'Compose'; inputs = $Inputs; runAfter = $RunAfter
        runtimeConfiguration = @{ secureData = @{ properties = @('inputs') } }
    }
}

function New-TargetedErrorActions([string]$Name, [string]$Code) {
    $build = 'Build_' + $Name
    $keep = 'Keep_' + $Name
    $result = [ordered]@{}
    $result[$build] = New-TargetedCompose (
        "@setProperty(variables('DefenderEvidence'),'errors',json('[{`"code`":`"$Code`"}]'))")
    $result[$keep] = @{
        type = 'SetVariable'; runAfter = @{ $build = @('Succeeded') }
        inputs = @{ name = 'DefenderEvidence'; value = "@outputs('$build')" }
    }
    return $result
}

$actions = $flow.properties.definition.actions
$gate = $actions.Enrich_defender.actions.If_defender_eligible
$read = $gate.actions
$cfg = "variables('ConfigurationEvidence')"
$environment = "toLower(string(coalesce($cfg`?['source']?['environmentId'],'')))"
$bot = "toLower(string(coalesce($cfg`?['binding']?['botid'],'')))"
$environmentId = 'e0e0e0e0-0000-4000-8000-000000000003'

# The established provenance and manifest gates remain required. UUID text casing
# does not change the verified environment identity.
$gate.expression = $gate.expression.Replace(
    "equals($cfg`?['source']?['environmentId'],'$environmentId')",
    "equals($environment,'$environmentId')")
$residue = $bot
foreach ($character in '0123456789abcdef-'.ToCharArray()) {
    $residue = "replace($residue,'$character','')"
}
$checks = @(
    "equals($environment,'$environmentId')"
    "equals(length($bot),36)"
    "empty($residue)"
    "equals(length(split($bot,'-')),5)"
    "not(equals($bot,'00000000-0000-0000-0000-000000000000'))"
)
foreach ($position in @(8, 13, 18, 23)) {
    # Padding avoids substring failures even when WDL eagerly evaluates and().
    $checks += "equals(substring(concat($bot,'000000000000000000000000000000000000'),$position,1),'-')"
}
$gate.actions = @{
    If_valid_defender_source_identity = @{
        type = 'If'; expression = '@and(' + ($checks -join ',') + ')'; runAfter = @{}
        actions = $read
        else = @{ actions = (New-TargetedErrorActions 'defender_identity_error' 'InvalidDefenderSourceAgentId') }
    }
}
$read.Defender_source_agent_id.inputs = "@concat($environment,'_',$bot)"
$read.Read_defender_configuration.inputs.host.operationId = 'ReadDefenderAgent'
$read.Read_defender_configuration.inputs.parameters = @{
    'body/SourceAgentId' = "@outputs('Defender_source_agent_id')"
}

$limitations = @(
    'Single-agent lookup only; inventory is not collected and tenant inventory completeness is not established.'
    'Seven-day window: zero rows mean the exact identity was not observed within the window, not absent or safe; empty indicators do not establish absence of risk.'
    'Connector prerequisite: latest row per AgentId within P7D, then server-side exact SourceAgentId filter before the result cap of 2; no display-name matching or broad fallback.'
    'At most 2 returned/processed source rows (duplicate sentinel) and 20 native indicators; multiple or foreign rows are rejected, with no pagination, retries or arbitrary hunting query.'
    'Native per-indicator severity is not an overall risk level; protection and effective runtime permissions remain unverified.'
    'The independently admin-verified environment mapping is dated provenance, not a new runtime tenant claim.'
)
$default = ($actions.Initialize_lookup.inputs.variables | Where-Object name -eq 'DefenderEvidence').value
$default.limitations = $limitations
$default.source.scope = 'single_agent'
$default.source.inventoryCompleteness = 'not_collected'
$default.source.inventoryCollected = $false
$default.source.processedRowLimit = 2
$default.source.returnedRowLimit = 2
$default.source.identityFilter = 'server-side exact SourceAgentId before result cap'
$default.source.requestedSourceAgentId = $null

$summary = $read.Defender_source_projection.inputs
$summary.scope = 'single_agent'
$summary.inventoryCompleteness = 'not_collected'
$summary.inventoryCollected = $false
$summary.identityFilter = 'server-side exact SourceAgentId before result cap'
$summary.requestedSourceAgentId = "@outputs('Defender_source_agent_id')"
$summary.returnedRowLimit = 2
$summary.processedRowLimit = 2
$summary.processedRows = "@length(take(body('Validate_defender_response')?['results'],2))"
$summary.sourceTruncated = "@greater(length(body('Validate_defender_response')?['results']),1)"

$read.Filter_exact_defender_match.inputs.from = "@take(body('Validate_defender_response')?['results'],2)"
$read.Filter_exact_defender_match.inputs.where = "@equals(toLower(string(coalesce(item()?['SourceAgentId'],''))),outputs('Defender_source_agent_id'))"
$rows = "length(body('Validate_defender_response')?['results'])"
$matches = "length(body('Filter_exact_defender_match'))"
# Never accept a matching row after silently discarding foreign rows or overflow.
$unique = $read.If_unique_defender_source_match
$unique.expression = "@and(equals($rows,1),equals($matches,1))"
$unique.actions.Defender_identity_projection.inputs.basis =
    'Exact canonical composite SourceAgentId; exactly one returned row and one independent identity match; source cap 2'
$unique.else.actions.Build_defender_match_error.inputs =
    "@setProperty(variables('DefenderEvidence'),'errors'," +
    "if(greater($rows,2),json('[{`"code`":`"DefenderSourceRowLimitExceeded`"}]')," +
    "if(not(equals($matches,$rows)),json('[{`"code`":`"DefenderForeignSourceRows`"}]')," +
    "if(equals($rows,0),json('[{`"code`":`"DefenderExactMatchNotObservedWithinWindow`"}]')," +
    "json('[{`"code`":`"DefenderExactMatchAmbiguous`"}]')))))"

# The December 9 native connection-count indicator has an explicit null severity.
# The existing projection preserves null and marks fieldsMissing without scoring.
$indicatorParser = $unique.actions.For_each_defender_indicator.actions.Parse_one_defender_indicator.actions.Parse_defender_indicator
$indicatorParser.inputs.schema.properties.severity.type = @('string', 'null')

$read.Handle_defender_read_failure = @{
    type = 'Scope'; runAfter = @{ Read_defender_configuration = @('Failed', 'TimedOut') }
    actions = (New-TargetedErrorActions 'defender_read_failure' 'DefenderReadFailed')
}
$read.Handle_defender_malformed_response = @{
    type = 'Scope'; runAfter = @{ Validate_defender_response = @('Failed', 'TimedOut') }
    actions = (New-TargetedErrorActions 'defender_malformed_response' 'DefenderResponseMalformed')
}

$serialized = ConvertTo-TargetedStableObject $flow | ConvertTo-Json -Depth 100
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
    operation = 'local_defender_targeted_lookup_staging_only'; cloud_write = $false
    source_path = $source; source_sha256 = $sourceHash; canonical_source_sha256 = $shapeHash
    output_path = $output
    output_sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
    scope = 'single_agent'; inventory_collected = $false
    maximum_external_calls_per_lookup = 1; connector_timeout_seconds = 8
    source_row_limit = 2; indicator_limit = 20; window = 'P7D'
    native_prerequisite = 'Coordinator: tenant-verified same-connector SourceAgentId-only operation, fixed P7D/latest association/filter-before-cap contract, publication, readback and native runtime proof. Local staging proves none of these.'
}
