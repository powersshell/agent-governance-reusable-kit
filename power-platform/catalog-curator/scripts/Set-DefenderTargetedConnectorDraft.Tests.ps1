BeforeAll {
    $script:transform = Join-Path $PSScriptRoot 'Set-DefenderTargetedConnectorDraft.ps1'
    $code = Get-Content (Join-Path $PSScriptRoot '..\drafts\defender-targeted-read.csx') -Raw
    if (-not ('Script' -as [type])) {
        $support = @'
using System;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Newtonsoft.Json.Linq;
public abstract class ScriptBase {
    public TestScriptContext Context { get; set; }
    public CancellationToken CancellationToken { get { return CancellationToken.None; } }
    public static StringContent CreateJsonContent(string json) {
        return new StringContent(json, Encoding.UTF8, "application/json");
    }
    public abstract Task<HttpResponseMessage> ExecuteAsync();
}
public class TestScriptContext {
    public string OperationId { get; set; }
    public HttpRequestMessage Request { get; set; }
    public int Calls { get; private set; }
    public HttpResponseMessage Result { get; set; }
    public Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) {
        Calls++;
        return Task.FromResult(Result);
    }
}
'@
        $refs = @(Get-ChildItem (Join-Path $PSHOME 'ref') -Filter '*.dll' | ForEach-Object FullName)
        $refs += [Newtonsoft.Json.Linq.JObject].Assembly.Location
        Add-Type -TypeDefinition ($support + "`n" + $code) -ReferencedAssemblies $refs -CompilerOptions '/nowarn:1701' -ErrorAction Stop
    }
    function Invoke-TestDefenderRequest {
        param(
            [string]$Body,
            [string]$Operation = 'ReadDefenderAgent',
            [string]$Url = 'https://graph.microsoft.com/capstone/defender/agent',
            [int]$BackendStatus = 200
        )
        $context = [TestScriptContext]::new()
        $context.OperationId = $Operation
        $context.Request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Post, $Url)
        $context.Request.Content = [ScriptBase]::CreateJsonContent($Body)
        $context.Result = [Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]$BackendStatus)
        $context.Result.Content = [ScriptBase]::CreateJsonContent('{"results":[]}')
        $instance = [Script]::new()
        $instance.Context = $context
        $result = $instance.ExecuteAsync().GetAwaiter().GetResult()
        [pscustomobject]@{
            Context = $context; Response = $result
            Body = $(if ($context.Calls -gt 0) { $context.Request.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json })
            Error = ($result.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json)
        }
    }
    $script:identity = 'e0e0e0e0-0000-4000-8000-000000000003_f1f1f1f1-0000-4000-8000-000000000006'
}

Describe 'Targeted connector offline migration' {
    BeforeEach {
        $inventory = "AgentsInfo | where Timestamp > ago(7d) | summarize arg_max(Timestamp, *) by AgentId | where LifecycleStatus != 'Deleted' | project Timestamp, AgentId, AgentName=Name, Platform, SourceAgentId, EntraAgentId=EntraAgentID, PublishedStatus, LifecycleStatus, Availability, ToolsAuthenticationType, Permissions, DeclaredTools, DeclaredDataSources, Guardrails, RiskIndicators | take 201"
        $swagger = @{
            swagger = '2.0'; info = @{ title = 'Existing'; version = '1.0'; description = 'Existing description' }
            host = 'graph.microsoft.com'; basePath = '/'; schemes = @('https')
            paths = @{ '/v1.0/security/runHuntingQuery' = @{ post = @{
                operationId = 'ReadDefenderConfiguration'
                parameters = @(@{ name = 'body'; in = 'body'; required = $true; schema = @{
                    properties = @{ Query = @{ type = 'string'; default = $inventory; enum = @($inventory) } }
                } })
                responses = @{ '200' = @{ description = 'Existing response'; schema = @{ type = 'object' } } }
            } } }
        }
        $snapshot = @{
            name = 'new_capstone-20defender-20read'; connectorid = 'e0e0e0e0-0000-4000-8000-000000000027'
            openapidefinition = ($swagger | ConvertTo-Json -Depth 30 -Compress)
            connectionparameters = '{"token":{"oAuthSettings":{"customParameters":{"TenantId":{"value":"e0e0e0e0-0000-4000-8000-000000000001"}}}}}'
            policytemplateinstances = '[]'; scriptoperations = $null; customcodeblobcontent = $null
        }
        $caseDirectory = New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
        $source = Join-Path $caseDirectory.FullName 'connector.json'
        $output = Join-Path $caseDirectory.FullName 'draft.json'
        $snapshot | ConvertTo-Json -Depth 40 | Set-Content $source -Encoding utf8
        $hash = (Get-FileHash $source).Hash
    }
    It 'adds only the strict identity operation and leaves the original inventory operation intact' {
        & $transform -SourcePath $source -OutputPath $output -ExpectedSourceSha256 $hash | Out-Null
        $draft = Get-Content $output -Raw | ConvertFrom-Json
        $actual = $draft.openapidefinition | ConvertFrom-Json
        ($actual.paths.'/v1.0/security/runHuntingQuery' | ConvertTo-Json -Depth 30 -Compress) |
            Should -BeExactly (($snapshot.openapidefinition | ConvertFrom-Json).paths.'/v1.0/security/runHuntingQuery' | ConvertTo-Json -Depth 30 -Compress)
        $schema = $actual.paths.'/capstone/defender/agent'.post.parameters[0].schema
        @($schema.properties.PSObject.Properties.Name) | Should -HaveCount 1
        $schema.properties.SourceAgentId.type | Should -BeExactly 'string'
        $schema.additionalProperties | Should -BeFalse
        @($draft.scriptoperations | ConvertFrom-Json) | Should -Be @('ReadDefenderAgent')
        (Get-FileHash $source).Hash | Should -BeExactly $hash
    }
    It 'rejects stale input before creating a draft' {
        { & $transform -SourcePath $source -OutputPath $output -ExpectedSourceSha256 ('0' * 64) } | Should -Throw '*hash mismatch*'
        Test-Path $output | Should -BeFalse
    }
    It 'does not overwrite an existing output' {
        'preserve' | Set-Content $output
        { & $transform -SourcePath $source -OutputPath $output -ExpectedSourceSha256 $hash } | Should -Throw '*must not be overwritten*'
        (Get-Content $output -Raw).Trim() | Should -BeExactly 'preserve'
    }
    It 'refuses a connector that already has custom code' {
        $snapshot.customcodeblobcontent = 'existing code'
        $snapshot | ConvertTo-Json -Depth 40 | Set-Content $source -Encoding utf8
        { & $transform -SourcePath $source -OutputPath $output -ExpectedSourceSha256 (Get-FileHash $source).Hash } | Should -Throw '*existing request customization*'
        Test-Path $output | Should -BeFalse
    }
}

Describe 'Targeted Defender connector runtime script' {
    It 'constructs only fixed KQL for the canonical identity before the sentinel and preserves latest-association semantics' {
        $result = Invoke-TestDefenderRequest -Body (@{ SourceAgentId = $identity.ToUpperInvariant() } | ConvertTo-Json)
        $result.Context.Calls | Should -Be 1
        $result.Context.Request.RequestUri.AbsoluteUri | Should -BeExactly 'https://graph.microsoft.com/v1.0/security/runHuntingQuery'
        $result.Body.Timespan | Should -BeExactly 'P7D'
        $result.Body.PSObject.Properties.Name | Should -HaveCount 2
        $query = $result.Body.Query
        $filter = "where SourceAgentId =~ '$identity'"
        $query.Contains($filter) | Should -BeTrue
        $query.IndexOf('arg_max(') | Should -BeLessThan $query.IndexOf($filter)
        $query.IndexOf($filter) | Should -BeLessThan $query.IndexOf('| take 2')
        $query | Should -Not -Match 'take 201|union|join'
    }
    It 'rejects malformed, foreign, empty, raw-query and injection input without forwarding: <Name>' -ForEach @(
        @{ Name = 'malformed JSON'; Body = '{' }
        @{ Name = 'missing identity'; Body = '{}' }
        @{ Name = 'numeric identity'; Body = '{"SourceAgentId":123}' }
        @{ Name = 'foreign environment'; Body = '{"SourceAgentId":"11111111-1111-1111-1111-111111111111_f1f1f1f1-0000-4000-8000-000000000006"}' }
        @{ Name = 'zero bot'; Body = '{"SourceAgentId":"e0e0e0e0-0000-4000-8000-000000000003_00000000-0000-0000-0000-000000000000"}' }
        @{ Name = 'raw query override'; Body = '{"SourceAgentId":"e0e0e0e0-0000-4000-8000-000000000003_f1f1f1f1-0000-4000-8000-000000000006","Query":"AgentsInfo | take 201"}' }
        @{ Name = 'timespan override'; Body = '{"SourceAgentId":"e0e0e0e0-0000-4000-8000-000000000003_f1f1f1f1-0000-4000-8000-000000000006","Timespan":"P90D"}' }
        @{ Name = 'injected predicate'; Body = '{"SourceAgentId":"e0e0e0e0-0000-4000-8000-000000000003_'' or true | take 201 //"}' }
    ) {
        $result = Invoke-TestDefenderRequest -Body $Body
        [int]$result.Response.StatusCode | Should -Be 400
        $result.Context.Calls | Should -Be 0
        $result.Error.error.code | Should -Not -BeNullOrEmpty
    }
    It 'does not forward unexpected routes or inventory operations: <Name>' -ForEach @(
        @{ Name = 'another host'; Url = 'https://example.invalid/capstone/defender/agent'; Operation = 'ReadDefenderAgent' }
        @{ Name = 'another endpoint'; Url = 'https://graph.microsoft.com/v1.0/users'; Operation = 'ReadDefenderAgent' }
        @{ Name = 'query override'; Url = 'https://graph.microsoft.com/capstone/defender/agent?Query=anything'; Operation = 'ReadDefenderAgent' }
        @{ Name = 'inventory'; Url = 'https://graph.microsoft.com/capstone/defender/agent'; Operation = 'ReadDefenderConfiguration' }
    ) {
        $result = Invoke-TestDefenderRequest -Body (@{ SourceAgentId = $identity } | ConvertTo-Json) -Url $Url -Operation $Operation
        $result.Context.Calls | Should -Be 0
        [int]$result.Response.StatusCode | Should -Be 400
    }
    It 'supports the documented regional operation encoding and propagates a real backend failure without masking it' {
        $result = Invoke-TestDefenderRequest -Body (@{ SourceAgentId = $identity } | ConvertTo-Json) -Operation 'UmVhZERlZmVuZGVyQWdlbnQ=' -BackendStatus 503
        $result.Context.Calls | Should -Be 1
        [int]$result.Response.StatusCode | Should -Be 503
    }
}
