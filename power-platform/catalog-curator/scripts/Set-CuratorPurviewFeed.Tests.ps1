BeforeAll {
    $script:command = Join-Path $PSScriptRoot 'Set-CuratorPurviewFeed.ps1'
    $script:work = Join-Path $PSScriptRoot ('.purview-feed-tests-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $work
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
    # Extend only bracket-key parsing for the native dynamic object lookup, reusing
    # the existing tokenizer/parser and non-evaluating WDL evaluator otherwise.
    $reader = $configurationAst.Find({
        param($n)
        $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Read-WdlNode'
    }, $true).Extent.Text.Replace("`r`n", "`n")
    $oldKey = @'
            $key = $Tokens[$Cursor.Value]
            $Cursor.Value++
            if ($Tokens[$Cursor.Value].value -ne ']') { throw 'Expected closing path bracket.' }
            $Cursor.Value++
            $keyValue = if ($key.kind -eq 'number') { [int]$key.value } else {
                $key.value.Substring(1, $key.value.Length - 2).Replace("''", "'")
            }
'@
    $newKey = @'
            $keyValue = if ($Tokens[$Cursor.Value].kind -eq 'name') {
                Read-WdlNode $Tokens $Cursor
            } else {
                $key = $Tokens[$Cursor.Value]
                $Cursor.Value++
                if ($key.kind -eq 'number') { [int]$key.value } else {
                    $key.value.Substring(1, $key.value.Length - 2).Replace("''", "'")
                }
            }
            if ($Tokens[$Cursor.Value].value -ne ']') { throw 'Expected closing path bracket.' }
            $Cursor.Value++
'@
    $oldKey = $oldKey.Replace("`r`n", "`n")
    if (-not $reader.Contains($oldKey)) { throw 'Existing bracket parser changed; review its dynamic-key extension.' }
    . ([scriptblock]::Create($reader.Replace($oldKey, $newKey.Replace("`r`n", "`n"))))
    $literal = $configurationAst.Find({
        param($n)
        $n -is [Management.Automation.Language.StringConstantExpressionAst] -and
        $n.Value.StartsWith('{"properties":{"connectionReferences":')
    }, $true).Value
    $registry = Join-Path $work 'registry.json'
    [IO.File]::WriteAllText($registry, $literal)
    $configuration = Join-Path $work 'configuration.json'
    $defender = Join-Path $work 'defender.json'
    $published = Join-Path $work 'defender-published.json'
    $script:source = Join-Path $work 'advisor-source.json'
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorConfigurationFeed.ps1') -SourcePath $registry -OutputPath $configuration
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorDefenderFeed.ps1') -SourcePath $configuration -OutputPath $defender
    $native = Get-Content $defender -Raw | ConvertFrom-Json -AsHashtable
    $native.properties.connectionReferences['shared_new-5fcapstone-20defender-20read-5fe0e0e0e000000043'].api.logicalName = 'new_capstone-20defender-20read'
    $native | ConvertTo-Json -Depth 100 | Set-Content $published
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorDefenderTargetedLookup.ps1') -SourcePath $published -OutputPath $source
    $script:original = Get-Content $source -Raw | ConvertFrom-Json -AsHashtable
    $script:output = Join-Path $work 'purview.json'
    $script:bindings = @{ 'e0e0e0e0-0000-4000-8000-000000000015' = 'f1f1f1f1-0000-4000-8000-000000000007' }
    $script:result = & $command -SourcePath $source -OutputPath $output -SnapshotBindings $bindings -ExpectedSourceSha256 (Get-FileHash $source).Hash
    $script:flow = Get-Content $output -Raw | ConvertFrom-Json -AsHashtable
    $script:actions = $flow.properties.definition.actions
    $script:gate = $actions.Enrich_purview.actions.If_purview_eligible
    $script:identity = $gate.actions.If_valid_purview_source_identity
    $script:selected = $identity.actions.If_purview_snapshot_selected
    $script:read = $selected.actions
    $script:sourceGate = $read.If_purview_source_matches
    $script:windowGate = $sourceGate.actions.If_purview_window_valid
    $script:recordGate = $windowGate.actions.If_purview_records_bound
    $script:schema = $read.Validate_purview_response.inputs.schema | ConvertTo-Json -Depth 100
    $script:apiName = 'shared_capstone-20purview-20read-5fe0e0e0e000000043-5fe0e0e0e000000044'
    $defenderAst = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot 'Set-CuratorDefenderFeed.Tests.ps1'), [ref]$null, [ref]$null)
    foreach ($name in @('New-DefenderContext', 'Test-WdlValue', 'Test-ActionGraph')) {
        $node = $defenderAst.Find({
            param($n)
            $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
        }, $true)
        . ([scriptblock]::Create($node.Extent.Text))
    }
    $script:baseWdlNode = (Get-Item Function:\Invoke-WdlNode).ScriptBlock
    $script:wdlNodes = @{}
    function Invoke-Wdl([string]$Expression, $Context) {
        if (-not $script:wdlNodes.ContainsKey($Expression)) { $script:wdlNodes[$Expression] = ConvertFrom-Wdl $Expression }
        return ,(Invoke-WdlNode $script:wdlNodes[$Expression] $Context)
    }
    function Invoke-WdlNode($Node, $Context) {
        if ($Node.kind -eq 'path' -and $Node.key -is [Collections.IDictionary]) {
            $parent = Invoke-WdlNode $Node.parent $Context
            $key = Invoke-WdlNode $Node.key $Context
            if ($null -eq $parent) { return $null }
            return ,$parent[$key]
        }
        if ($Node.kind -eq 'call' -and $Node.name -in @('ticks', 'add', 'sub', 'mul', 'last', 'endsWith', 'formatDateTime', 'items', 'range')) {
            $values = @(foreach ($arg in $Node.arguments) { ,(Invoke-WdlNode $arg $Context) })
            switch ($Node.name) {
                'ticks' {
                    $Context.ticksCalls++
                    return ([DateTimeOffset]::Parse($values[0], [Globalization.CultureInfo]::InvariantCulture)).UtcTicks
                }
                'add' { return ([long]$values[0] + [long]$values[1]) }
                'sub' { return ([long]$values[0] - [long]$values[1]) }
                'mul' { return ([long]$values[0] * [long]$values[1]) }
                'last' { return ,$values[0][-1] }
                'endsWith' { return $values[0].EndsWith($values[1], [StringComparison]::OrdinalIgnoreCase) }
                'formatDateTime' { return ([DateTimeOffset]::Parse($values[0], [Globalization.CultureInfo]::InvariantCulture)).ToString($values[1], [Globalization.CultureInfo]::InvariantCulture) }
                'items' { return $Context.loopIndices[$values[0]] }
                'range' { return ,@(for ($i = $values[0]; $i -lt $values[0] + $values[1]; $i++) { $i }) }
            }
        }
        return ,(& $script:baseWdlNode $Node $Context)
    }
    function New-PurviewContext {
        $read = $actions.Enrich_defender.actions.If_defender_eligible.actions.If_valid_defender_source_identity.actions
        $context = New-DefenderContext
        $context.variables.PurviewEvidence = ($actions.Initialize_lookup.inputs.variables |
            Where-Object name -eq 'PurviewEvidence').value | ConvertTo-Json -Depth 50 | ConvertFrom-Json -AsHashtable
        $context.variables.PurviewSnapshotBindings = ($actions.Initialize_lookup.inputs.variables |
            Where-Object name -eq 'PurviewSnapshotBindings').value | ConvertTo-Json -Depth 50 | ConvertFrom-Json -AsHashtable
        $context.readCount = 0
        $context.ticksCalls = 0
        $context.loopIndices = @{}
        return $context
    }
    function Resolve-PurviewProjection($Value, $Context) {
        if ($Value -is [string] -and $Value.StartsWith('@')) { return ,(Invoke-Wdl $Value $Context) }
        if ($Value -is [Collections.IDictionary]) {
            $copy = [ordered]@{}
            foreach ($key in $Value.Keys) { $copy[$key] = Resolve-PurviewProjection $Value[$key] $Context }
            return ,$copy
        }
        return ,$Value
    }
    function Set-PurviewFixtureEvidence($Items, $Context) {
        $compose = @($Items.Keys | Where-Object { $Items[$_].type -eq 'Compose' })[0]
        $Context.outputs[$compose] = Resolve-PurviewProjection $Items[$compose].inputs $Context
        $setter = @($Items.Values | Where-Object type -eq 'SetVariable')[0]
        $Context.variables.PurviewEvidence = Invoke-Wdl $setter.inputs.value $Context
    }
    function Invoke-PurviewMetadataActions($Items, $Context) {
        $done = [Collections.Generic.HashSet[string]]::new()
        while ($done.Count -lt $Items.Count) {
            $ready = @($Items.Keys | Where-Object {
                -not $done.Contains($_) -and @($Items[$_].runAfter.Keys | Where-Object { -not $done.Contains($_) }).Count -eq 0
            })
            if ($ready.Count -eq 0) { throw 'Metadata validation dependency cycle.' }
            foreach ($name in $ready) {
                $action = $Items[$name]
                switch ($action.type) {
                    Compose { $Context.outputs[$name] = Resolve-PurviewProjection $action.inputs $Context }
                    ParseJson {
                        $value = Resolve-PurviewProjection $action.inputs.content $Context
                        $json = ConvertTo-Json -InputObject $value -Depth 100
                        if (-not (Test-Json -Json $json -Schema ($action.inputs.schema | ConvertTo-Json -Depth 100) -ErrorAction SilentlyContinue)) {
                            throw 'Metadata assertion rejected.'
                        }
                        $Context.body[$name] = $value
                    }
                    Query {
                        $Context.body[$name] = @(
                            foreach ($value in (Invoke-Wdl $action.inputs.from $Context)) {
                                $Context.item = $value
                                if (Invoke-Wdl $action.inputs.where $Context) { $value }
                            })
                    }
                    Foreach {
                        foreach ($index in (Invoke-Wdl $action.foreach $Context)) {
                            $Context.loopIndices[$name] = $index
                            Invoke-PurviewMetadataActions $action.actions $Context
                        }
                    }
                    default { throw 'Only local metadata validation actions may run in this fixture.' }
                }
                $null = $done.Add($name)
            }
        }
    }
    function Invoke-PurviewFixture($Context, $Response, [string]$Failure) {
        if (-not (Invoke-Wdl $gate.expression $Context)) { return $Context }
        if (-not (Invoke-Wdl $identity.expression $Context)) {
            Set-PurviewFixtureEvidence $identity.else.actions $Context
            return $Context
        }
        $Context.outputs.Selected_purview_query_id = Invoke-Wdl $identity.actions.Selected_purview_query_id.inputs $Context
        if (-not (Invoke-Wdl $selected.expression $Context)) {
            Set-PurviewFixtureEvidence $selected.else.actions $Context
            return $Context
        }
        $Context.readCount++
        $Context.request = Resolve-PurviewProjection $read.Read_purview_snapshot.inputs.parameters $Context
        if ($Failure -eq 'read') {
            Set-PurviewFixtureEvidence $read.Handle_purview_read_failure.actions $Context
            return $Context
        }
        if (-not (Test-Json -Json (ConvertTo-Json -InputObject $Response -Depth 100) -Schema $schema -ErrorAction SilentlyContinue)) {
            Set-PurviewFixtureEvidence $read.Handle_purview_schema_failure.actions $Context
            return $Context
        }
        $Context.body.Validate_purview_response = $Response
        try { Invoke-PurviewMetadataActions $read.Validate_purview_metadata.actions $Context }
        catch {
            Set-PurviewFixtureEvidence $read.Handle_purview_metadata_failure.actions $Context
            return $Context
        }
        if (-not (Invoke-Wdl $sourceGate.expression $Context)) {
            Set-PurviewFixtureEvidence $sourceGate.else.actions $Context
        } elseif (-not (Invoke-Wdl $windowGate.expression $Context)) {
            Set-PurviewFixtureEvidence $windowGate.else.actions $Context
        } else {
            $Context.body.Filter_unsafe_purview_records = @(
                foreach ($row in (Invoke-Wdl $windowGate.actions.Filter_unsafe_purview_records.inputs.from $Context)) {
                    $Context.item = $row
                    if (Invoke-Wdl $windowGate.actions.Filter_unsafe_purview_records.inputs.where $Context) { $row }
                })
            if (Invoke-Wdl $recordGate.expression $Context) {
                Set-PurviewFixtureEvidence $recordGate.actions $Context
            } else { Set-PurviewFixtureEvidence $recordGate.else.actions $Context }
        }
        return $Context
    }
    function New-PurviewResponse([string]$Status = 'no_events') {
        $context = New-PurviewContext
        $response = @{
            status = $Status; queryId = 'f1f1f1f1-0000-4000-8000-000000000007'; queryStatus = 'succeeded'
            source = @{
                system = 'Microsoft Purview Audit'; apiVersion = 'v1.0'
                tenantId = 'e0e0e0e0-0000-4000-8000-000000000001'; environmentId = 'e0e0e0e0-0000-4000-8000-000000000003'
                botId = $context.variables.ConfigurationEvidence.binding.botid
                window = @{ start = '2026-12-01T19:00:00Z'; end = '2026-12-08T19:00:00Z' }
                selection = 'explicit_query_id'
                snapshotBasis = 'Saved historical audit-query window; not current protection.'
                isRecordCountLimitExceeded = $false; recordLimit = 50; identitySemantics = 'candidate_not_native_verified'
            }
            schemaStatus = 'not_observed'; projectionStatus = 'empty_window'; bindingStatus = 'unbound'
            truncated = $false; records = @(); processedCount = 0; unboundCount = 0; unsupportedCount = 0
        }
        if ($Status -eq 'pending') {
            $response.queryStatus = 'running'; $response.projectionStatus = 'not_collected'; $response.bindingStatus = 'not_observed'
            foreach ($key in @('processedCount', 'unboundCount', 'unsupportedCount')) { $response.Remove($key) }
        } elseif ($Status -in @('available', 'partial', 'truncated')) {
            $response.records = @(@{
                operation = 'CopilotInteraction'; createdDateTime = '2026-12-07T18:00:00Z'
                agentId = 'CopilotStudio.CustomEngine.' + $response.source.botId
                bindingStatus = 'candidate_exact_match'; projectionStatus = 'metadata_only'
                resources = @(@{ sensitivityLabelId = $response.queryId; action = 'Read'; status = 'Success'; policyIds = @($response.queryId) })
                policyIds = @($response.queryId)
            })
            $response.schemaStatus = 'supported_projection_only'; $response.projectionStatus = 'metadata_only'
            $response.bindingStatus = 'candidate_exact_match'; $response.processedCount = 1
            if ($Status -eq 'truncated') { $response.truncated = $true; $response.source.isRecordCountLimitExceeded = $true }
            if ($Status -eq 'partial') { $response.unsupportedCount = 1 }
        } elseif ($Status -eq 'unbound') {
            $response.processedCount = 1; $response.unboundCount = 1
            $response.schemaStatus = 'supported_projection_only'; $response.projectionStatus = 'no_bound_records'
        }
        return $response
    }
}
AfterAll {
    if ($work -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force }
}

Describe 'Offline Advisor Purview snapshot feed' {
    It 'rebuilds the exact native canonical baseline and preserves all existing behavior except additive attachment/dependencies' {
        $result.canonical_source_sha256 | Should -BeExactly '874be684de23402ee8edc8330214b0ca42e4a9b985fb80975b5d6219b5c9733c'
        $result.cloud_write | Should -BeFalse
        foreach ($name in $original.properties.definition.actions.Keys) {
            if ($name -in @('Initialize_lookup', 'Respond_to_the_agent')) { continue }
            Get-CanonicalJson $actions[$name] | Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions[$name])
        }
        $initial = Get-CanonicalObject $actions.Initialize_lookup
        $initial.inputs.variables = @($initial.inputs.variables | Where-Object name -NotIn @('PurviewEvidence', 'PurviewSnapshotBindings'))
        Get-CanonicalJson $initial | Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions.Initialize_lookup)
        $oldResponse = $original.properties.definition.actions.Respond_to_the_agent
        $response = Get-CanonicalObject $actions.Respond_to_the_agent
        $response.inputs.body.evidenceJson = $response.inputs.body.evidenceJson.Replace(
            "setProperty(setProperty(variables('ConfigurationEvidence'),'security',variables('DefenderEvidence')),'purview',variables('PurviewEvidence'))",
            "setProperty(variables('ConfigurationEvidence'),'security',variables('DefenderEvidence'))")
        $response.runAfter.Remove('Enrich_purview'); $response.runAfter.Remove('Handle_purview_error')
        Get-CanonicalJson $response | Should -BeExactly (Get-CanonicalJson $oldResponse)
        $refs = Get-CanonicalObject $flow.properties.connectionReferences
        $refs.Remove($apiName)
        Get-CanonicalJson $refs | Should -BeExactly (Get-CanonicalJson $original.properties.connectionReferences)
        Get-CanonicalJson $flow.properties.definition.triggers | Should -BeExactly (Get-CanonicalJson $original.properties.definition.triggers)
        Get-CanonicalJson $flow.properties.definition.parameters | Should -BeExactly (Get-CanonicalJson $original.properties.definition.parameters)
    }
    It 'pins source shape/hash, produces deterministic new output and refuses overwrite/stale/modified baselines' {
        $again = Join-Path $work 'again.json'
        (& $command -SourcePath $source -OutputPath $again -SnapshotBindings $bindings).output_sha256 | Should -BeExactly $result.output_sha256
        foreach ($path in @($source, $output)) {
            { & $command -SourcePath $source -OutputPath $path -SnapshotBindings $bindings } | Should -Throw '*separate, new file*'
        }
        $refused = Join-Path $work 'refused.json'
        { & $command -SourcePath $source -OutputPath $refused -SnapshotBindings $bindings -ExpectedSourceSha256 ('0' * 64) } | Should -Throw '*source is stale*'
        $altered = Get-Content $source -Raw | ConvertFrom-Json -AsHashtable
        $altered.properties.definition.actions.Enrich_defender.actions.If_defender_eligible.expression = '@true'
        $alteredPath = Join-Path $work 'altered.json'
        $altered | ConvertTo-Json -Depth 100 | Set-Content $alteredPath
        { & $command -SourcePath $alteredPath -OutputPath $refused -SnapshotBindings $bindings } | Should -Throw '*approved December 9*'
        Test-Path $refused | Should -BeFalse
    }
    It 'requires explicit canonical nonzero lowercase UUID bindings and bounds the independent configuration at fifty' {
        $parameter = (Get-Command $command).Parameters.SnapshotBindings
        @($parameter.Attributes | Where-Object { $_ -is [Management.Automation.ParameterAttribute] })[0].Mandatory | Should -BeTrue
        $zero = '00000000-0000-0000-0000-000000000000'
        $bot = @($bindings.Keys)[0]
        $query = $bindings[$bot]
        $badMaps = @(
            @{ 'not-a-bot' = $query }, @{ $bot.ToUpperInvariant() = $query },
            @{ $bot = $query.ToUpperInvariant() }, @{ $zero = $query }, @{ $bot = $zero },
            @{ $bot = $null }, @{ $bot = @($query) }, @{ $bot = 4 },
            @{ $bot = "$query " }, @{ "e0e0e0e0-0000-4000-8000-000000000003`_$bot" = $query }
        )
        $many = @{}
        foreach ($i in 1..51) {
            $many[('00000000-0000-0000-0001-{0:D12}' -f $i)] = ('00000000-0000-0000-0002-{0:D12}' -f $i)
        }
        $badMaps += $many
        $rejected = Join-Path $work 'bad-map.json'
        foreach ($map in $badMaps) {
            { & $command -SourcePath $source -OutputPath $rejected -SnapshotBindings $map } | Should -Throw '*SnapshotBindings*'
            Test-Path $rejected | Should -BeFalse
        }
        $many.Remove('00000000-0000-0000-0001-000000000051')
        foreach ($map in @(@{}, $many)) {
            $path = Join-Path $work ('bindings-' + $map.Count + '.json')
            $null = & $command -SourcePath $source -OutputPath $path -SnapshotBindings $map
            $draft = Get-Content $path -Raw | ConvertFrom-Json -AsHashtable
            $stored = ($draft.properties.definition.actions.Initialize_lookup.inputs.variables |
                Where-Object name -eq 'PurviewSnapshotBindings').value
            Get-CanonicalJson $stored | Should -BeExactly (Get-CanonicalJson $map)
        }
    }
    It 'uses identical identity gates and one secured non-retrying eight-second mapped direct-read action' {
        $nativeGate = $original.properties.definition.actions.Enrich_defender.actions.If_defender_eligible
        $gate.expression | Should -BeExactly $nativeGate.expression
        $identity.expression | Should -BeExactly $nativeGate.actions.If_valid_defender_source_identity.expression
        Get-CanonicalJson $actions.Enrich_purview.runAfter | Should -BeExactly (Get-CanonicalJson $actions.Enrich_defender.runAfter)
        @((Get-AllActions $actions.Enrich_purview.actions) | Where-Object { $_.action.type -eq 'OpenApiConnection' }).Count | Should -Be 1
        $read.Read_purview_snapshot.inputs.host.operationId | Should -BeExactly 'ReadAgentAuditQuery'
        $read.Read_purview_snapshot.inputs.host.connectionName | Should -BeExactly $apiName
        $read.Read_purview_snapshot.limit.timeout | Should -BeExactly 'PT8S'
        $read.Read_purview_snapshot.inputs.retryPolicy.type | Should -BeExactly 'none'
        $flow.properties.connectionReferences[$apiName].connection.connectionReferenceLogicalName | Should -BeExactly 'cap_CuratorPurviewRead'
        $ctx = Invoke-PurviewFixture (New-PurviewContext) (New-PurviewResponse)
        $ctx.readCount | Should -Be 1
        $ctx.request.Keys.Count | Should -Be 3
        $ctx.request.'body/environmentId' | Should -BeExactly 'e0e0e0e0-0000-4000-8000-000000000003'
        $ctx.request.'body/botId' | Should -BeExactly $ctx.variables.ConfigurationEvidence.binding.botid
        $ctx.request.'body/queryId' | Should -BeExactly $bindings[$ctx.request.'body/botId']
        $envelope = Invoke-Wdl $actions.Respond_to_the_agent.inputs.body.evidenceJson $ctx | ConvertFrom-Json -AsHashtable
        $envelope.configurationEvidence.purview.status | Should -BeExactly 'no_events'
        Get-CanonicalJson $envelope.configurationEvidence.security | Should -BeExactly (Get-CanonicalJson $ctx.variables.DefenderEvidence)
        $upper = New-PurviewContext
        $upper.variables.ConfigurationEvidence.binding.botid = $upper.variables.ConfigurationEvidence.binding.botid.ToUpperInvariant()
        $actual = Invoke-PurviewFixture $upper (New-PurviewResponse)
        $actual.request.'body/botId' | Should -BeExactly $ctx.request.'body/botId'
    }
    It 'does not read for ambiguous, partial-name, foreign environment/organization or unbound package/manifest inputs' {
        $contexts = @()
        $ctx = New-PurviewContext; $ctx.variables.Evidence.matchedOnReturnedPage = 2; $contexts += $ctx
        $ctx = New-PurviewContext; $ctx.outputs.Normalize_query = 'product'; $contexts += $ctx
        $ctx = New-PurviewContext; $ctx.variables.ConfigurationEvidence.source.environmentId = '11111111-1111-1111-1111-111111111111'; $contexts += $ctx
        $ctx = New-PurviewContext; $ctx.variables.ConfigurationEvidence.source.verifiedOrganizationId = '11111111-1111-1111-1111-111111111111'; $contexts += $ctx
        $ctx = New-PurviewContext; $ctx.variables.ConfigurationEvidence.binding.registryPackageId = 'other'; $contexts += $ctx
        $ctx = New-PurviewContext; $ctx.variables.ConfigurationEvidence.binding.manifestId = '11111111-1111-1111-1111-111111111111'; $contexts += $ctx
        foreach ($ctx in $contexts) {
            $actual = Invoke-PurviewFixture $ctx (New-PurviewResponse)
            $actual.readCount | Should -Be 0
            $actual.variables.PurviewEvidence.errors[0].code | Should -BeExactly 'PurviewNotEligible'
        }
        foreach ($bad in @('00000000-0000-0000-0000-000000000000', "f1f1f1f1-0000-4000-8000-000000000006' OR true", 'not-a-guid')) {
            $ctx = New-PurviewContext; $ctx.variables.ConfigurationEvidence.binding.botid = $bad
            $actual = Invoke-PurviewFixture $ctx (New-PurviewResponse)
            $actual.readCount | Should -Be 0
            $actual.variables.PurviewEvidence.errors[0].code | Should -BeExactly 'InvalidPurviewSourceIdentity'
        }
    }
    It 'returns explicit not-collected evidence for unmapped agents without substituting a foreign binding or reading anything' {
        $bot = (New-PurviewContext).variables.ConfigurationEvidence.binding.botid
        foreach ($map in @(@{}, @{ '11111111-1111-1111-1111-111111111111' = '22222222-2222-2222-2222-222222222222' })) {
            $context = New-PurviewContext
            $context.variables.PurviewSnapshotBindings = $map
            $actual = Invoke-PurviewFixture $context $null
            $actual.readCount | Should -Be 0
            $evidence = $actual.variables.PurviewEvidence
            $evidence.status | Should -BeExactly 'not_collected'
            $evidence.errors[0].code | Should -BeExactly 'PurviewSnapshotNotCollected'
            $evidence.source.botId | Should -BeExactly $bot
            $evidence.source.selection | Should -BeExactly 'explicit_query_id'
            $evidence.source.window | Should -BeNullOrEmpty
            $evidence.source.identitySemantics | Should -BeExactly 'candidate_not_native_verified'
            $evidence.records.Count | Should -Be 0
            @($evidence.Keys) | Should -Not -Contain 'queryId'
            Get-CanonicalJson $actual.variables.PurviewSnapshotBindings | Should -BeExactly (Get-CanonicalJson $map)
        }
        $context = New-PurviewContext
        $context.variables.PurviewSnapshotBindings[$bot] = '22222222-2222-2222-2222-222222222222'
        $response = New-PurviewResponse
        $response.queryId = $context.variables.PurviewSnapshotBindings[$bot]
        $actual = Invoke-PurviewFixture $context $response
        $actual.request.'body/queryId' | Should -BeExactly $response.queryId
        $actual.variables.PurviewEvidence.queryId | Should -BeExactly $response.queryId
        $actual.variables.PurviewEvidence.source.selection | Should -BeExactly 'explicit_query_id'
    }
    It 'preserves pending, empty, unbound, partial, truncated and populated historical candidate snapshots without risk inference' {
        foreach ($state in @('pending', 'no_events', 'unbound', 'partial', 'truncated', 'available')) {
            $response = New-PurviewResponse $state
            $actual = (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence
            $actual.status | Should -BeExactly $state
            $actual.source.window | ConvertTo-Json -Compress | Should -BeExactly ($response.source.window | ConvertTo-Json -Compress)
            $actual.source.identitySemantics | Should -BeExactly 'candidate_not_native_verified'
            $actual.source.snapshotBasis | Should -Match 'historical.*not current protection'
            $actual.records.Count | Should -Be $response.records.Count
            @($actual.errors).Count | Should -Be 0
            ($actual | ConvertTo-Json -Depth 50) | Should -Not -Match 'riskScore|overallRisk|protectionVerified|DO-NOT-RETURN'
        }
        $response = New-PurviewResponse truncated
        $response.records = @(); $response.processedCount = 0
        $response.schemaStatus = 'not_observed'; $response.projectionStatus = 'empty_page_incomplete'; $response.bindingStatus = 'unbound'
        $actual = (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence
        $actual.status | Should -BeExactly 'truncated'
        $actual.source.isRecordCountLimitExceeded | Should -BeTrue
        $actual.records.Count | Should -Be 0
    }
    It 'keeps sanitized native direct-read failures explicit instead of no-events or fallback success' {
        foreach ($failure in @(@{ status = 'denied'; error = @{ code = 'PurviewAccessDenied' } },
            @{ status = 'failed'; error = @{ code = 'PurviewQueryBindingRejected' } },
            @{ status = 'absent'; error = @{ code = 'PurviewSourceAbsent' } })) {
            $actual = (Invoke-PurviewFixture (New-PurviewContext) $failure).variables.PurviewEvidence
            $actual.status | Should -BeExactly $failure.status
            $actual.errors[0].code | Should -BeExactly $failure.error.code
        }
        $actual = (Invoke-PurviewFixture (New-PurviewContext) $null -Failure read).variables.PurviewEvidence
        $actual.status | Should -BeExactly 'failed'
        $actual.errors[0].code | Should -BeExactly 'PurviewReadFailed'
        $response = New-PurviewResponse pending
        $response.status = 'failed'; $response.queryStatus = 'failed'; $response.error = @{ code = 'PurviewQueryFailed' }
        $actual = (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence
        $actual.status | Should -BeExactly 'failed'
        $actual.errors[0].code | Should -BeExactly 'PurviewQueryFailed'
    }
    It 'rejects unexpected/private properties, unbounded strings and malformed or foreign envelopes without forwarding content' {
        $responses = @($null, @{}, @{ status = 'failed'; error = @{ code = 'DO-NOT-RETURN' } })
        $response = New-PurviewResponse; $response.raw = 'DO-NOT-RETURN'; $responses += $response
        $response = New-PurviewResponse; $response.source.userName = 'DO-NOT-RETURN'; $responses += $response
        $response = New-PurviewResponse available; $response.records[0].auditData = @{ prompt = 'DO-NOT-RETURN' }; $responses += $response
        $response = New-PurviewResponse available; $response.records[0].resources[0].resourceUrl = 'DO-NOT-RETURN'; $responses += $response
        $response = New-PurviewResponse available; $response.records[0].resources[0].action = 'DO-NOT-RETURN'; $responses += $response
        $response = New-PurviewResponse; $response.source.selection = 'exact_name_server_filter_orderby_top_unverified'; $responses += $response
        foreach ($response in $responses) {
            $actual = (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence
            $actual.status | Should -BeExactly 'failed'
            $actual.errors[0].code | Should -BeExactly 'PurviewResponseMalformed'
            ($actual | ConvertTo-Json -Depth 50) | Should -Not -Match 'DO-NOT-RETURN'
        }
        foreach ($key in @('tenantId', 'environmentId', 'botId')) {
            $response = New-PurviewResponse; $response.source[$key] = $response.queryId
            $actual = (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence
            $actual.errors[0].code | Should -BeExactly 'PurviewReturnedSourceIdentityMismatch'
        }
        $response = New-PurviewResponse
        $response.queryId = '11111111-1111-1111-1111-111111111111'
        $actual = (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence
        $actual.errors[0].code | Should -BeExactly 'PurviewReturnedSourceIdentityMismatch'
    }
    It 'enforces record/resource/policy/count maxima and independent record identity/window and query-limit semantics' {
        $response = New-PurviewResponse available
        $response.records = @(1..50 | ForEach-Object { $response.records[0] })
        $response.records[0].resources = @(1..10 | ForEach-Object { @{ sensitivityLabelId = $response.queryId; policyIds = @(1..10 | ForEach-Object { $response.queryId }) } })
        $response.records[0].policyIds = @(1..10 | ForEach-Object { $response.queryId })
        $response.processedCount = 50
        Test-Json -Json (ConvertTo-Json -InputObject $response -Depth 100) -Schema $schema | Should -BeTrue
        $response.records[0].resources = @(); $response.records[0].policyIds = @()
        (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence.status | Should -BeExactly 'available'
        $response = New-PurviewResponse available
        $response.records[0].resources = @(1..10 | ForEach-Object { @{ sensitivityLabelId = $response.queryId } })
        $response.records[0].policyIds = @(1..10 | ForEach-Object { $response.queryId })
        (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence.status | Should -BeExactly 'available'
        $response = New-PurviewResponse available
        $response.records[0].resources[0].policyIds = @(1..10 | ForEach-Object { $response.queryId })
        (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence.status | Should -BeExactly 'available'
        $invalid = @()
        $r = New-PurviewResponse available; $r.records = @(1..51 | ForEach-Object { $r.records[0] }); $invalid += $r
        $r = New-PurviewResponse available; $r.records[0].resources = @(1..11 | ForEach-Object { $r.records[0].resources[0] }); $invalid += $r
        $r = New-PurviewResponse available; $r.records[0].policyIds = @(1..11 | ForEach-Object { $r.queryId }); $invalid += $r
        $r = New-PurviewResponse available; $r.processedCount = 51; $invalid += $r
        $r = New-PurviewResponse available; $r.records[0].resources[0].policyIds = @(1..11 | ForEach-Object { $r.queryId }); $invalid += $r
        foreach ($r in $invalid) {
            (Invoke-PurviewFixture (New-PurviewContext) $r).variables.PurviewEvidence.errors[0].code | Should -BeExactly 'PurviewResponseMalformed'
        }
        $invalid = @()
        $r = New-PurviewResponse available; $r.records[0].agentId = 'CopilotStudio.CustomEngine.' + $r.queryId; $invalid += $r
        $r = New-PurviewResponse available; $r.records[0].createdDateTime = '2026-11-01T12:00:00Z'; $invalid += $r
        $r = New-PurviewResponse available; $r.processedCount = 0; $invalid += $r
        $r = New-PurviewResponse available; $r.source.isRecordCountLimitExceeded = $true; $invalid += $r
        foreach ($r in $invalid) {
            (Invoke-PurviewFixture (New-PurviewContext) $r).variables.PurviewEvidence.errors[0].code | Should -BeExactly 'PurviewRecordProjectionRejected'
        }
        $r = New-PurviewResponse; $r.source.window.end = '2026-12-08T19:00:00.0000001Z'
        (Invoke-PurviewFixture (New-PurviewContext) $r).variables.PurviewEvidence.errors[0].code | Should -BeExactly 'PurviewSnapshotWindowRejected'
        $r = New-PurviewResponse; $r.source.window.end = '2026-12-09T19:00:00Z'
        (Invoke-PurviewFixture (New-PurviewContext) $r).variables.PurviewEvidence.errors[0].code | Should -BeExactly 'PurviewSnapshotWindowRejected'
    }
    It 'generates no unsupported schema patterns and rejects malformed nested UUIDs before exposing evidence' {
        function Assert-NoSchemaPattern($Value) {
            if ($Value -is [Collections.IDictionary]) {
                foreach ($key in $Value.Keys) {
                    $key | Should -Not -BeIn @('pattern', 'patternProperties')
                    Assert-NoSchemaPattern $Value[$key]
                }
            } elseif ($Value -is [array]) { foreach ($child in $Value) { Assert-NoSchemaPattern $child } }
        }
        foreach ($entry in @(Get-AllActions $actions | Where-Object { $_.action.type -eq 'ParseJson' })) {
            Assert-NoSchemaPattern $entry.action.inputs.schema
        }
        foreach ($bad in @('00000000-0000-0000-0000-000000000000', 'zzzzzzzz-zzzz-zzzz-zzzz-zzzzzzzzzzzz',
            'f1f1f1f-10000-4000-8000-000000000007', 'F1F1F1F1-0000-4000-8000-000000000007')) {
            foreach ($target in @('label', 'resourcePolicy', 'recordPolicy')) {
                $response = New-PurviewResponse available
                switch ($target) {
                    label { $response.records[0].resources[0].sensitivityLabelId = $bad }
                    resourcePolicy { $response.records[0].resources[0].policyIds = @($bad) }
                    recordPolicy { $response.records[0].policyIds = @($bad) }
                }
                $actual = Invoke-PurviewFixture (New-PurviewContext) $response
                $actual.variables.PurviewEvidence.status | Should -BeExactly 'failed'
                $actual.variables.PurviewEvidence.errors[0].code | Should -BeExactly 'PurviewMetadataMalformed'
                $actual.variables.PurviewEvidence.records.Count | Should -Be 0
                $actual.ticksCalls | Should -Be 0
            }
        }
    }
    It 'rejects malformed or non-UTC dates before ticks and retains valid UTC fractional historical snapshots' {
        foreach ($bad in @('2026-12-07T18:00:00+01:00', '2026-12-07T25:00:00Z',
            '2026-02-31T18:00:00Z', '2026-12-07T18:00:00.12345678Z', '2026-12-07 18:00:00Z')) {
            foreach ($target in @('window', 'record')) {
                $response = New-PurviewResponse available
                if ($target -eq 'window') { $response.source.window.start = $bad }
                else { $response.records[0].createdDateTime = $bad }
                $actual = Invoke-PurviewFixture (New-PurviewContext) $response
                $actual.variables.PurviewEvidence.errors[0].code | Should -BeIn @('PurviewMetadataMalformed', 'PurviewResponseMalformed')
                $actual.variables.PurviewEvidence.records.Count | Should -Be 0
                $actual.ticksCalls | Should -Be 0
            }
        }
        $response = New-PurviewResponse available
        $response.source.window.start = '2026-12-01T19:00:00.1234567+00:00'
        $response.source.window.end = '2026-12-08T19:00:00.1234567+00:00'
        $response.records[0].createdDateTime = '2026-12-07T18:00:00.1Z'
        (Invoke-PurviewFixture (New-PurviewContext) $response).variables.PurviewEvidence.status | Should -BeExactly 'available'
    }
    It 'keeps dependencies/references/native depth valid, secures added data actions and writes only independent Purview state' {
        Test-WdlValue $flow
        Test-ActionGraph $actions
        $all = @(Get-AllActions $actions)
        $names = @($all.name)
        @($names | Sort-Object -Unique).Count | Should -Be $names.Count
        $names.Count | Should -BeLessOrEqual 500
        foreach ($reference in [regex]::Matches(($flow | ConvertTo-Json -Depth 100), "(?:body|outputs|items)\('([^']+)'\)")) {
            $names | Should -Contain $reference.Groups[1].Value
        }
        $oldNames = @(Get-AllActions $original.properties.definition.actions).name
        foreach ($entry in @($all | Where-Object name -NotIn $oldNames)) {
            if ($entry.action.type -eq 'SetVariable') {
                $entry.action.inputs.name | Should -BeExactly 'PurviewEvidence'
                $entry.action.ContainsKey('runtimeConfiguration') | Should -BeFalse
            } elseif ($entry.action.type -in @('Compose', 'ParseJson')) {
                $entry.action.runtimeConfiguration.secureData.properties | Should -Be @('inputs')
            } elseif ($entry.action.type -in @('OpenApiConnection', 'Query')) {
                $entry.action.runtimeConfiguration.secureData.properties | Should -Be @('inputs', 'outputs')
            }
        }
        $actions.Respond_to_the_agent.runAfter.Enrich_purview | Should -Be @('Succeeded', 'Failed', 'TimedOut', 'Skipped')
        $actions.Handle_purview_error.runAfter.Enrich_purview | Should -Be @('Failed', 'TimedOut')
        $ctx = New-PurviewContext
        Set-PurviewFixtureEvidence $actions.Handle_purview_error.actions $ctx
        $ctx.variables.PurviewEvidence.status | Should -BeExactly 'failed'
        $ctx.variables.PurviewEvidence.errors[0].code | Should -BeExactly 'PurviewEnrichmentFailed'
    }
}
