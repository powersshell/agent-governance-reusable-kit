BeforeAll {
    $script:command = Join-Path $PSScriptRoot 'Set-CuratorDefenderFeed.ps1'
    $script:configurationCommand = Join-Path $PSScriptRoot 'Set-CuratorConfigurationFeed.ps1'
    $script:configurationHash = (Get-FileHash -LiteralPath $configurationCommand).Hash
    $script:work = Join-Path $PSScriptRoot ('.defender-feed-tests-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $work

    # Reuse the existing portable source fixture and non-evaluating WDL test helpers,
    # not its BeforeAll/tests and never an ignored file or a tenant connection.
    $ast = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot 'Set-CuratorConfigurationFeed.Tests.ps1'), [ref]$null, [ref]$null)
    foreach ($name in @('Get-CanonicalObject', 'Get-CanonicalJson', 'Get-AllActions',
            'Read-WdlNode', 'ConvertFrom-Wdl', 'Invoke-WdlNode', 'Invoke-Wdl', 'New-LookupContext')) {
        $node = $ast.Find({
            param($n)
            $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
        }, $true)
        . ([scriptblock]::Create($node.Extent.Text))
    }
    $script:baseWdlNode = (Get-Item Function:\Invoke-WdlNode).ScriptBlock
    function Invoke-WdlNode($Node, $Context) {
        if ($Node.kind -eq 'call' -and $Node.name -eq 'items') {
            return ,$Context.loopIndex
        }
        if ($Node.kind -eq 'call' -and $Node.name -eq 'range') {
            $start = Invoke-WdlNode $Node.arguments[0] $Context
            $count = Invoke-WdlNode $Node.arguments[1] $Context
            return ,@(for ($i = $start; $i -lt $start + $count; $i++) { $i })
        }
        if ($Node.kind -eq 'call' -and $Node.name -eq 'first') {
            $values = Invoke-WdlNode $Node.arguments[0] $Context
            return ,$values[0]
        }
        if ($Node.kind -eq 'call' -and $Node.name -eq 'skip') {
            $values = Invoke-WdlNode $Node.arguments[0] $Context
            $count = Invoke-WdlNode $Node.arguments[1] $Context
            return ,@($values | Select-Object -Skip $count)
        }
        return ,(& $script:baseWdlNode $Node $Context)
    }
    $literal = $ast.Find({
        param($n)
        $n -is [Management.Automation.Language.StringConstantExpressionAst] -and
        $n.Value.StartsWith('{"properties":{"connectionReferences":')
    }, $true).Value
    $originalPath = Join-Path $work 'registry-original.json'
    [IO.File]::WriteAllText($originalPath, $literal)
    $script:source = Join-Path $work 'configuration-source.json'
    $null = & $configurationCommand -SourcePath $originalPath -OutputPath $source
    $script:original = Get-Content -LiteralPath $source -Raw | ConvertFrom-Json -AsHashtable
    $script:output = Join-Path $work 'defender-output.json'
    $script:result = & $command -SourcePath $source -OutputPath $output -ExpectedSourceSha256 (Get-FileHash $source).Hash
    $script:flow = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json -AsHashtable
    $script:actions = $flow.properties.definition.actions
    $script:gate = $actions.Enrich_defender.actions.If_defender_eligible
    $script:read = $gate.actions
    $script:matched = $read.If_unique_defender_source_match.actions
    $script:parse = $matched.For_each_defender_indicator.actions.Parse_one_defender_indicator.actions
    $script:apiName = 'shared_new-5fcapstone-20defender-20read-5fe0e0e0e000000043'
    $script:fixedQuery = "AgentsInfo | where Timestamp > ago(7d) | summarize arg_max(Timestamp, *) by AgentId | where LifecycleStatus != 'Deleted' | project Timestamp, AgentId, AgentName=Name, Platform, SourceAgentId, EntraAgentId=EntraAgentID, PublishedStatus, LifecycleStatus, Availability, ToolsAuthenticationType, Permissions, DeclaredTools, DeclaredDataSources, Guardrails, RiskIndicators | take 201"

    function New-DefenderContext {
        $context = New-LookupContext
        $context.variables.DefenderEvidence = $actions.Initialize_lookup.inputs.variables |
            Where-Object name -eq 'DefenderEvidence' | ForEach-Object value
        $context.variables.DefenderIndicators = @()
        $context.variables.DefenderIndicatorIssues = @()
        $context.variables.ConfigurationEvidence = @{
            status = 'partial'
            source = @{
                environmentId = 'e0e0e0e0-0000-4000-8000-000000000003'
                tenantId = 'e0e0e0e0-0000-4000-8000-000000000001'
                verifiedOrganizationId = 'e0e0e0e0-0000-4000-8000-000000000004'
                mappingProvenance = @{ verifiedAt = '2026-12-09' }
            }
            binding = @{
                botid = 'e0e0e0e0-0000-4000-8000-000000000015'
                registryPackageId = 'package-1'
                manifestId = 'f1f1f1f1-0000-4000-8000-000000000008'
                componentidunique = 'f1f1f1f1-0000-4000-8000-000000000008'
            }
        }
        $context.outputs.Defender_source_agent_id = Invoke-Wdl $read.Defender_source_agent_id.inputs $context
        return $context
    }
    function Get-NormalizedIndicator($Context, $Value) {
        $Context.body.Parse_defender_indicator = $Value
        $projection = [ordered]@{}
        foreach ($entry in $parse.Append_normalized_defender_indicator.inputs.value.GetEnumerator()) {
            $projection[$entry.Key] = Invoke-Wdl $entry.Value $Context
        }
        return $projection
    }
    function Get-NativeRiskProjection($Context) {
        $Context.body.Filter_incomplete_defender_indicators = @(
            $Context.variables.DefenderIndicators | Where-Object { $_.fieldsMissing -or $_.textTruncated })
        $projection = [ordered]@{}
        foreach ($entry in $matched.Defender_native_risk_projection.inputs.GetEnumerator()) {
            $projection[$entry.Key] = Invoke-Wdl $entry.Value $Context
        }
        return $projection
    }
}

AfterAll {
    if ($work -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force }
}

Describe 'Offline Curator Defender feed' {
    It 'preserves Registry/candidate actions and existing tool I/O, error handling and manifest guards' {
        foreach ($name in @('Search_registry', 'Keep_source_error', 'Normalize_query', 'Handle_configuration_error')) {
            Get-CanonicalJson $actions[$name] | Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions[$name])
        }
        Get-CanonicalJson $flow.properties.definition.triggers | Should -BeExactly (Get-CanonicalJson $original.properties.definition.triggers)
        Get-CanonicalJson $actions.Respond_to_the_agent.inputs.schema | Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions.Respond_to_the_agent.inputs.schema)
        $oldGate = $original.properties.definition.actions.Enrich_configuration.actions.If_configuration_eligible
        $newGate = $actions.Enrich_configuration.actions.If_configuration_eligible
        $newGate.expression | Should -BeExactly $oldGate.expression
        $newGate.actions.If_safe_manifest_id.expression | Should -BeExactly $oldGate.actions.If_safe_manifest_id.expression
        $newGate.actions.If_safe_manifest_id.actions.If_expected_configuration_organization.expression |
            Should -BeExactly $oldGate.actions.If_safe_manifest_id.actions.If_expected_configuration_organization.expression
        $originalEnrichment = Get-CanonicalObject $original.properties.definition.actions.Enrich_configuration
        $updatedEnrichment = Get-CanonicalObject $actions.Enrich_configuration
        $oldMetadata = $originalEnrichment.actions.If_configuration_eligible.actions.If_safe_manifest_id.actions.If_expected_configuration_organization.actions.If_unique_manifest_binding.actions.Keep_bot_metadata.inputs
        $newMetadata = $updatedEnrichment.actions.If_configuration_eligible.actions.If_safe_manifest_id.actions.If_expected_configuration_organization.actions.If_unique_manifest_binding.actions.Keep_bot_metadata.inputs
        $newMetadata.value = $oldMetadata.value
        Get-CanonicalJson $updatedEnrichment | Should -BeExactly (Get-CanonicalJson $originalEnrichment)
        foreach ($key in $original.properties.connectionReferences.Keys) {
            Get-CanonicalJson $flow.properties.connectionReferences[$key] |
                Should -BeExactly (Get-CanonicalJson $original.properties.connectionReferences[$key])
        }
        $result.cloud_write | Should -BeFalse
        (Get-FileHash -LiteralPath $configurationCommand).Hash | Should -BeExactly $configurationHash
    }

    It 'rejects stale/altered sources and existing outputs while producing deterministic new files' {
        $second = Join-Path $work 'second-output.json'
        (& $command -SourcePath $source -OutputPath $second).output_sha256 | Should -BeExactly $result.output_sha256
        { & $command -SourcePath $source -OutputPath $source } | Should -Throw '*separate, new file*'
        { & $command -SourcePath $source -OutputPath $output } | Should -Throw '*separate, new file*'
        $refused = Join-Path $work 'refused.json'
        { & $command -SourcePath $source -OutputPath $refused -ExpectedSourceSha256 ('0' * 64) } | Should -Throw '*source is stale*'
        $altered = $original | ConvertTo-Json -Depth 100 | ConvertFrom-Json -AsHashtable
        $altered.properties.definition.actions.Search_registry.expression = '@true'
        $alteredPath = Join-Path $work 'altered.json'
        $altered | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $alteredPath
        { & $command -SourcePath $alteredPath -OutputPath $refused } | Should -Throw '*approved December 9*'
        Test-Path -LiteralPath $refused | Should -BeFalse
    }

    It 'attaches only the fixed independently verified mapping inside the existing org and bot guards' {
        $metadata = $actions.Enrich_configuration.actions.If_configuration_eligible.actions.If_safe_manifest_id.actions.If_expected_configuration_organization.actions.If_unique_manifest_binding.actions.Keep_bot_metadata.inputs.value
        $metadata.source.environmentId | Should -Be 'e0e0e0e0-0000-4000-8000-000000000003'
        $metadata.source.tenantId | Should -Be 'e0e0e0e0-0000-4000-8000-000000000001'
        $metadata.source.mappingProvenance.basis | Should -Match 'Independently admin-verified BAP'
        $metadata.source.mappingProvenance.runtimeTenantVerification | Should -BeFalse
        ($actions.Initialize_lookup.inputs.variables | Where-Object name -eq 'ConfigurationEvidence').value.source.environmentId |
            Should -BeNullOrEmpty
        $context = New-DefenderContext
        Invoke-Wdl $gate.expression $context | Should -BeTrue
        $context.variables.ConfigurationEvidence.source.Remove('environmentId')
        Invoke-Wdl $gate.expression $context | Should -BeFalse
        $context = New-DefenderContext
        $context.variables.ConfigurationEvidence.source.tenantId = 'wrong'
        Invoke-Wdl $gate.expression $context | Should -BeFalse
        $context = New-DefenderContext
        $context.variables.ConfigurationEvidence.binding.manifestId = 'wrong'
        Invoke-Wdl $gate.expression $context | Should -BeFalse
    }

    It 'never calls Defender for candidates, partial-name/ambiguous queries or failed/unbound configuration' {
        foreach ($query in @('catalog candidates', 'catalog candidates page 2', 'product')) {
            $context = New-DefenderContext
            $context.outputs.Normalize_query = $query
            Invoke-Wdl $gate.expression $context | Should -BeFalse
        }
        $context = New-DefenderContext
        $context.outputs.Normalize_query = 'package-1'
        Invoke-Wdl $gate.expression $context | Should -BeTrue
        $context.variables.Detail.id = 'wrong'
        Invoke-Wdl $gate.expression $context | Should -BeFalse
        $context = New-DefenderContext
        $context.variables.LookupError = 'RegistrySourceOrDetailFailed'
        Invoke-Wdl $gate.expression $context | Should -BeFalse
        $context = New-DefenderContext
        $context.variables.ConfigurationEvidence.binding = $null
        Invoke-Wdl $gate.expression $context | Should -BeFalse
        $context = New-DefenderContext
        $context.variables.Evidence.records += $context.variables.Evidence.records[0]
        Invoke-Wdl $gate.expression $context | Should -BeFalse
    }

    It 'adds exactly one fixed query operation, bounded timeout, no retries and a logical native binding only' {
        $calls = @((Get-AllActions $actions.Enrich_defender.actions) | Where-Object { $_.action.type -eq 'OpenApiConnection' })
        $calls.Count | Should -Be 1
        $call = $calls[0].action
        $call.inputs.parameters.'body/Query' | Should -BeExactly $fixedQuery
        $call.inputs.parameters.'body/Timespan' | Should -BeExactly 'P7D'
        $call.inputs.host.operationId | Should -Be 'ReadDefenderConfiguration'
        $call.inputs.host.apiId | Should -BeExactly ('/providers/Microsoft.PowerApps/apis/' + $apiName)
        $call.inputs.retryPolicy.type | Should -Be 'none'
        $call.limit.timeout | Should -Be 'PT8S'
        $flow.properties.connectionReferences[$apiName].connection.connectionReferenceLogicalName | Should -Be 'cap_CuratorDefenderRead'
        $flow.properties.connectionReferences[$apiName].runtimeSource | Should -Be 'embedded'
        $result.native_connection_reference.connectionid | Should -Be 'e0e0e0e0-0000-4000-8000-0000-00000042'
        $call.inputs.parameters.'body/Query' | Should -Not -Match '"Deleted"'
    }

    It 'correlates only the exact environment_bot identity and rejects name-only matches or duplicates' {
        $context = New-DefenderContext
        $context.outputs.Defender_source_agent_id |
            Should -BeExactly 'e0e0e0e0-0000-4000-8000-000000000003_e0e0e0e0-0000-4000-8000-000000000015'
        $context.item = @{ SourceAgentId = $context.outputs.Defender_source_agent_id; AgentName = 'Different name' }
        Invoke-Wdl $read.Filter_exact_defender_match.inputs.where $context | Should -BeTrue
        foreach ($id in @('other-env_e0e0e0e0-0000-4000-8000-000000000015', 'e0e0e0e0-0000-4000-8000-000000000015', '')) {
            $context.item = @{ SourceAgentId = $id; AgentName = 'Product Checker' }
            Invoke-Wdl $read.Filter_exact_defender_match.inputs.where $context | Should -BeFalse
        }
        $context.variables.ConfigurationEvidence.binding.botid = 'f1f1f1f1-0000-4000-8000-000000000006'
        Invoke-Wdl $read.Defender_source_agent_id.inputs $context |
            Should -BeExactly 'e0e0e0e0-0000-4000-8000-000000000003_f1f1f1f1-0000-4000-8000-000000000006'
        $context.body.Filter_exact_defender_match = @(@{}, @{})
        Invoke-Wdl $read.If_unique_defender_source_match.expression $context | Should -BeFalse
        $context.body.Filter_exact_defender_match = @(@{})
        Invoke-Wdl $read.If_unique_defender_source_match.expression $context | Should -BeTrue
    }

    It 'allows a unique exact match among 201 bounded records without claiming completeness or absence' {
        $context = New-DefenderContext
        $rows = @(for ($i = 0; $i -lt 201; $i++) { @{ SourceAgentId = "other-$i" } })
        $rows[200].SourceAgentId = $context.outputs.Defender_source_agent_id
        $context.body.Validate_defender_response = @{ results = $rows }
        $processed = Invoke-Wdl $read.Filter_exact_defender_match.inputs.from $context
        $processed.Count | Should -Be 201
        $matches = @(foreach ($row in $processed) {
            $context.item = $row
            if (Invoke-Wdl $read.Filter_exact_defender_match.inputs.where $context) { $row }
        })
        $context.body.Filter_exact_defender_match = $matches
        Invoke-Wdl $read.If_unique_defender_source_match.expression $context | Should -BeTrue
        Invoke-Wdl $read.Defender_source_projection.inputs.sourceTruncated $context | Should -BeTrue
        $read.Defender_source_projection.inputs.inventoryCompleteness | Should -Be 'not_established'
        $context.body.Validate_defender_response.results = $rows[0..199]
        Invoke-Wdl $read.Defender_source_projection.inputs.sourceTruncated $context | Should -BeFalse
        $context.body.Filter_exact_defender_match = @()
        $errorEvidence = Invoke-Wdl $read.If_unique_defender_source_match.else.actions.Build_defender_match_error.inputs $context
        $errorEvidence.status | Should -Be 'unavailable'
        $errorEvidence.errors[0].code | Should -Be 'DefenderExactMatchNotObservedInBoundedSource'
    }

    It 'validates results and risk-array envelopes instead of turning missing data into empty success' {
        $sourceSchema = $read.Validate_defender_response.inputs.schema | ConvertTo-Json -Depth 10
        foreach ($invalid in @('{}', '{"results":null}', '{"results":{}}', '{"results":[1]}')) {
            Test-Json -Json $invalid -Schema $sourceSchema -ErrorAction SilentlyContinue | Should -BeFalse
        }
        Test-Json -Json '{"results":[]}' -Schema $sourceSchema | Should -BeTrue
        $riskSchema = $matched.Validate_defender_risk_array.inputs.schema | ConvertTo-Json -Depth 10
        Test-Json -Json 'null' -Schema $riskSchema -ErrorAction SilentlyContinue | Should -BeFalse
        Test-Json -Json '{}' -Schema $riskSchema -ErrorAction SilentlyContinue | Should -BeFalse
        Test-Json -Json '[]' -Schema $riskSchema | Should -BeTrue
        $context = New-DefenderContext
        $missing = Invoke-Wdl $matched.Handle_invalid_defender_risk_array.actions.Build_defender_risk_array_error.inputs $context
        $missing.nativeRisk.status | Should -Be 'unavailable'
        $missing.nativeRisk.errors[0].code | Should -Be 'NativeRiskIndicatorsMissingOrInvalid'
    }

    It 'normalizes actual JSON-string indicators without additionalData, descriptions or evidence payloads' {
        $context = New-DefenderContext
        $raw = @{
            title = 'Published Agent'; description = 'DO-NOT-RETURN'; severity = 'Low'; isActive = $true
            lastUpdatedDateTime = '2026-12-09T00:51:45.4843903Z'
            additionalData = @{ secret = 'DO-NOT-RETURN' }
            displayEvidence = @(@{ text = 'DO-NOT-RETURN' }); relatedRecommendations = @('DO-NOT-RETURN')
        } | ConvertTo-Json -Depth 10 -Compress
        $context.body.Validate_defender_risk_array = @($raw)
        $context.loopIndex = 0
        $value = Invoke-Wdl $parse.Parse_defender_indicator.inputs.content $context
        $schema = $parse.Parse_defender_indicator.inputs.schema | ConvertTo-Json -Depth 10
        Test-Json -Json ($value | ConvertTo-Json -Depth 10) -Schema $schema | Should -BeTrue
        $projection = Get-NormalizedIndicator $context $value
        $projection.title | Should -Be 'Published Agent'
        $projection.severity | Should -Be 'Low'
        $projection.isActive | Should -BeTrue
        $projection.fieldsMissing | Should -BeFalse
        $projection | ConvertTo-Json -Depth 10 | Should -Not -Match 'DO-NOT-RETURN|additionalData|description|displayEvidence|relatedRecommendations'
        $context.variables.DefenderIndicators = @($projection)
        $risk = Get-NativeRiskProjection $context
        $risk.status | Should -Be 'available'
        $risk | ConvertTo-Json -Depth 10 | Should -Not -Match 'overallRisk|riskScore|protectionVerified'
        $context.body.Filter_exact_defender_match = @(@{
            AgentId = 'f1f1f1f1-0000-4000-8000-000000000009'
            EntraAgentId = 'f1f1f1f1-0000-4000-8000-000000000010'
            Timestamp = '2026-12-09T01:07:18.1241694Z'
        })
        Invoke-Wdl $matched.Defender_identity_projection.inputs.observedAt $context |
            Should -BeExactly '2026-12-09T01:07:18.1241694Z'
    }

    It 'bounds per-indicator text and counts, keeps false active flags and marks malformed or missing fields partial' {
        $context = New-DefenderContext
        $value = @{ title = ('t' * 201); severity = ('s' * 33); isActive = $false; lastUpdatedDateTime = ('x' * 65) }
        $projection = Get-NormalizedIndicator $context $value
        $projection.title.Length | Should -Be 200
        $projection.severity.Length | Should -Be 32
        $projection.lastUpdatedDateTime.Length | Should -Be 64
        $projection.isActive | Should -BeFalse
        $projection.fieldsMissing | Should -BeFalse
        $projection.textTruncated | Should -BeTrue
        $context.body.Validate_defender_risk_array = @(1..21)
        (Invoke-Wdl $matched.For_each_defender_indicator.foreach $context).Count | Should -Be 20
        $context.variables.DefenderIndicators = @($projection)
        $context.variables.DefenderIndicatorIssues = @(@{ code = 'MalformedNativeRiskIndicator' })
        $risk = Get-NativeRiskProjection $context
        $risk.status | Should -Be 'partial'
        $risk.truncated | Should -BeTrue
        $risk.malformedCount | Should -Be 1
        $risk.incompleteIndicatorCount | Should -Be 1
        $risk.processedCount | Should -Be 20
        $projection = Get-NormalizedIndicator $context @{ title = 'Missing native fields' }
        $projection.fieldsMissing | Should -BeTrue
        $projection.severity | Should -BeNullOrEmpty
        $projection.isActive | Should -BeNullOrEmpty
        $context.variables.DefenderIndicators = @($projection)
        (Get-NativeRiskProjection $context).status | Should -Be 'partial'
        $context.body.Validate_defender_risk_array = @('not-json')
        $context.loopIndex = 0
        { Invoke-Wdl $parse.Parse_defender_indicator.inputs.content $context } | Should -Throw
        $matched.For_each_defender_indicator.actions.Append_malformed_defender_indicator.runAfter.Parse_one_defender_indicator |
            Should -Contain 'Failed'
    }

    It 'treats an empty/unusable indicator list as unavailable risk, never low risk or verified protection' {
        $context = New-DefenderContext
        $context.body.Validate_defender_risk_array = @()
        $risk = Get-NativeRiskProjection $context
        $risk.status | Should -Be 'unavailable'
        $risk.errors[0].code | Should -Be 'NativeRiskIndicatorsEmptyOrUnusable'
        $context.variables.DefenderEvidence.protection.status | Should -Be 'not_verified'
        $context.variables.DefenderEvidence.protection.basis | Should -Match 'Guardrails.*do not establish'
    }

    It 'keeps valid indicators around a malformed string and explicitly reports incomplete native fields' {
        $context = New-DefenderContext
        $context.body.Validate_defender_risk_array = @(
            '{"title":"First","severity":"Low","isActive":false,"lastUpdatedDateTime":"2026-12-09T01:00:00Z"}',
            'not JSON',
            '{"title":"Third","isActive":true}'
        )
        $schema = $parse.Parse_defender_indicator.inputs.schema | ConvertTo-Json -Depth 10
        foreach ($index in (Invoke-Wdl $matched.For_each_defender_indicator.foreach $context)) {
            $context.loopIndex = $index
            try {
                $value = Invoke-Wdl $parse.Parse_defender_indicator.inputs.content $context
                if (-not (Test-Json -Json ($value | ConvertTo-Json -Depth 10) -Schema $schema -ErrorAction SilentlyContinue)) {
                    throw 'Invalid native indicator object'
                }
                $context.variables.DefenderIndicators += Get-NormalizedIndicator $context $value
            }
            catch {
                $context.variables.DefenderIndicatorIssues += @{
                    code = 'MalformedNativeRiskIndicator'
                    index = Invoke-Wdl $matched.For_each_defender_indicator.actions.Append_malformed_defender_indicator.inputs.value.index $context
                }
            }
        }
        $risk = Get-NativeRiskProjection $context
        @($risk.indicators.title) -join ',' | Should -BeExactly 'First,Third'
        $risk.status | Should -Be 'partial'
        $risk.reportedCount | Should -Be 3
        $risk.malformedCount | Should -Be 1
        $risk.incompleteIndicatorCount | Should -Be 1
        $context.variables.DefenderIndicatorIssues[0].index | Should -Be 1
    }

    It 'isolates Defender failures and waits for enrichment/error completion before the same response' {
        $context = New-DefenderContext
        $context.variables.DefenderEvidence = Invoke-Wdl $actions.Handle_defender_error.actions.Build_defender_error.inputs $context
        $response = Invoke-Wdl $actions.Respond_to_the_agent.inputs.body.evidenceJson $context | ConvertFrom-Json -AsHashtable
        $response.collectionState | Should -Be 'succeeded'
        $response.errors.Count | Should -Be 0
        $response.configurationEvidence.security.status | Should -Be 'unavailable'
        $response.configurationEvidence.security.errors[0].code | Should -Be 'DefenderEnrichmentFailed'
        $context.variables.LookupError = 'RegistrySourceOrDetailFailed'
        $response = Invoke-Wdl $actions.Respond_to_the_agent.inputs.body.evidenceJson $context | ConvertFrom-Json -AsHashtable
        $response.collectionState | Should -Be 'partial'
        $response.errors[0].code | Should -Be 'RegistrySourceOrDetailFailed'
        $actions.Respond_to_the_agent.runAfter.Enrich_defender | Should -Contain 'Failed'
        $actions.Respond_to_the_agent.runAfter.Handle_defender_error | Should -Contain 'Succeeded'
        @((Get-AllActions $actions.Enrich_defender.actions) | Where-Object {
            $_.action.type -eq 'SetVariable' -and $_.action.inputs.name -in @('Evidence', 'LookupError', 'Detail', 'ConfigurationEvidence')
        }).Count | Should -Be 0
    }

    It 'uses valid secure-data options, index-only loops and a valid bounded WDL dependency graph' {
        $oldNames = @(Get-AllActions $original.properties.definition.actions).name
        foreach ($entry in @((Get-AllActions $actions) | Where-Object name -NotIn $oldNames)) {
            $properties = @($entry.action.runtimeConfiguration.secureData.properties) -join ','
            switch ($entry.action.type) {
                { $_ -in @('Compose', 'ParseJson') } { $properties | Should -BeExactly 'inputs' }
                { $_ -in @('OpenApiConnection', 'Query', 'Select') } { $properties | Should -BeExactly 'inputs,outputs' }
                default { $entry.action.runtimeConfiguration.secureData | Should -BeNullOrEmpty }
            }
        }
        $matched.For_each_defender_indicator.foreach | Should -Match '^@range\('
        $matched.For_each_defender_indicator.runtimeConfiguration.concurrency.repetitions | Should -Be 1
        function Test-WdlValue($Value) {
            if ($Value -is [string] -and $Value.StartsWith('@')) {
                $null = ConvertFrom-Wdl $Value
                $Value.Length | Should -BeLessOrEqual 8192
            }
            elseif ($Value -is [Collections.IDictionary]) {
                foreach ($entry in $Value.GetEnumerator()) { Test-WdlValue $entry.Value }
            }
            elseif ($Value -is [array]) { foreach ($child in $Value) { Test-WdlValue $child } }
        }
        function Test-ActionGraph($Items, [int]$Depth = 1) {
            $Depth | Should -BeLessOrEqual 8
            foreach ($entry in $Items.GetEnumerator()) {
                $entry.Key.Length | Should -BeLessOrEqual 80
                foreach ($dependency in $entry.Value.runAfter.Keys) {
                    $Items.Contains($dependency) | Should -BeTrue -Because "$($entry.Key) depends on $dependency"
                }
                if ($entry.Value.actions) { Test-ActionGraph $entry.Value.actions ($Depth + 1) }
                if ($entry.Value.else.actions) { Test-ActionGraph $entry.Value.else.actions ($Depth + 1) }
            }
        }
        Test-WdlValue $flow
        Test-ActionGraph $actions
        $names = @(Get-AllActions $actions).name
        $names.Count | Should -BeLessOrEqual 500
        @($names | Sort-Object -Unique).Count | Should -Be $names.Count
        foreach ($match in [regex]::Matches(($flow | ConvertTo-Json -Depth 100), "(?:body|outputs|items)\('([^']+)'\)")) {
            $names | Should -Contain $match.Groups[1].Value
        }
    }
}
