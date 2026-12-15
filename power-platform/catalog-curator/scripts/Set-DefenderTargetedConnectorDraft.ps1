#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$ExpectedSourceSha256
)
$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $SourcePath).ProviderPath
$output = [IO.Path]::GetFullPath($OutputPath)
if ($source -ieq $output -or (Test-Path -LiteralPath $output)) {
    throw 'Use a new output file; the source and existing files must not be overwritten.'
}
$hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
if ($hash -ine $ExpectedSourceSha256) { throw 'Connector source hash mismatch.' }
$connector = Get-Content -LiteralPath $source -Raw | ConvertFrom-Json -AsHashtable
if ($connector.name -cne 'new_capstone-20defender-20read' -or
    $connector.connectorid -cne 'e0e0e0e0-0000-4000-8000-000000000027' -or
    -not [string]::IsNullOrWhiteSpace($connector.customcodeblobcontent) -or
    -not [string]::IsNullOrWhiteSpace($connector.scriptoperations) -or
    @($connector.policytemplateinstances | ConvertFrom-Json).Count -ne 0) {
    throw 'Unexpected connector identity or existing request customization.'
}
$connection = $connector.connectionparameters | ConvertFrom-Json -AsHashtable
if ($connection.token.oAuthSettings.customParameters.TenantId.value -cne 'e0e0e0e0-0000-4000-8000-000000000001') {
    throw 'Connector OAuth tenant mismatch.'
}
$swagger = $connector.openapidefinition | ConvertFrom-Json -AsHashtable
$original = $swagger.paths['/v1.0/security/runHuntingQuery'].post
$inventory = "AgentsInfo | where Timestamp > ago(7d) | summarize arg_max(Timestamp, *) by AgentId | where LifecycleStatus != 'Deleted' | project Timestamp, AgentId, AgentName=Name, Platform, SourceAgentId, EntraAgentId=EntraAgentID, PublishedStatus, LifecycleStatus, Availability, ToolsAuthenticationType, Permissions, DeclaredTools, DeclaredDataSources, Guardrails, RiskIndicators | take 201"
if ($swagger.host -cne 'graph.microsoft.com' -or $swagger.basePath -cne '/' -or
    @($swagger.schemes).Count -ne 1 -or $swagger.schemes[0] -cne 'https' -or
    $swagger.paths.Count -ne 1 -or $original.operationId -cne 'ReadDefenderConfiguration' -or
    $original.parameters[0].schema.properties.Query.default -cne $inventory -or
    @($original.parameters[0].schema.properties.Query.enum).Count -ne 1 -or
    $original.parameters[0].schema.properties.Query.enum[0] -cne $inventory) {
    throw 'Expected fixed inventory operation was not found. No draft written.'
}
$swagger.paths['/capstone/defender/agent'] = @{
    post = @{
        operationId = 'ReadDefenderAgent'
        summary = 'Read Defender evidence for one verified agent identity'
        description = 'Read-only, seven-day exact source-identity lookup. Server constructs fixed KQL, filters before the two-row ambiguity sentinel, and returns native indicators. Zero rows is not a clean assessment. Inventory uses the separate unchanged operation.'
        parameters = @(@{
            name = 'body'; in = 'body'; required = $true
            schema = @{
                type = 'object'; additionalProperties = $false; required = @('SourceAgentId')
                properties = @{
                    SourceAgentId = @{
                        type = 'string'; minLength = 73; maxLength = 73
                        pattern = '^e0e0e0e0-0000-4000-8000-000000000003_[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
                        description = 'Verified project environment GUID followed by underscore and bound bot GUID; never a name or raw query.'
                    }
                }
            }
        })
        responses = $original.responses
    }
}
$swagger.info.description = 'Read-only Defender agent evidence. Separate bounded inventory and validated exact-source lookup; native indicators do not establish overall risk, protection or complete coverage.'
$codePath = Join-Path $PSScriptRoot '..\drafts\defender-targeted-read.csx'
$code = Get-Content -LiteralPath $codePath -Raw
if ([Text.Encoding]::UTF8.GetByteCount($code) -gt 1MB) { throw 'Connector script exceeds the native size limit.' }
$draft = @{
    openapidefinition = ($swagger | ConvertTo-Json -Depth 50 -Compress)
    customcodeblobcontent = $code
    scriptoperations = '["ReadDefenderAgent"]'
}
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ine $hash) { throw 'Connector source changed while staging.' }
$stream = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
try {
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($draft | ConvertTo-Json -Depth 60) + "`n")
    $stream.Write($bytes, 0, $bytes.Length)
}
finally { $stream.Dispose() }
[pscustomobject]@{
    operation = 'local_targeted_connector_staging_only'; cloud_write = $false
    source_sha256 = $hash.ToLowerInvariant()
    output_sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
    output_path = $output; existing_inventory_operation_preserved = $true
    native_prerequisite = 'Native provider deployment, preserved bindings, custom-code compilation/readback and actual connector-backed runtime proof.'
}
