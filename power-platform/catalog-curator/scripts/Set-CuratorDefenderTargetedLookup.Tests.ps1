BeforeAll {
    $script:command = Join-Path $PSScriptRoot 'Set-CuratorDefenderTargetedLookup.ps1'
    $script:work = Join-Path $PSScriptRoot ('.defender-targeted-tests-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $work
    $script:originalTransformHashes = @{}
    foreach ($name in @('Set-CuratorConfigurationFeed.ps1', 'Set-CuratorDefenderFeed.ps1')) {
        $script:originalTransformHashes[$name] = (Get-FileHash (Join-Path $PSScriptRoot $name)).Hash
    }

    # Rebuild the exact trusted native baseline portably, without the private
    # readback, authentication, connector invocation or any evaluated source code.
    $configurationAst = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot 'Set-CuratorConfigurationFeed.Tests.ps1'), [ref]$null, [ref]$null)
    foreach ($name in @('Get-CanonicalObject', 'Get-CanonicalJson', 'Get-AllActions',
            'Read-WdlNode', 'ConvertFrom-Wdl', 'Invoke-WdlNode', 'Invoke-Wdl', 'New-LookupContext')) {
        $node = $configurationAst.Find({
            param($n)
            $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
        }, $true)
        . ([scriptblock]::Create($node.Extent.Text))
    }
    $literal = $configurationAst.Find({
        param($n)
        $n -is [Management.Automation.Language.StringConstantExpressionAst] -and
        $n.Value.StartsWith('{"properties":{"connectionReferences":')
    }, $true).Value
    $registryPath = Join-Path $work 'registry.json'
    [IO.File]::WriteAllText($registryPath, $literal)
    $configurationPath = Join-Path $work 'configuration.json'
    $defenderPath = Join-Path $work 'defender.json'
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorConfigurationFeed.ps1') -SourcePath $registryPath -OutputPath $configurationPath
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorDefenderFeed.ps1') -SourcePath $configurationPath -OutputPath $defenderPath
    $script:apiName = 'shared_new-5fcapstone-20defender-20read-5fe0e0e0e000000043'
    $script:original = Get-Content -LiteralPath $defenderPath -Raw | ConvertFrom-Json -AsHashtable
    $original.properties.connectionReferences[$apiName].api.logicalName = 'new_capstone-20defender-20read'
    $script:source = Join-Path $work 'published-source.json'
    $original | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $source
    $script:output = Join-Path $work 'targeted.json'
    $script:result = & $command -SourcePath $source -OutputPath $output -ExpectedSourceSha256 (Get-FileHash $source).Hash
    $script:flow = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json -AsHashtable
    $script:actions = $flow.properties.definition.actions
    $script:gate = $actions.Enrich_defender.actions.If_defender_eligible
    $script:identityGate = $gate.actions.If_valid_defender_source_identity
    $script:read = $identityGate.actions
    $script:matched = $read.If_unique_defender_source_match.actions
    $script:parse = $matched.For_each_defender_indicator.actions.Parse_one_defender_indicator.actions

    $script:baseWdlNode = (Get-Item Function:\Invoke-WdlNode).ScriptBlock
    $defenderAst = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot 'Set-CuratorDefenderFeed.Tests.ps1'), [ref]$null, [ref]$null)
    foreach ($name in @('Invoke-WdlNode', 'New-DefenderContext', 'Get-NormalizedIndicator', 'Get-NativeRiskProjection',
            'Test-WdlValue', 'Test-ActionGraph')) {
        $node = $defenderAst.Find({
            param($n)
            $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
        }, $true)
        . ([scriptblock]::Create($node.Extent.Text))
    }

    $script:defenderWdlNode = (Get-Item Function:\Invoke-WdlNode).ScriptBlock
    function Invoke-WdlNode($Node, $Context) {
        if ($Node.kind -eq 'call' -and $Node.name -eq 'take') {
            $values = Invoke-WdlNode $Node.arguments[0] $Context
            $count = Invoke-WdlNode $Node.arguments[1] $Context
            # WDL retains arrays even when take() returns only one item.
            if ($values -is [array]) { return ,@($values | Select-Object -First $count) }
        }
        return ,(& $script:defenderWdlNode $Node $Context)
    }

    function Get-TestProjection($Inputs, $Context) {
        $projection = [ordered]@{}
        foreach ($entry in $Inputs.GetEnumerator()) {
            $projection[$entry.Key] = if ($entry.Value -is [string] -and $entry.Value.StartsWith('@')) {
                Invoke-Wdl $entry.Value $Context
            } else { $entry.Value }
        }
        return $projection
    }

    function Invoke-TargetedFixture($Context, $Response) {
        $Context.readCount = 0
        if (-not (Invoke-Wdl $gate.expression $Context)) { return $Context }
        if (-not (Invoke-Wdl $identityGate.expression $Context)) {
            $Context.variables.DefenderEvidence = Invoke-Wdl $identityGate.else.actions.Build_defender_identity_error.inputs $Context
            return $Context
        }
        $Context.outputs.Defender_source_agent_id = Invoke-Wdl $read.Defender_source_agent_id.inputs $Context
        $Context.request = Get-TestProjection $read.Read_defender_configuration.inputs.parameters $Context
        $Context.readCount++
        $schema = $read.Validate_defender_response.inputs.schema | ConvertTo-Json -Depth 100
        if (-not (Test-Json -Json (ConvertTo-Json -InputObject $Response -Depth 100) -Schema $schema -ErrorAction SilentlyContinue)) {
            $Context.variables.DefenderEvidence = Invoke-Wdl $read.Handle_defender_malformed_response.actions.Build_defender_malformed_response.inputs $Context
            return $Context
        }
        $Context.body.Validate_defender_response = $Response
        $Context.outputs.Defender_source_projection = Get-TestProjection $read.Defender_source_projection.inputs $Context
        $Context.variables.DefenderEvidence = Invoke-Wdl $read.Build_defender_source_evidence.inputs $Context
        $Context.body.Filter_exact_defender_match = @(
            foreach ($row in (Invoke-Wdl $read.Filter_exact_defender_match.inputs.from $Context)) {
                $Context.item = $row
                if (Invoke-Wdl $read.Filter_exact_defender_match.inputs.where $Context) { $row }
            }
        )
        if (Invoke-Wdl $read.If_unique_defender_source_match.expression $Context) {
            $Context.outputs.Defender_identity_projection = Get-TestProjection $matched.Defender_identity_projection.inputs $Context
            $Context.variables.DefenderEvidence = Invoke-Wdl $matched.Build_defender_identity.inputs $Context
        } else {
            $Context.variables.DefenderEvidence = Invoke-Wdl $read.If_unique_defender_source_match.else.actions.Build_defender_match_error.inputs $Context
        }
        return $Context
    }

    function New-SourceRow($Context) {
        return @{
            AgentId = 'native-agent-1'
            SourceAgentId = $Context.outputs.Defender_source_agent_id
            AgentName = 'An unrelated display name'
            Timestamp = '2026-12-09T14:00:00Z'
            RiskIndicators = @()
        }
    }

    function Invoke-IndicatorFixture($Context, $Indicators) {
        $Context.body.Validate_defender_risk_array = $Indicators
        $schema = $parse.Parse_defender_indicator.inputs.schema | ConvertTo-Json -Depth 100
        foreach ($index in (Invoke-Wdl $matched.For_each_defender_indicator.foreach $Context)) {
            $Context.loopIndex = $index
            try {
                $value = Invoke-Wdl $parse.Parse_defender_indicator.inputs.content $Context
                if ($value.lastUpdatedDateTime -is [datetime]) {
                    # PowerShell auto-converts ISO timestamps; WDL json() does not.
                    $document = [Text.Json.JsonDocument]::Parse($Indicators[$index])
                    try { $value.lastUpdatedDateTime = $document.RootElement.GetProperty('lastUpdatedDateTime').GetString() }
                    finally { $document.Dispose() }
                }
                if (-not (Test-Json -Json (ConvertTo-Json -InputObject $value -Depth 100) -Schema $schema -ErrorAction SilentlyContinue)) {
                    throw 'Indicator does not satisfy the native parser schema.'
                }
                $Context.variables.DefenderIndicators += Get-NormalizedIndicator $Context $value
            } catch {
                $Context.variables.DefenderIndicatorIssues += @{
                    code = $matched.For_each_defender_indicator.actions.Append_malformed_defender_indicator.inputs.value.code
                    index = $index
                }
            }
        }
        return Get-NativeRiskProjection $Context
    }
}

AfterAll {
    if ($work -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force }
}

Describe 'Offline published Curator targeted Defender migration' {
    It 'pins the exact published canonical shape, preserving every unrelated flow section and original transform' {
        $result.canonical_source_sha256 | Should -BeExactly 'a53468b2f1380b7b575b2ec3636286b3e5dbefaa76020e472d612924fde07665'
        foreach ($name in $original.properties.definition.actions.Keys) {
            if ($name -in @('Initialize_lookup', 'Enrich_defender')) { continue }
            Get-CanonicalJson $actions[$name] | Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions[$name])
        }
        $newInitialization = Get-CanonicalObject $actions.Initialize_lookup
        $oldInitialization = Get-CanonicalObject $original.properties.definition.actions.Initialize_lookup
        ($newInitialization.inputs.variables | Where-Object name -eq 'DefenderEvidence').value =
            ($oldInitialization.inputs.variables | Where-Object name -eq 'DefenderEvidence').value
        Get-CanonicalJson $newInitialization | Should -BeExactly (Get-CanonicalJson $oldInitialization)
        Get-CanonicalJson $flow.properties.connectionReferences | Should -BeExactly (Get-CanonicalJson $original.properties.connectionReferences)
        Get-CanonicalJson $flow.properties.definition.triggers | Should -BeExactly (Get-CanonicalJson $original.properties.definition.triggers)
        foreach ($name in $originalTransformHashes.Keys) {
            (Get-FileHash (Join-Path $PSScriptRoot $name)).Hash | Should -BeExactly $originalTransformHashes[$name]
        }
        $result.cloud_write | Should -BeFalse
    }

    It 'refuses stale, altered, unextended or already-migrated input and refuses all overwrites' {
        $again = Join-Path $work 'again.json'
        (& $command -SourcePath $source -OutputPath $again).output_sha256 | Should -BeExactly $result.output_sha256
        { & $command -SourcePath $source -OutputPath $source } | Should -Throw '*separate, new file*'
        { & $command -SourcePath $source -OutputPath $output } | Should -Throw '*separate, new file*'
        $refused = Join-Path $work 'refused.json'
        { & $command -SourcePath $source -OutputPath $refused -ExpectedSourceSha256 ('0' * 64) } | Should -Throw '*source is stale*'
        foreach ($path in @($registryPath, $configurationPath, $defenderPath, $output)) {
            { & $command -SourcePath $path -OutputPath $refused } | Should -Throw '*published Defender-enriched flow shape*'
        }
        $mutations = @(
            { param($j) $j.properties.definition.actions.Enrich_defender.actions.If_defender_eligible.expression = '@true' },
            { param($j) $j.properties.definition.actions.Enrich_configuration.actions.If_configuration_eligible.actions.If_safe_manifest_id.expression = '@true' },
            { param($j) $j.properties.definition.actions.Enrich_defender.actions.If_defender_eligible.actions.Read_defender_configuration.inputs.parameters.'body/Query' += ' | take 1' },
            { param($j) $j.properties.connectionReferences[$apiName].connection.connectionReferenceLogicalName = 'wrong' },
            { param($j) $j.properties.definition.actions.Respond_to_the_agent.inputs.body.evidenceJson = '@string(variables(''Evidence''))' }
        )
        $i = 0
        foreach ($mutation in $mutations) {
            $altered = Get-CanonicalJson $original | ConvertFrom-Json -AsHashtable
            & $mutation $altered
            $path = Join-Path $work "altered-$i.json"
            $altered | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $path
            { & $command -SourcePath $path -OutputPath $refused } | Should -Throw '*published Defender-enriched flow shape*'
            $i++
        }
        Test-Path -LiteralPath $refused | Should -BeFalse
    }

    It 'uses the same single read with only SourceAgentId, no raw query/timespan, no retry and eight seconds' {
        $calls = @((Get-AllActions $gate.actions) | Where-Object { $_.action.type -eq 'OpenApiConnection' })
        $calls.Count | Should -Be 1
        $call = $calls[0].action
        $call.inputs.host.operationId | Should -BeExactly 'ReadDefenderAgent'
        @($call.inputs.parameters.Keys).Count | Should -Be 1
        $call.inputs.parameters.'body/SourceAgentId' | Should -BeExactly "@outputs('Defender_source_agent_id')"
        $call.inputs.host.apiId | Should -BeExactly ('/providers/Microsoft.PowerApps/apis/' + $apiName)
        $call.inputs.host.connectionName | Should -BeExactly $apiName
        $call.limit.timeout | Should -BeExactly 'PT8S'
        $call.inputs.retryPolicy.type | Should -BeExactly 'none'
        Get-CanonicalJson $call.runtimeConfiguration | Should -BeExactly (
            Get-CanonicalJson $original.properties.definition.actions.Enrich_defender.actions.If_defender_eligible.actions.Read_defender_configuration.runtimeConfiguration)
        Get-CanonicalJson $call.runAfter | Should -BeExactly '{"Defender_source_agent_id":["Succeeded"]}'
        $gate.actions.Keys | Should -Contain 'If_valid_defender_source_identity'
        @($gate.actions.Keys).Count | Should -Be 1
    }

    It 'canonicalizes verified uppercase UUIDs before requesting and independently matches returned identity without names' {
        $context = New-DefenderContext
        $context.variables.ConfigurationEvidence.source.environmentId = $context.variables.ConfigurationEvidence.source.environmentId.ToUpperInvariant()
        $context.variables.ConfigurationEvidence.binding.botid = $context.variables.ConfigurationEvidence.binding.botid.ToUpperInvariant()
        $row = New-SourceRow $context
        $row.SourceAgentId = $row.SourceAgentId.ToUpperInvariant()
        $actual = Invoke-TargetedFixture $context @{ results = @($row) }
        $actual.readCount | Should -Be 1
        $actual.request.'body/SourceAgentId' | Should -BeExactly 'e0e0e0e0-0000-4000-8000-000000000003_e0e0e0e0-0000-4000-8000-000000000015'
        $actual.variables.DefenderEvidence.binding.status | Should -BeExactly 'available'
        $actual.variables.DefenderEvidence.binding.sourceAgentId | Should -BeExactly $actual.request.'body/SourceAgentId'
        $actual.variables.DefenderEvidence.protection.status | Should -BeExactly 'not_verified'
        $actual.variables.DefenderEvidence.source.scope | Should -BeExactly 'single_agent'
        $actual.variables.DefenderEvidence.source.inventoryCollected | Should -BeFalse
        $actual.variables.DefenderEvidence.source.inventoryCompleteness | Should -BeExactly 'not_collected'
        $actual.variables.DefenderEvidence.source.window | Should -BeExactly 'P7D'
    }

    It 'does not issue a request for unsafe, missing, nil or malformed bot IDs' {
        foreach ($id in @($null, '', 'not-a-guid', '00000000-0000-0000-0000-000000000000',
                'e0e0e0e0-0000-4000-8000-00000000001g', 'e0e0e0e0-0000-4000-8000-00000000001-',
                'e0e0e0e00000-4000-8000-000000000015-', ' e0e0e0e0-0000-4000-8000-000000000015',
                "e0e0e0e0-0000-4000-8000-000000000015' | take 201", @{ botid = 'fake' })) {
            $context = New-DefenderContext
            $context.variables.ConfigurationEvidence.binding.botid = $id
            $actual = Invoke-TargetedFixture $context @{ results = @() }
            $actual.readCount | Should -Be 0
            $actual.variables.DefenderEvidence.binding.status | Should -BeExactly 'unavailable'
            if ($null -ne $id -and $id -cne '') {
                $actual.variables.DefenderEvidence.errors[0].code | Should -BeExactly 'InvalidDefenderSourceAgentId'
            }
        }
    }

    It 'retains original provenance, organization, manifest, exact Registry and candidate exclusions' {
        $mutations = @(
            { param($c) $c.variables.ConfigurationEvidence.source.environmentId = '00000000-0000-0000-0000-000000000000' },
            { param($c) $c.variables.ConfigurationEvidence.source.tenantId = 'wrong' },
            { param($c) $c.variables.ConfigurationEvidence.source.verifiedOrganizationId = 'wrong' },
            { param($c) $c.variables.ConfigurationEvidence.source.mappingProvenance.verifiedAt = 'wrong' },
            { param($c) $c.variables.ConfigurationEvidence.binding.manifestId = 'wrong' },
            { param($c) $c.variables.ConfigurationEvidence.binding.registryPackageId = 'wrong' },
            { param($c) $c.variables.ConfigurationEvidence.binding.componentidunique = 'wrong' },
            { param($c) $c.outputs.Normalize_query = 'product' },
            { param($c) $c.outputs.Normalize_query = 'catalog candidates' },
            { param($c) $c.variables.LookupError = 'RegistrySourceOrDetailFailed' },
            { param($c) $c.variables.Evidence.records += $c.variables.Evidence.records[0] },
            { param($c) $c.variables.Detail.id = 'wrong' }
        )
        foreach ($mutation in $mutations) {
            $context = New-DefenderContext
            & $mutation $context
            (Invoke-TargetedFixture $context @{ results = @() }).readCount | Should -Be 0
        }
    }

    It 'returns window-limited missing evidence for zero results, never a safe/absent conclusion' {
        $actual = Invoke-TargetedFixture (New-DefenderContext) @{ results = @() }
        $actual.variables.DefenderEvidence.errors[0].code | Should -BeExactly 'DefenderExactMatchNotObservedWithinWindow'
        $actual.variables.DefenderEvidence.status | Should -BeExactly 'unavailable'
        $actual.variables.DefenderEvidence.binding.status | Should -BeExactly 'unavailable'
        $actual.variables.DefenderEvidence.nativeRisk.status | Should -BeExactly 'unavailable'
        $actual.variables.DefenderEvidence.source.returnedRows | Should -Be 0
        $actual.variables.DefenderEvidence.source.sourceTruncated | Should -BeFalse
        $actual.variables.DefenderEvidence.source.requestedSourceAgentId | Should -BeExactly $actual.request.'body/SourceAgentId'
    }

    It 'rejects duplicate identities and foreign rows rather than filtering them into an apparent unique match' {
        $context = New-DefenderContext
        $row = New-SourceRow $context
        $duplicate = Get-CanonicalJson $row | ConvertFrom-Json -AsHashtable
        $duplicate.AgentId = 'another-native-agent'
        $actual = Invoke-TargetedFixture $context @{ results = @($row, $duplicate) }
        $actual.variables.DefenderEvidence.errors[0].code | Should -BeExactly 'DefenderExactMatchAmbiguous'
        $actual.variables.DefenderEvidence.source.sourceTruncated | Should -BeTrue
        $actual.variables.DefenderEvidence.source.processedRows | Should -Be 2
        $actual.variables.DefenderEvidence.binding.status | Should -BeExactly 'unavailable'
        foreach ($identity in @('other-environment_other-bot', $null, '', ' e0e0e0e0-0000-4000-8000-000000000003_e0e0e0e0-0000-4000-8000-000000000015')) {
            $foreign = @{ SourceAgentId = $identity; AgentName = 'Product Checker' }
            foreach ($rows in @(@($foreign), @($row, $foreign), @($foreign, $row))) {
                $actual = Invoke-TargetedFixture (New-DefenderContext) @{ results = $rows }
                $actual.variables.DefenderEvidence.errors[0].code | Should -BeExactly 'DefenderForeignSourceRows'
                $actual.variables.DefenderEvidence.binding.status | Should -BeExactly 'unavailable'
            }
        }
    }

    It 'rejects over-cap responses including a match beyond the former broad-sample boundary' {
        $row = New-SourceRow (New-DefenderContext)
        foreach ($rows in @(@($row, $row, $row), (@(@{ SourceAgentId = 'foreign' }) * 201 + @($row)))) {
            $actual = Invoke-TargetedFixture (New-DefenderContext) @{ results = $rows }
            $actual.variables.DefenderEvidence.errors[0].code | Should -BeExactly 'DefenderSourceRowLimitExceeded'
            $actual.variables.DefenderEvidence.source.processedRows | Should -Be 2
            $actual.variables.DefenderEvidence.source.processedRowLimit | Should -Be 2
            $actual.variables.DefenderEvidence.source.returnedRowLimit | Should -Be 2
            $actual.variables.DefenderEvidence.source.sourceTruncated | Should -BeTrue
            $actual.variables.DefenderEvidence.binding.status | Should -BeExactly 'unavailable'
        }
    }

    It 'distinguishes malformed payloads and service failures from a legitimate zero-row response' {
        foreach ($response in @(@{}, @{ results = $null }, @{ results = 'wrong' }, @{ results = @(1) })) {
            $actual = Invoke-TargetedFixture (New-DefenderContext) $response
            $actual.variables.DefenderEvidence.errors[0].code | Should -BeExactly 'DefenderResponseMalformed'
            $actual.variables.DefenderEvidence.status | Should -BeExactly 'unavailable'
        }
        $context = New-DefenderContext
        $context.variables.DefenderEvidence = Invoke-Wdl $read.Handle_defender_read_failure.actions.Build_defender_read_failure.inputs $context
        $context.variables.DefenderEvidence.errors[0].code | Should -BeExactly 'DefenderReadFailed'
        Get-CanonicalJson $read.Handle_defender_read_failure.runAfter | Should -BeExactly '{"Read_defender_configuration":["Failed","TimedOut"]}'
        Get-CanonicalJson $read.Handle_defender_malformed_response.runAfter | Should -BeExactly '{"Validate_defender_response":["Failed","TimedOut"]}'
    }

    It 'changes only native severity nullability and executes the 20-indicator partial-evidence cap without an overall risk score' {
        $oldMatched = $original.properties.definition.actions.Enrich_defender.actions.If_defender_eligible.actions.If_unique_defender_source_match.actions
        foreach ($name in $oldMatched.Keys) {
            if ($name -eq 'Defender_identity_projection') { continue }
            $actual = Get-CanonicalJson $matched[$name] | ConvertFrom-Json -AsHashtable
            if ($name -eq 'For_each_defender_indicator') {
                $actual.actions.Parse_one_defender_indicator.actions.Parse_defender_indicator.inputs.schema.properties.severity.type = 'string'
            }
            Get-CanonicalJson $actual | Should -BeExactly (Get-CanonicalJson $oldMatched[$name])
        }
        $context = New-DefenderContext
        $context.body.Validate_defender_risk_array = @(1..21 | ForEach-Object {
            '{"title":"Native finding","severity":"High","isActive":true,"lastUpdatedDateTime":"2026-12-09T14:00:00Z"}'
        })
        $indices = Invoke-Wdl $matched.For_each_defender_indicator.foreach $context
        @($indices).Count | Should -Be 20
        foreach ($index in $indices) {
            $context.loopIndex = $index
            $value = Invoke-Wdl $parse.Parse_defender_indicator.inputs.content $context
            $context.variables.DefenderIndicators += Get-NormalizedIndicator $context $value
        }
        $projection = Get-NativeRiskProjection $context
        $projection.processedCount | Should -Be 20
        $projection.reportedCount | Should -Be 21
        $projection.truncated | Should -BeTrue
        $projection.status | Should -BeExactly 'partial'
        @($projection.indicators).Count | Should -Be 20
        $projection.indicators[0].severity | Should -BeExactly 'High'
        $projection.Contains('overallRisk') | Should -BeFalse
        $context.outputs.Defender_native_risk_projection = $projection
        $evidence = Invoke-Wdl $matched.Build_defender_risk_projection.inputs $context
        $evidence.status | Should -BeExactly 'partial'
        $evidence.protection.status | Should -BeExactly 'not_verified'
        $context.variables.DefenderIndicators = @()
        $context.body.Validate_defender_risk_array = @()
        (Get-NativeRiskProjection $context).status | Should -BeExactly 'unavailable'
    }

    It 'retains the observed nullable-severity connection-count indicator as incomplete native evidence, not malformed or invented severity' {
        $indicators = @(
            '{"title":"Published Agent","description":"DO-NOT-RETURN","isActive":true,"severity":"Low","isExposure":false,"isBlastRadius":false,"relatedRecommendations":[],"displayEvidence":[],"additionalData":{},"lastUpdatedDateTime":"2026-12-09T00:51:45.8093493Z"}'
            '{"title":"Connection count: 4","description":"DO-NOT-RETURN","isActive":true,"severity":null,"isExposure":false,"isBlastRadius":false,"relatedRecommendations":[],"displayEvidence":[],"additionalData":{},"lastUpdatedDateTime":"2026-12-09T00:52:18.0594839Z"}'
        )
        $context = New-DefenderContext
        $projection = Invoke-IndicatorFixture $context $indicators
        $projection.reportedCount | Should -Be 2
        $projection.processedCount | Should -Be 2
        @($projection.indicators).Count | Should -Be 2
        $projection.indicators[0].title | Should -BeExactly 'Published Agent'
        $projection.indicators[0].severity | Should -BeExactly 'Low'
        $projection.indicators[0].fieldsMissing | Should -BeFalse
        $projection.indicators[1].title | Should -BeExactly 'Connection count: 4'
        ($null -eq $projection.indicators[1].severity) | Should -BeTrue
        $projection.indicators[1].isActive | Should -BeTrue
        $projection.indicators[1].lastUpdatedDateTime | Should -BeExactly '2026-12-09T00:52:18.0594839Z'
        $projection.indicators[1].fieldsMissing | Should -BeTrue
        $projection.incompleteIndicatorCount | Should -Be 1
        $projection.malformedCount | Should -Be 0
        $projection.truncated | Should -BeFalse
        $projection.status | Should -BeExactly 'partial'
        @($projection.errors).Count | Should -Be 0
        $projection | ConvertTo-Json -Depth 100 | Should -Not -Match 'DO-NOT-RETURN|additionalData|description|displayEvidence|relatedRecommendations|overallRisk|riskScore'
        $context.outputs.Defender_native_risk_projection = $projection
        $evidence = Invoke-Wdl $matched.Build_defender_risk_projection.inputs $context
        $evidence.status | Should -BeExactly 'partial'
        $evidence.protection.status | Should -BeExactly 'not_verified'
    }

    It 'still rejects invalid JSON and numeric or object severity without broadening other nullable field types' {
        $invalid = @(
            '{invalid-json'
            '{"title":"Connection count: 4","severity":4}'
            '{"title":"Connection count: 4","severity":{"value":"Low"}}'
            '{"title":"Connection count: 4","severity":null,"isActive":null}'
            '{"title":"Connection count: 4","severity":null,"lastUpdatedDateTime":null}'
        )
        foreach ($indicator in $invalid) {
            $context = New-DefenderContext
            $projection = Invoke-IndicatorFixture $context @($indicator)
            $projection.reportedCount | Should -Be 1
            $projection.processedCount | Should -Be 1
            @($projection.indicators).Count | Should -Be 0
            $projection.malformedCount | Should -Be 1
            $projection.incompleteIndicatorCount | Should -Be 0
            $projection.status | Should -BeExactly 'unavailable'
            $context.variables.DefenderIndicatorIssues[0].code | Should -BeExactly 'MalformedNativeRiskIndicator'
        }
    }

    It 'keeps the extended action graph within native bounds and secures every added evidence action' {
        Test-WdlValue $flow
        Test-ActionGraph $actions
        $all = @(Get-AllActions $actions)
        $names = @($all.name)
        @($names | Sort-Object -Unique).Count | Should -Be $names.Count
        foreach ($reference in [regex]::Matches(($flow | ConvertTo-Json -Depth 100), "(?:body|outputs|items)\('([^']+)'\)")) {
            $names | Should -Contain $reference.Groups[1].Value
        }
        $oldNames = @(Get-AllActions $original.properties.definition.actions).name
        foreach ($entry in @($all | Where-Object name -NotIn $oldNames)) {
            if ($entry.action.type -eq 'Compose') {
                @($entry.action.runtimeConfiguration.secureData.properties) -join ',' | Should -BeExactly 'inputs'
            } else {
                $entry.action.runtimeConfiguration.secureData | Should -BeNullOrEmpty
            }
        }
    }
}
