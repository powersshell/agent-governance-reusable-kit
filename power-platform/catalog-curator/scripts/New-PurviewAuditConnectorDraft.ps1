#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$ExpectedSourceSha256
)
$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $SourcePath).ProviderPath
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if ($source -ieq $output -or (Test-Path -LiteralPath $output)) {
    throw 'Use a separate new output file; existing files must not be overwritten.'
}
$hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
if ($hash -ine $ExpectedSourceSha256) { throw 'Connector source hash mismatch.' }
$existing = Get-Content -LiteralPath $source -Raw | ConvertFrom-Json -AsHashtable
if ($existing -isnot [Collections.IDictionary] -or -not $existing.ContainsKey('openapidefinition')) {
    throw 'Expected an existing connector object. No source properties are copied.'
}
$tenant = 'e0e0e0e0-0000-4000-8000-000000000001'
$scope = 'https://graph.microsoft.com/AuditLogsQuery.Read.All'
$paths = [ordered]@{}
foreach ($operation in @('StartAgentAuditQuery', 'ReadAgentAuditQuery', 'ReadLatestAgentAuditQuery')) {
    $read = $operation -eq 'ReadAgentAuditQuery'
    $latest = $operation -eq 'ReadLatestAgentAuditQuery'
    $properties = [ordered]@{
        environmentId = @{ type = 'string'; enum = @('e0e0e0e0-0000-4000-8000-000000000003') }
        botId = @{ type = 'string'; format = 'uuid'; minLength = 36; maxLength = 36; description = 'Exact nonzero bot GUID; no name or query accepted.' }
    }
    $required = @('environmentId', 'botId')
    if ($read) {
        $properties.queryId = @{ type = 'string'; format = 'uuid'; minLength = 36; maxLength = 36 }
        $required += 'queryId'
    }
    $path = if ($read) { '/capstone/purview/read' } elseif ($latest) { '/capstone/purview/latest' } else { '/capstone/purview/start' }
    $paths[$path] = @{
        post = @{
            operationId = $operation
            summary = $(if ($read) { 'Read bounded metadata for one validated audit query' } elseif ($latest) { 'Read one exact-name latest saved query; native OData support unverified' } else { 'Start fixed seven-day audit search for one candidate bot' })
            description = $(if ($latest) {
                    'Read-only saved historical snapshot; never creates a search. Exact server filter/orderby/top support is unverified and must be natively probed; failures never trigger broad listing or fallback. No current protection or safety conclusion.'
                } else { 'Metadata-only Purview audit evidence. Candidate identity semantics require native verification; no safety, protection or risk score is established.' })
            parameters = @(@{
                name = 'body'; in = 'body'; required = $true
                schema = @{ type = 'object'; additionalProperties = $false; required = $required; properties = $properties }
            })
            responses = @{
                '200' = @{ description = 'Sanitized bounded result; inspect status and bindingStatus, never infer safety.'; schema = @{ type = 'object' } }
                default = @{ description = 'Sanitized error code only.'; schema = @{ type = 'object' } }
            }
        }
    }
}
$swagger = [ordered]@{
    swagger = '2.0'; info = @{
        title = 'Capstone Purview Read'; version = '1.0'
        description = 'Three constrained audit-query operations. Latest reads one exact-name saved snapshot using unverified server OData options; no arbitrary query, URI, time window, name, content or inventory operation.'
    }
    host = 'graph.microsoft.com'; basePath = '/'; schemes = @('https')
    consumes = @('application/json'); produces = @('application/json')
    paths = $paths
    securityDefinitions = @{
        oauth2 = @{
            type = 'oauth2'; flow = 'accessCode'
            authorizationUrl = "https://login.microsoftonline.com/$tenant/oauth2/v2.0/authorize"
            tokenUrl = "https://login.microsoftonline.com/$tenant/oauth2/v2.0/token"
            scopes = @{ $scope = 'Read audit-log queries through approved delegated access' }
        }
    }
    security = @(@{ oauth2 = @($scope) })
}
$code = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\drafts\purview-agent-audit-read.csx') -Raw
if ([Text.Encoding]::UTF8.GetByteCount($code) -gt 1MB) { throw 'Connector script exceeds the native limit.' }
$draft = [ordered]@{
    artifactKind = 'standalone_connector_definition_and_parameter_template'
    title = 'Capstone Purview Read'
    openapidefinition = ($swagger | ConvertTo-Json -Depth 40 -Compress)
    customcodeblobcontent = $code
    scriptoperations = '["StartAgentAuditQuery","ReadAgentAuditQuery","ReadLatestAgentAuditQuery"]'
    connectionParameterTemplate = @{
        tenantId = $tenant; identityProvider = 'azureActiveDirectory'
        resourceUri = 'https://graph.microsoft.com'; scopes = @($scope)
        clientId = $null
        credentialProvisioning = 'Parent supplies separately approved cloud-only application credentials through native provider configuration, never this artifact.'
    }
    deploymentReady = $false
    nativePrerequisite = 'Parent composes a NEW connector provider payload, configures approved OAuth, compiles and verifies native schema/identity. Do not PATCH the source connector.'
}
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ine $hash) { throw 'Connector source changed while staging.' }
$stream = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
try {
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($draft | ConvertTo-Json -Depth 50) + "`n")
    $stream.Write($bytes, 0, $bytes.Length)
}
finally { $stream.Dispose() }
[pscustomobject]@{
    operation = 'local_purview_connector_staging_only'; cloud_write = $false
    source_sha256 = $hash.ToLowerInvariant()
    output_sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
    output_path = $output; source_properties_copied = $false; deployment_ready = $false
}
