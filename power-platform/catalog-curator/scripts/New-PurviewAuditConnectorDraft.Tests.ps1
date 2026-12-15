BeforeAll {
    $script:builder = Join-Path $PSScriptRoot 'New-PurviewAuditConnectorDraft.ps1'
    $code = Get-Content (Join-Path $PSScriptRoot '..\drafts\purview-agent-audit-read.csx') -Raw
    if (-not ('PurviewAuditScript' -as [type])) {
        $support = @'
using System;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Collections.Generic;
using Newtonsoft.Json.Linq;
public abstract class PurviewAuditTestBase {
    public PurviewAuditTestContext Context { get; set; }
    public CancellationToken CancellationToken { get { return CancellationToken.None; } }
    public static StringContent CreateJsonContent(string json) { return new StringContent(json, Encoding.UTF8, "application/json"); }
    public abstract Task<HttpResponseMessage> ExecuteAsync();
}
public class PurviewAuditTestContext {
    public string OperationId { get; set; }
    public HttpRequestMessage Request { get; set; }
    public List<string> Routes = new List<string>();
    public List<string> Bodies = new List<string>();
    public Queue<HttpResponseMessage> Results = new Queue<HttpResponseMessage>();
    public HashSet<HttpRequestMessage> Sent = new HashSet<HttpRequestMessage>();
    public async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) {
        if (!Sent.Add(request)) throw new InvalidOperationException("Request message reused");
        Routes.Add(request.Method + " " + request.RequestUri.AbsoluteUri);
        Bodies.Add(request.Content == null ? null : await request.Content.ReadAsStringAsync());
        if (Results.Count == 0) throw new InvalidOperationException("Unexpected outbound call");
        return Results.Dequeue();
    }
}
'@
        $refs = @(Get-ChildItem (Join-Path $PSHOME 'ref') -Filter '*.dll' | ForEach-Object FullName)
        $refs += [Newtonsoft.Json.Linq.JObject].Assembly.Location
        $testCode = $code.Replace('public class Script : ScriptBase', 'public class PurviewAuditScript : PurviewAuditTestBase')
        Add-Type -TypeDefinition ($support + "`n" + $testCode) -ReferencedAssemblies $refs -CompilerOptions '/nowarn:1701' -ErrorAction Stop
    }
    $script:environment = 'e0e0e0e0-0000-4000-8000-000000000003'
    $script:bot = 'f1f1f1f1-0000-4000-8000-000000000006'
    $script:query = 'f1f1f1f1-0000-4000-8000-000000000007'
    function New-Job {
        @{
            id = $query; displayName = "CapstonePurview-v1_$($environment)_$bot"
            status = 'succeeded'; keywordFilter = $bot
            operationFilters = @('CopilotInteraction', 'ConnectedAIAppInteraction')
            filterStartDateTime = [DateTimeOffset]::UtcNow.AddDays(-1).ToString('o')
            filterEndDateTime = [DateTimeOffset]::UtcNow.AddMinutes(-1).ToString('o')
        }
    }
    function New-Record {
        @{
            organizationId = 'e0e0e0e0-0000-4000-8000-000000000001'
            operation = 'CopilotInteraction'
            createdDateTime = [DateTimeOffset]::UtcNow.AddHours(-1).ToString('o')
            auditData = @{
                AgentId = "CopilotStudio.CustomEngine.$bot"
                UserId = 'DO-NOT-RETURN'; Prompt = 'DO-NOT-RETURN'
                AccessedResources = @(@{
                    sensitivityLabelId = $query; action = 'Read'; status = 'Success'
                    resourceURL = 'https://DO-NOT-RETURN'; name = 'DO-NOT-RETURN'
                })
                PolicyDetails = @(@{ PolicyId = $query; PolicyName = 'DO-NOT-RETURN' })
            }
            userPrincipalName = 'DO-NOT-RETURN'; ipAddress = 'DO-NOT-RETURN'
        }
    }
    function Invoke-AuditFixture {
        param(
            [hashtable]$Body = @{ environmentId = $environment; botId = $bot; queryId = $query },
            [string]$Text,
            [string]$Operation = 'ReadAgentAuditQuery',
            [string]$Url,
            [string]$Method = 'POST',
            [object[]]$Replies = @((New-Job), @{ value = @((New-Record)) }),
            [int[]]$StatusCodes = @(200, 200)
        )
        if (-not $Url) {
            $Url = 'https://graph.microsoft.com/capstone/purview/' + $(if ($Operation -eq 'StartAgentAuditQuery') { 'start' }
                elseif ($Operation -in @('ReadLatestAgentAuditQuery', 'UmVhZExhdGVzdEFnZW50QXVkaXRRdWVyeQ==')) { 'latest' }
                else { 'read' })
        }
        $ctx = [PurviewAuditTestContext]::new()
        $ctx.OperationId = $Operation
        $ctx.Request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::new($Method), $Url)
        if (-not $PSBoundParameters.ContainsKey('Text')) { $Text = $Body | ConvertTo-Json -Depth 20 -Compress }
        $ctx.Request.Content = [PurviewAuditTestBase]::CreateJsonContent($Text)
        for ($i = 0; $i -lt $Replies.Count; $i++) {
            $response = [Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]$StatusCodes[$i])
            $json = if ($Replies[$i] -is [string]) { $Replies[$i] } else { $Replies[$i] | ConvertTo-Json -Depth 30 -Compress }
            $response.Content = [PurviewAuditTestBase]::CreateJsonContent($json)
            $ctx.Results.Enqueue($response)
        }
        $script = [PurviewAuditScript]::new()
        $script.Context = $ctx
        $response = $script.ExecuteAsync().GetAwaiter().GetResult()
        $json = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        [pscustomobject]@{ Context = $ctx; StatusCode = [int]$response.StatusCode; Json = $json; Result = ($json | ConvertFrom-Json -AsHashtable) }
    }
}

Describe 'Purview standalone connector draft' {
    It 'copies no source secrets, IDs, Defender operations or OAuth scopes and never overwrites source/output' {
        $source = Join-Path $TestDrive 'existing.json'
        $output = Join-Path $TestDrive 'draft.json'
        @{
            openapidefinition = '{"paths":{"/defender":{"operationId":"ReadDefenderConfiguration"}}}'
            connectorid = 'DO-NOT-RETURN'; connectionparameters = '{"clientSecret":"DO-NOT-RETURN","scopes":["ThreatHunting.Read.All"]}'
            customcodeblobcontent = 'DO-NOT-RETURN'
        } | ConvertTo-Json | Set-Content $source
        $hash = (Get-FileHash $source).Hash
        { & $builder -SourcePath $source -OutputPath $output -ExpectedSourceSha256 ('0' * 64) } | Should -Throw '*hash mismatch*'
        Test-Path $output | Should -BeFalse
        & $builder -SourcePath $source -OutputPath $output -ExpectedSourceSha256 $hash | Out-Null
        $raw = Get-Content $output -Raw
        $raw | Should -Not -Match 'DO-NOT-RETURN|ThreatHunting|ReadDefender|connectorid|clientSecret'
        $draft = $raw | ConvertFrom-Json -AsHashtable
        $swagger = $draft.openapidefinition | ConvertFrom-Json -AsHashtable
        $swagger.info.title | Should -BeExactly 'Capstone Purview Read'
        $swagger.host | Should -BeExactly 'graph.microsoft.com'
        @($swagger.paths.Keys).Count | Should -Be 3
        @($swagger.securityDefinitions.oauth2.scopes.Keys) | Should -Be @('https://graph.microsoft.com/AuditLogsQuery.Read.All')
        $swagger.securityDefinitions.oauth2.authorizationUrl | Should -Match $([regex]::Escape('e0e0e0e0-0000-4000-8000-000000000001'))
        $swagger.paths.'/capstone/purview/read'.post.parameters[0].schema.additionalProperties | Should -BeFalse
        $latestSchema = $swagger.paths.'/capstone/purview/latest'.post.parameters[0].schema
        $latestSchema.properties.Keys.Count | Should -Be 2
        $latestSchema.required | Should -Be @('environmentId', 'botId')
        $latestSchema.additionalProperties | Should -BeFalse
        @($draft.scriptoperations | ConvertFrom-Json) | Should -Be @('StartAgentAuditQuery', 'ReadAgentAuditQuery', 'ReadLatestAgentAuditQuery')
        $draft.deploymentReady | Should -BeFalse
        (Get-FileHash $source).Hash | Should -BeExactly $hash
        { & $builder -SourcePath $source -OutputPath $output -ExpectedSourceSha256 $hash } | Should -Throw '*new output*'
    }
}

Describe 'Purview adapter bounded requests' {
    It 'constructs only the fixed canonical seven-day query and strips backend creation fields' {
        $r = Invoke-AuditFixture -Operation StartAgentAuditQuery -Body @{ environmentId = $environment.ToUpperInvariant(); botId = $bot.ToUpperInvariant() } -Replies @(@{ id = $query; status = 'running'; secret = 'DO-NOT-RETURN' }) -StatusCodes @(201)
        $r.StatusCode | Should -Be 200
        $r.Context.Routes | Should -Be @('POST https://graph.microsoft.com/v1.0/security/auditLog/queries')
        $sent = $r.Context.Bodies[0] | ConvertFrom-Json -AsHashtable
        $sent.Keys.Count | Should -Be 5
        $sent.displayName | Should -BeExactly "CapstonePurview-v1_$($environment)_$bot"
        $sent.keywordFilter | Should -BeExactly $bot
        $sent.operationFilters | Should -Be @('CopilotInteraction', 'ConnectedAIAppInteraction')
        ([DateTimeOffset]$sent.filterEndDateTime - [DateTimeOffset]$sent.filterStartDateTime).TotalDays | Should -Be 7
        $r.Result.Keys.Count | Should -Be 3
        $r.Json | Should -Not -Match 'DO-NOT-RETURN'
    }
    It 'rejects malformed, duplicate, foreign, zero, oversized or caller-expanded bodies before sending' {
        $valid = @{ environmentId = $environment; botId = $bot; queryId = $query }
        $cases = @('{', '{}', ('x' * 4097), ($valid + @{ query = '*' } | ConvertTo-Json),
            ($valid + @{ startTime = '2020-01-01' } | ConvertTo-Json),
            ('{"environmentId":"' + $environment + '","botId":"' + $bot + '","queryId":"' + $query + '","botId":"' + $bot + '"}'))
        foreach ($field in @('environmentId', 'botId', 'queryId')) {
            foreach ($value in @('00000000-0000-0000-0000-000000000000', " $bot", 4, $null, "$bot' OR true")) {
                $body = $valid.Clone(); $body[$field] = $value
                $cases += $body | ConvertTo-Json -Compress
            }
        }
        $foreign = $valid.Clone(); $foreign.environmentId = $query
        $cases += $foreign | ConvertTo-Json
        foreach ($case in $cases) {
            $r = Invoke-AuditFixture -Text $case
            $r.StatusCode | Should -Be 400
            $r.Context.Routes.Count | Should -Be 0
        }
    }
    It 'accepts only canonical operation IDs or their fixed environment-proven Base64 representations' {
        $r = Invoke-AuditFixture -Operation 'U3RhcnRBZ2VudEF1ZGl0UXVlcnk=' -Url 'https://graph.microsoft.com/capstone/purview/start' -Body @{ environmentId = $environment; botId = $bot } -Replies @(@{ id = $query; status = 'running' }) -StatusCodes @(201)
        $r.StatusCode | Should -Be 200
        $r.Context.Routes.Count | Should -Be 1
        $r = Invoke-AuditFixture -Operation 'UmVhZEFnZW50QXVkaXRRdWVyeQ=='
        $r.StatusCode | Should -Be 200
        $r.Context.Routes.Count | Should -Be 2
        foreach ($alias in @('U3RhcnRBZ2VudEF1ZGl0UXVlcnk', 'UmVhZEFnZW50QXVkaXRRdWVyeQ', 'readagentauditquery',
            ' UmVhZEFnZW50QXVkaXRRdWVyeQ==', 'UmVhZEFnZW50QXVkaXRRdWVyeQ== ')) {
            $r = Invoke-AuditFixture -Operation $alias
            $r.Context.Routes.Count | Should -Be 0
            $r.Result.error.code | Should -BeExactly 'UnsupportedPurviewOperation'
        }
    }
    It 'rejects arbitrary routes, ports, methods, fragments and operations without a backend call' {
        foreach ($url in @('http://graph.microsoft.com/capstone/purview/read',
            'https://example.invalid/capstone/purview/read', 'https://graph.microsoft.com:444/capstone/purview/read',
            'https://graph.microsoft.com/v1.0/users', 'https://graph.microsoft.com/capstone/purview/read?query=x',
            'https://graph.microsoft.com/capstone/purview/read#x', 'https://user@graph.microsoft.com/capstone/purview/read')) {
            $r = Invoke-AuditFixture -Url $url
            $r.Context.Routes.Count | Should -Be 0
        }
        (Invoke-AuditFixture -Method GET).Context.Routes.Count | Should -Be 0
        (Invoke-AuditFixture -Operation ReadDefenderAgent).Context.Routes.Count | Should -Be 0
    }
    It 'validates query ownership, exact scope and UTC window before collecting records' {
        $edits = @(
            @{ displayName = 'different' }, @{ keywordFilter = "$bot OR anything" }, @{ id = $bot },
            @{ operationFilters = @('CopilotInteraction') },
            @{ operationFilters = @('CopilotInteraction', 'CopilotInteraction') },
            @{ operationFilters = @('CopilotInteraction', 'ConnectedAIAppInteraction', 'FileAccessed') },
            @{ filterStartDateTime = [DateTimeOffset]::UtcNow.AddDays(-8).ToString('o') },
            @{ filterEndDateTime = [DateTimeOffset]::UtcNow.AddHours(1).ToString('o') },
            @{ filterStartDateTime = '2026-01-01T10:00:00-07:00' }
        )
        foreach ($edit in $edits) {
            $job = New-Job; foreach ($key in $edit.Keys) { $job[$key] = $edit[$key] }
            $r = Invoke-AuditFixture -Replies @($job)
            $r.Context.Routes.Count | Should -Be 1
            $r.Result.error.code | Should -BeExactly 'PurviewQueryBindingRejected'
        }
    }
    It 'does not collect records for pending or failed jobs and sanitizes denied/absent/backend errors' {
        foreach ($state in @('notStarted', 'running', 'failed', 'cancelled')) {
            $job = New-Job; $job.status = $state
            $r = Invoke-AuditFixture -Replies @($job)
            $r.Context.Routes.Count | Should -Be 1
            $r.Result.status | Should -BeIn @('pending', 'failed')
        }
        foreach ($code in @(401, 403, 404, 429, 500)) {
            $r = Invoke-AuditFixture -Replies @('DO-NOT-RETURN') -StatusCodes @($code)
            $r.StatusCode | Should -Be $code
            $r.Json | Should -Not -Match 'DO-NOT-RETURN'
            $r.Result.status | Should -BeIn @('denied', 'absent', 'failed')
            $r.Result.error.code | Should -Not -BeNullOrEmpty
            $r = Invoke-AuditFixture -Replies @((New-Job), 'DO-NOT-RETURN') -StatusCodes @(200, $code)
            $r.Context.Routes.Count | Should -Be 2
            $r.StatusCode | Should -Be $code
            $r.Json | Should -Not -Match 'DO-NOT-RETURN'
        }
    }
}

Describe 'Purview constrained saved-query snapshot lookup' {
    It 'uses only fixed server OData options and reuses the selected historical job without starting or following anything' {
        $job = New-Job
        $job.id = $bot
        $job.filterStartDateTime = [DateTimeOffset]::UtcNow.AddDays(-15).ToString('o')
        $job.filterEndDateTime = ([DateTimeOffset]$job.filterStartDateTime).AddDays(7).ToString('o')
        $row = New-Record
        $row.createdDateTime = [DateTimeOffset]::UtcNow.AddDays(-9).ToString('o')
        foreach ($operation in @('ReadLatestAgentAuditQuery', 'UmVhZExhdGVzdEFnZW50QXVkaXRRdWVyeQ==')) {
            $r = Invoke-AuditFixture -Operation $operation -Body @{ environmentId = $environment; botId = $bot } -Replies @(
                @{ value = @($job); '@odata.nextLink' = 'https://DO-NOT-RETURN' }, @{ value = @($row) })
            $r.StatusCode | Should -Be 200
            $r.Context.Routes.Count | Should -Be 2
            [Uri]::UnescapeDataString($r.Context.Routes[0]) | Should -BeExactly (
                "GET https://graph.microsoft.com/v1.0/security/auditLog/queries?`$filter=displayName eq 'CapstonePurview-v1_$($environment)_$bot'&`$orderby=filterEndDateTime desc&`$top=1")
            $r.Context.Routes[1] | Should -BeExactly "GET https://graph.microsoft.com/v1.0/security/auditLog/queries/$bot/records?`$top=51"
            @($r.Context.Routes | Where-Object { $_ -notlike 'GET *' }).Count | Should -Be 0
            @($r.Context.Bodies | Where-Object { $null -ne $_ }).Count | Should -Be 0
            $r.Result.queryId | Should -BeExactly $bot
            [DateTimeOffset]$r.Result.source.window.end | Should -Be ([DateTimeOffset]$job.filterEndDateTime)
            $r.Result.source.selection | Should -BeExactly 'exact_name_server_filter_orderby_top_unverified'
            $r.Result.source.snapshotBasis | Should -Match 'historical.*not current protection'
            $r.Json | Should -Not -Match 'DO-NOT-RETURN'
        }
    }
    It 'returns not_collected for no saved query instead of starting one or asserting no events' {
        $r = Invoke-AuditFixture -Operation ReadLatestAgentAuditQuery -Body @{ environmentId = $environment; botId = $bot } -Replies @(@{ value = @() })
        $r.StatusCode | Should -Be 200
        $r.Context.Routes.Count | Should -Be 1
        $r.Context.Routes[0] | Should -BeLike 'GET *'
        $r.Result.status | Should -BeExactly 'not_collected'
        $r.Result.error.code | Should -BeExactly 'PurviewSavedQueryNotFound'
        $r.Result.records.Count | Should -Be 0
        $r.Result.source.window | Should -BeNullOrEmpty
    }
    It 'rejects malformed, off-target or over-limit discovery results without broad fallback or record collection' {
        $jobs = @()
        foreach ($edit in @(@{ id = 'DO-NOT-RETURN' }, @{ displayName = 'DO-NOT-RETURN' },
            @{ keywordFilter = $query }, @{ operationFilters = @('FileAccessed') },
            @{ filterEndDateTime = [DateTimeOffset]::UtcNow.AddHours(1).ToString('o') })) {
            $job = New-Job
            foreach ($key in $edit.Keys) { $job[$key] = $edit[$key] }
            $jobs += @{ value = @($job) }
        }
        $jobs += @(@{}, @{ value = $null }, @{ value = @($null) }, @{ value = @((New-Job), (New-Job)) },
            @{ value = @(); '@odata.nextLink' = 'https://DO-NOT-RETURN' })
        foreach ($envelope in $jobs) {
            $r = Invoke-AuditFixture -Operation ReadLatestAgentAuditQuery -Body @{ environmentId = $environment; botId = $bot } -Replies @($envelope)
            $r.StatusCode | Should -BeIn @(400, 502)
            $r.Context.Routes.Count | Should -Be 1
            $r.Context.Routes[0] | Should -BeLike 'GET *'
            $r.Result.error.code | Should -Not -BeNullOrEmpty
            $r.Json | Should -Not -Match 'DO-NOT-RETURN'
        }
    }
    It 'fails explicitly on rejected OData options without retrying a broad list or creating a search' {
        foreach ($code in @(400, 501)) {
            $r = Invoke-AuditFixture -Operation ReadLatestAgentAuditQuery -Body @{ environmentId = $environment; botId = $bot } -Replies @('DO-NOT-RETURN') -StatusCodes @($code)
            $r.StatusCode | Should -Be $code
            $r.Context.Routes.Count | Should -Be 1
            $r.Result.error.code | Should -BeExactly 'PurviewLatestQueryOptionsRejected'
            $r.Json | Should -Not -Match 'DO-NOT-RETURN'
        }
    }
    It 'preserves saved pending/failed state and authoritative query truncation on the latest path' {
        foreach ($state in @('running', 'failed', 'succeeded')) {
            $job = New-Job; $job.status = $state
            $job.isRecordCountLimitExceeded = $true
            $replies = @(@{ value = @($job) })
            if ($state -eq 'succeeded') { $replies += @{ value = @() } }
            $r = Invoke-AuditFixture -Operation ReadLatestAgentAuditQuery -Body @{ environmentId = $environment; botId = $bot } -Replies $replies
            $expected = if ($state -eq 'running') { 'pending' } elseif ($state -eq 'failed') { 'failed' } else { 'truncated' }
            $r.Result.status | Should -BeExactly $expected
            $r.Result.truncated | Should -BeTrue
            $r.Result.source.isRecordCountLimitExceeded | Should -BeTrue
            $r.Context.Routes.Count | Should -Be $(if ($state -eq 'succeeded') { 2 } else { 1 })
        }
    }
    It 'allows only the two identity fields, fixed route and exact operation identifiers for latest' {
        foreach ($body in @(@{ environmentId = $environment; botId = $bot; queryId = $query },
            @{ environmentId = $environment; botId = $bot; displayName = 'anything' },
            @{ environmentId = $environment; botId = $bot; filter = '*' },
            @{ environmentId = $query; botId = $bot })) {
            $r = Invoke-AuditFixture -Operation ReadLatestAgentAuditQuery -Body $body
            $r.Context.Routes.Count | Should -Be 0
            $r.StatusCode | Should -Be 400
        }
        $r = Invoke-AuditFixture -Operation ReadLatestAgentAuditQuery -Body @{ environmentId = $environment; botId = $bot } -Url 'https://graph.microsoft.com/capstone/purview/start'
        $r.Context.Routes.Count | Should -Be 0
        $r = Invoke-AuditFixture -Operation 'UmVhZExhdGVzdEFnZW50QXVkaXRRdWVyeQ' -Body @{ environmentId = $environment; botId = $bot }
        $r.Context.Routes.Count | Should -Be 0
        $r.Result.error.code | Should -BeExactly 'UnsupportedPurviewOperation'
    }
}

Describe 'Purview metadata projection, candidate binding only' {
    It 'projects a bounded explicit allowlist from object or serialized auditData and either supported AgentId path' {
        foreach ($nested in @($false, $true)) {
            foreach ($serialized in @($false, $true)) {
                $row = New-Record
                if ($nested) {
                    $id = $row.auditData.AgentId; $row.auditData.Remove('AgentId')
                    $row.auditData.CopilotEventData = @{ AgentId = $id }
                }
                if ($serialized) { $row.auditData = $row.auditData | ConvertTo-Json -Depth 10 -Compress }
                $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = @($row) })
                $r.StatusCode | Should -Be 200
                $r.Context.Routes.Count | Should -Be 2
                $r.Context.Routes[1] | Should -BeExactly "GET https://graph.microsoft.com/v1.0/security/auditLog/queries/$query/records?`$top=51"
                $r.Json | Should -Not -Match 'DO-NOT-RETURN|auditData|UserId|userPrincipalName|ipAddress|Prompt|resourceURL|PolicyName|riskScore'
                $r.Result.source.identitySemantics | Should -BeExactly 'candidate_not_native_verified'
                $r.Result.bindingStatus | Should -BeExactly 'candidate_exact_match'
                $r.Result.records[0].resources[0].sensitivityLabelId | Should -BeExactly $query
                $r.Result.records[0].policyIds | Should -Be @($query)
            }
        }
    }
    It 'rejects foreign, contradictory, missing and unsupported identity paths rather than matching names' {
        $rows = @()
        $row = New-Record; $row.auditData.AgentId = "CopilotStudio.CustomEngine.$query"; $rows += $row
        $row = New-Record; $row.auditData.CopilotEventData = @{ AgentId = "CopilotStudio.CustomEngine.$query" }; $rows += $row
        $row = New-Record; $row.auditData.Remove('AgentId'); $row.auditData.AgentName = $bot; $rows += $row
        $row = New-Record; $row.auditData.Other = @{ AgentId = "CopilotStudio.CustomEngine.$bot" }; $rows += $row
        $row = New-Record; $row.AgentId = "CopilotStudio.CustomEngine.$query"; $rows += $row
        $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = $rows })
        $r.Result.status | Should -BeExactly 'unbound'
        $r.Result.unboundCount | Should -Be 5
        $r.Result.records.Count | Should -Be 0
    }
    It 'projects documented capitalized AccessedResources and per-resource policy IDs at either supported container' {
        foreach ($nested in @($false, $true)) {
            $row = New-Record
            $resource = @{
                SensitivityLabelId = $query; Action = 'Read'; Status = 'Success'
                PolicyDetails = @(@{ PolicyId = $query; PolicyName = 'DO-NOT-RETURN'; RuleName = 'DO-NOT-RETURN' })
                Name = 'DO-NOT-RETURN'; ResourceUrl = 'https://DO-NOT-RETURN'; Content = 'DO-NOT-RETURN'
            }
            $row.auditData.AccessedResources = @($resource)
            if ($nested) {
                $row.auditData.Remove('AccessedResources')
                $row.auditData.CopilotEventData = @{ AgentId = $row.auditData.AgentId; AccessedResources = @($resource) }
            }
            $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = @($row) })
            $r.Result.records[0].resources.Count | Should -Be 1
            $projected = $r.Result.records[0].resources[0]
            $projected.sensitivityLabelId | Should -BeExactly $query
            $projected.action | Should -BeExactly 'Read'
            $projected.status | Should -BeExactly 'Success'
            $projected.policyIds | Should -Be @($query)
            $projected.Keys.Count | Should -Be 4
            $r.Json | Should -Not -Match 'DO-NOT-RETURN|PolicyName|RuleName|ResourceUrl|Content'
        }
    }
    It 'fails closed on case-ambiguous whitelisted fields and does not invent a Resources alias' {
        $row = New-Record
        $row.auditData.AccessedResources = @(@{ sensitivityLabelId = $bot })
        # PowerShell hashtables are case-insensitive; preserve the conflicting native JSON keys literally.
        $envelope = '{"value":[' + ($row | ConvertTo-Json -Depth 20 -Compress) + ']}'
        $envelope = $envelope.Replace('"AccessedResources":[{', '"AccessedResources":[{"SensitivityLabelId":"' + $query + '",')
        $r = Invoke-AuditFixture -Replies @((New-Job), $envelope)
        $r.Result.status | Should -BeExactly 'partial'
        $r.Result.records[0].resources.Count | Should -Be 0
        $row = New-Record
        $row.auditData.Resources = $row.auditData.AccessedResources
        $row.auditData.Remove('AccessedResources')
        $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = @($row) })
        $r.Result.records[0].resources.Count | Should -Be 0
    }
    It 'keeps no-events distinct and never follows pagination or projects beyond fifty records' {
        $empty = Invoke-AuditFixture -Replies @((New-Job), @{ value = @() })
        $empty.Result.status | Should -BeExactly 'no_events'
        foreach ($count in @(1, 51)) {
            $rows = @(1..$count | ForEach-Object { New-Record })
            $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = $rows; '@odata.nextLink' = 'https://DO-NOT-RETURN' })
            $r.Result.status | Should -BeExactly 'truncated'
            $r.Result.truncated | Should -BeTrue
            $r.Result.records.Count | Should -Be ([Math]::Min(50, $count))
            $r.Context.Routes.Count | Should -Be 2
            $r.Json | Should -Not -Match 'DO-NOT-RETURN'
        }
    }
    It 'preserves authoritative query truncation even with no events or an under-limit record page' {
        foreach ($count in @(0, 1)) {
            $job = New-Job
            $job.isRecordCountLimitExceeded = $true
            $job.approximateReturnedRecordCount = 0
            $rows = if ($count -eq 0) { @() } else { @((New-Record)) }
            $r = Invoke-AuditFixture -Replies @($job, @{ value = @($rows) })
            $r.StatusCode | Should -Be 200
            $r.Result.queryStatus | Should -BeExactly 'succeeded'
            $r.Result.source.isRecordCountLimitExceeded | Should -BeTrue
            $r.Result.truncated | Should -BeTrue
            $r.Result.status | Should -BeExactly 'truncated'
            $r.Result.records.Count | Should -Be $count
            $r.Context.Routes.Count | Should -Be 2
            if ($count -eq 0) {
                $r.Result.projectionStatus | Should -BeExactly 'empty_page_incomplete'
            }
            $r.Json | Should -Not -Match 'approximateReturnedRecordCount|DO-NOT-RETURN'
        }
    }
    It 'does not use approximate counts to infer truncation or completeness' {
        foreach ($flag in @($null, $false)) {
            $job = New-Job
            if ($null -ne $flag) { $job.isRecordCountLimitExceeded = $flag }
            $job.approximateReturnedRecordCount = 1000000
            $r = Invoke-AuditFixture -Replies @($job, @{ value = @((New-Record)) })
            $r.Result.status | Should -BeExactly 'available'
            $r.Result.truncated | Should -BeFalse
            if ($null -eq $flag) {
                $r.Result.source.isRecordCountLimitExceeded | Should -BeNullOrEmpty
            } else {
                $r.Result.source.isRecordCountLimitExceeded | Should -BeFalse
            }
            $r.Result.source.identitySemantics | Should -BeExactly 'candidate_not_native_verified'
            $r.Json | Should -Not -Match 'approximateReturnedRecordCount|completeInventory|DO-NOT-RETURN'
        }
    }
    It 'rejects malformed native query-limit flags rather than coercing them to complete' {
        foreach ($flag in @('true', 'false', 0, @{ value = $true })) {
            $job = New-Job
            $job.isRecordCountLimitExceeded = $flag
            $r = Invoke-AuditFixture -Replies @($job)
            $r.StatusCode | Should -Be 502
            $r.Result.error.code | Should -BeExactly 'PurviewResponseSchemaUnsupported'
            $r.Context.Routes.Count | Should -Be 1
        }
    }
    It 'omits invalid/free-text resource values, limits resource/policy counts, and marks partial metadata' {
        $row = New-Record
        $row.auditData.AccessedResources = @(1..15 | ForEach-Object { @{ sensitivityLabelId = $query; action = 'DO-NOT-RETURN'; status = 'DO-NOT-RETURN'; extra = 'DO-NOT-RETURN' } })
        $row.auditData.PolicyDetails = @(1..15 | ForEach-Object { @{ PolicyId = $query; name = 'DO-NOT-RETURN' } })
        $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = @($row) })
        $r.Result.status | Should -BeExactly 'partial'
        $r.Result.records[0].resources.Count | Should -Be 10
        $r.Result.records[0].policyIds.Count | Should -Be 10
        $r.Result.records[0].projectionStatus | Should -BeExactly 'partial'
        $r.Json | Should -Not -Match 'DO-NOT-RETURN'
    }
    It 'fails closed on malformed envelopes, duplicates or JSON without exposing the backend body' {
        foreach ($envelope in @('{"value":null}', '{"value":[null]}', '{"value":"DO-NOT-RETURN"}',
            '{"value":[],"value":[]}', '{DO-NOT-RETURN')) {
            $r = Invoke-AuditFixture -Replies @((New-Job), $envelope)
            $r.StatusCode | Should -Be 502
            $r.Result.error.code | Should -BeExactly 'PurviewResponseSchemaUnsupported'
            $r.Json | Should -Not -Match 'DO-NOT-RETURN'
        }
        $row = New-Record; $row.createdDateTime = [DateTimeOffset]::UtcNow.AddDays(-8).ToString('o')
        $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = @($row) })
        $r.Result.error.code | Should -BeExactly 'PurviewRecordWindowRejected'
        $r.Result.ContainsKey('records') | Should -BeFalse
    }
    It 'rejects missing or foreign record organization including the sentinel before exposing evidence' {
        foreach ($organization in @($null, 'DO-NOT-RETURN', $query)) {
            $row = New-Record; $row.organizationId = $organization
            $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = @((New-Record), $row) })
            $r.StatusCode | Should -Be 502
            $r.Result.status | Should -BeExactly 'failed'
            $r.Result.error.code | Should -BeExactly 'PurviewRecordTenantRejected'
            $r.Result.ContainsKey('records') | Should -BeFalse
            $r.Json | Should -Not -Match 'DO-NOT-RETURN'
        }
        $rows = @(1..51 | ForEach-Object { New-Record })
        $rows[50].organizationId = $query
        $r = Invoke-AuditFixture -Replies @((New-Job), @{ value = $rows })
        $r.Result.error.code | Should -BeExactly 'PurviewRecordTenantRejected'
    }
}
