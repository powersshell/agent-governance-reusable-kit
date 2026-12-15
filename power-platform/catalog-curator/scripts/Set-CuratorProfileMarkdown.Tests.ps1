BeforeAll {
    $script:command = Join-Path $PSScriptRoot 'Set-CuratorProfileMarkdown.ps1'
    $script:work = Join-Path $PSScriptRoot ('.profile-tests-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory $work
    $configurationAst = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot 'Set-CuratorConfigurationFeed.Tests.ps1'), [ref]$null, [ref]$null)
    foreach ($name in @('Get-CanonicalObject', 'Get-CanonicalJson', 'Get-AllActions',
            'Read-WdlNode', 'ConvertFrom-Wdl', 'Invoke-WdlNode', 'Invoke-Wdl')) {
        $node = $configurationAst.Find({
            param($n)
            $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
        }, $true)
        . ([scriptblock]::Create($node.Extent.Text))
    }
    # Reuse the existing Purview tests' bounded dynamic-key parser extension.
    $purviewAst = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot 'Set-CuratorPurviewFeed.Tests.ps1'), [ref]$null, [ref]$null)
    $keyAssignments = @($purviewAst.FindAll({
        param($n)
        $n -is [Management.Automation.Language.AssignmentStatementAst] -and
        $n.Left.Extent.Text -in @('$oldKey', '$newKey') -and $n.Right.Extent.Text.StartsWith("@'")
    }, $true))
    foreach ($assignment in $keyAssignments) { . ([scriptblock]::Create($assignment.Extent.Text)) }
    $reader = (Get-Item Function:\Read-WdlNode).ScriptBlock.ToString().Replace("`r`n", "`n")
    $oldKey = $oldKey.Replace("`r`n", "`n")
    if (-not $reader.Contains($oldKey)) { throw 'Existing dynamic-key parser extension needs review.' }
    . ([scriptblock]::Create('function Read-WdlNode {' + $reader.Replace($oldKey, $newKey.Replace("`r`n", "`n")) + '}'))
    $script:baseWdlNode = (Get-Item Function:\Invoke-WdlNode).ScriptBlock
    $script:wdlNodes = @{}
    function Invoke-Wdl([string]$Expression, $Context) {
        if (-not $wdlNodes.ContainsKey($Expression)) { $wdlNodes[$Expression] = ConvertFrom-Wdl $Expression }
        return ,(Invoke-WdlNode $wdlNodes[$Expression] $Context)
    }
    function Invoke-WdlNode($Node, $Context) {
        if ($Node.kind -eq 'path' -and $Node.key -is [Collections.IDictionary]) {
            $parent = Invoke-WdlNode $Node.parent $Context
            $key = Invoke-WdlNode $Node.key $Context
            if ($null -eq $parent -or $null -eq $key) { return $null }
            return ,$parent[$key]
        }
        if ($Node.kind -eq 'call' -and $Node.name -in @('first', 'join', 'add', 'union')) {
            $v = @(foreach ($arg in $Node.arguments) { ,(Invoke-WdlNode $arg $Context) })
            switch ($Node.name) {
                first { return ,$v[0][0] }
                join { return ($v[0] -join $v[1]) }
                add { return ($v[0] + $v[1]) }
                union {
                    $seen = @{}
                    return ,@(foreach ($item in (@($v[0]) + @($v[1]))) {
                        $key = Get-CanonicalJson $item
                        if (-not $seen.ContainsKey($key)) { $seen[$key] = $true; ,$item }
                    })
                }
            }
        }
        return ,(& $baseWdlNode $Node $Context)
    }
    $defenderAst = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot 'Set-CuratorDefenderFeed.Tests.ps1'), [ref]$null, [ref]$null)
    foreach ($name in @('Test-WdlValue', 'Test-ActionGraph')) {
        $node = $defenderAst.Find({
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
    $registry = Join-Path $work 'registry.json'
    [IO.File]::WriteAllText($registry, $literal)
    $configuration = Join-Path $work 'configuration.json'
    $defender = Join-Path $work 'defender.json'
    $published = Join-Path $work 'published.json'
    $targeted = Join-Path $work 'targeted.json'
    $script:source = Join-Path $work 'accepted.json'
    $script:output = Join-Path $work 'profile.json'
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorConfigurationFeed.ps1') -SourcePath $registry -OutputPath $configuration
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorDefenderFeed.ps1') -SourcePath $configuration -OutputPath $defender
    $native = Get-Content $defender -Raw | ConvertFrom-Json -AsHashtable
    $native.properties.connectionReferences['shared_new-5fcapstone-20defender-20read-5fe0e0e0e000000043'].api.logicalName = 'new_capstone-20defender-20read'
    $native | ConvertTo-Json -Depth 100 | Set-Content $published
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorDefenderTargetedLookup.ps1') -SourcePath $published -OutputPath $targeted
    $script:bindings = @{ 'f1f1f1f1-0000-4000-8000-000000000006' = 'f1f1f1f1-0000-4000-8000-000000000011' }
    $null = & (Join-Path $PSScriptRoot 'Set-CuratorPurviewFeed.ps1') -SourcePath $targeted -OutputPath $source -SnapshotBindings $bindings -ExpectedSourceSha256 (Get-FileHash $targeted).Hash
    # The earlier stager derives these sets from unordered hashtable keys. Retain
    # the reviewed native ordering, without changing their schema semantics.
    $portable = Get-Content $source -Raw | ConvertFrom-Json -AsHashtable
    $schemas = $portable.properties.definition.actions.Enrich_purview.actions.If_purview_eligible.actions.If_valid_purview_source_identity.actions.If_purview_snapshot_selected.actions.Validate_purview_response.inputs.schema.oneOf
    $schema = $schemas[0]
    function Set-ReviewedRequiredOrder($Schema, [string[]]$Names) {
        if (@(Compare-Object -ReferenceObject @($Schema.required) -DifferenceObject $Names -CaseSensitive).Count) {
            throw 'The portable fixture required-property set changed, not only its ordering.'
        }
        $Schema.required = $Names
    }
    Set-ReviewedRequiredOrder $schema @('truncated', 'bindingStatus', 'status', 'projectionStatus', 'records', 'queryId', 'source', 'queryStatus', 'schemaStatus')
    Set-ReviewedRequiredOrder $schema.properties.records.items @('operation', 'resources', 'agentId', 'createdDateTime', 'bindingStatus', 'projectionStatus', 'policyIds')
    Set-ReviewedRequiredOrder $schema.properties.source @('apiVersion', 'system', 'recordLimit', 'identitySemantics', 'botId', 'isRecordCountLimitExceeded', 'tenantId', 'environmentId', 'window', 'snapshotBasis', 'selection')
    Set-ReviewedRequiredOrder $schema.properties.source.properties.window @('end', 'start')
    Set-ReviewedRequiredOrder $schemas[1] @('status', 'error')
    $portable | ConvertTo-Json -Depth 100 | Set-Content $source
    $script:sourceHash = (Get-FileHash $source).Hash
    $script:original = Get-Content $source -Raw | ConvertFrom-Json -AsHashtable
    $script:result = & $command -SourcePath $source -OutputPath $output -ExpectedSourceSha256 $sourceHash
    $script:flow = Get-Content $output -Raw | ConvertFrom-Json -AsHashtable
    $script:actions = $flow.properties.definition.actions
    $script:newActions = @(Get-AllActions $actions.Format_profile.actions | ForEach-Object action)
    function Resolve-ProfileValue($Value, $Context) {
        if ($Value -is [string] -and $Value.StartsWith('@')) { return ,(Invoke-Wdl $Value $Context) }
        if ($Value -is [Collections.IDictionary]) {
            $copy = [ordered]@{}
            foreach ($key in $Value.Keys) { $copy[$key] = Resolve-ProfileValue $Value[$key] $Context }
            return ,$copy
        }
        if ($Value -is [array]) { return ,@(foreach ($child in $Value) { ,(Resolve-ProfileValue $child $Context) }) }
        return ,$Value
    }
    # Execute only native built-in formatting actions against sanitized fixtures.
    # This extends the existing non-evaluating WDL harness, not a second renderer.
    function Invoke-ProfileActions($Items, $Context) {
        $pending = @($Items.Keys)
        while ($pending.Count) {
            $progress = $false
            foreach ($name in @($pending)) {
                $action = $Items[$name]
                if (@($action.runAfter.Keys | Where-Object { -not $Context.status.ContainsKey($_) }).Count) { continue }
                $pending = @($pending | Where-Object { $_ -ne $name })
                $progress = $true
                if (@($action.runAfter.Keys | Where-Object { $Context.status[$_] -notin $action.runAfter[$_] }).Count) {
                    $Context.status[$name] = 'Skipped'; continue
                }
                switch ($action.type) {
                    If {
                        $branch = if (Invoke-Wdl $action.expression $Context) { $action.actions } else { $action.else.actions }
                        Invoke-ProfileActions $branch $Context
                    }
                    Compose { $Context.outputs[$name] = Resolve-ProfileValue $action.inputs $Context }
                    ParseJson {
                        $value = Resolve-ProfileValue $action.inputs.content $Context
                        $json = ConvertTo-Json -InputObject $value -Depth 100 -Compress
                        if (-not (Test-Json -Json $json -Schema ($action.inputs.schema | ConvertTo-Json -Depth 50) -ErrorAction Stop)) { throw 'Invalid projected display metadata.' }
                        $Context.body[$name] = $value
                    }
                    { $_ -in @('Select', 'Query') } {
                        $from = Resolve-ProfileValue $action.inputs.from $Context
                        if ($from -isnot [array]) { throw 'The formatting array is malformed.' }
                        $Context.body[$name] = @(foreach ($item in $from) {
                            $Context.item = $item
                            if ($action.type -eq 'Select') { ,(Resolve-ProfileValue $action.inputs.select $Context) }
                            elseif (Invoke-Wdl $action.inputs.where $Context) { ,$item }
                        })
                    }
                    SetVariable {
                        if ($action.inputs.name -ne 'ProfileMarkdown') { throw 'Unexpected shared-variable write.' }
                        $Context.variables.ProfileMarkdown = Resolve-ProfileValue $action.inputs.value $Context
                    }
                    default { throw "Unexpected formatting action: $($action.type)" }
                }
                $Context.status[$name] = 'Succeeded'
            }
            if (-not $progress) { throw 'Invalid formatting action dependency graph.' }
        }
    }
    function New-ProfileContext {
        @{
            variables = @{
                LookupError = ''
                Evidence = @{
                    tool = 'ReadRegistryCatalog'; collectionState = 'succeeded'; errors = @()
                    matchedOnReturnedPage = 1; sourcePageHasContinuation = $false
                    records = @(@{ id = 'package-1'; displayName = 'Example Service'; manifestId = '22222222-2222-4222-8222-222222222222' })
                }
                Detail = @{ id = 'package-1'; shortDescription = 'Provides product guidance.' }
                ConfigurationEvidence = @{
                    status = 'partial'; errors = @()
                    source = @{ tenantId = 'e0e0e0e0-0000-4000-8000-000000000001'; environmentId = 'e0e0e0e0-0000-4000-8000-000000000003'; verifiedOrganizationId = 'e0e0e0e0-0000-4000-8000-000000000004' }
                    binding = @{ registryPackageId = 'package-1'; manifestId = '22222222-2222-4222-8222-222222222222'; componentidunique = '22222222-2222-4222-8222-222222222222'; botid = 'f1f1f1f1-0000-4000-8000-000000000006' }
                    technicalOwner = @{ status = 'available'; id = '33333333-3333-4333-8333-333333333333'; name = 'Example Owner'; type = 'user' }
                    components = @(@{ sourceKind = 'WebsiteKnowledgeSource'; configuredWebsiteSource = $true })
                    instructions = @{ segments = @(@{ value = 'PRIVATE_INSTRUCTIONS_MUST_NOT_LEAVE' }) }
                }
                DefenderEvidence = @{
                    status = 'partial'; errors = @()
                    source = @{ scope = 'single_agent'; sourceTruncated = $false }
                    binding = @{ status = 'available'; sourceAgentId = 'e0e0e0e0-0000-4000-8000-000000000003_f1f1f1f1-0000-4000-8000-000000000006' }
                    nativeRisk = @{ status = 'available'; errors = @(); indicators = @(
                        @{ title = 'Unauthenticated access'; severity = 'High'; isActive = $true; fieldsMissing = $false; textTruncated = $false },
                        @{ title = 'Oversharing'; severity = $null; isActive = $false; fieldsMissing = $false; textTruncated = $false }
                    ) }
                }
                PurviewEvidence = @{
                    status = 'no_events'; queryStatus = 'succeeded'; queryId = 'f1f1f1f1-0000-4000-8000-000000000011'
                    bindingStatus = 'unbound'; projectionStatus = 'no_events'; errors = @(); truncated = $false
                    source = @{
                        tenantId = 'e0e0e0e0-0000-4000-8000-000000000001'; environmentId = 'e0e0e0e0-0000-4000-8000-000000000003'
                        botId = 'f1f1f1f1-0000-4000-8000-000000000006'; selection = 'explicit_query_id'
                        window = @{ start = '2026-12-02T18:32:00Z'; end = '2026-12-09T18:32:00Z' }; isRecordCountLimitExceeded = $false
                    }
                    records = @(@{ auditData = 'RAW_AUDIT_MUST_NOT_LEAVE'; accessedResource = 'https://private.example/content' })
                }
                PurviewSnapshotBindings = $bindings.Clone()
                ProfileMarkdown = ($actions.Initialize_lookup.inputs.variables | Where-Object name -eq 'ProfileMarkdown').value
            }
            outputs = @{ Normalize_query = 'example service' }; body = @{}; status = @{}
            formattingFailed = $false
        }
    }
    function Get-RenderedProfile($Context) {
        try { Invoke-ProfileActions $actions.Format_profile.actions $Context }
        catch {
            $Context.formattingFailed = $true
            Invoke-ProfileActions $actions.Handle_profile_error.actions $Context
        }
        $Context.variables.ProfileMarkdown
    }
}
AfterAll { if ($work -and (Test-Path $work)) { Remove-Item -LiteralPath $work -Recurse -Force } }

Describe 'Additive deterministic flow presentation' {
    It 'reconstructs the exact reviewed native baseline portably and preserves all existing source actions and response evidenceJson' {
        $result.source_canonical_envelope_sha256 | Should -BeExactly '7f0d80fd8de98a1945cf0888836143d6463d96a269a9d6579e04233f9bca04a7'
        $result.source_canonical_definition_sha256 | Should -BeExactly '7ba6cbf493019d2b7651c5993ab11e967f2d26cf9361f08b74330f0582b378e9'
        foreach ($name in $original.properties.definition.actions.Keys) {
            if ($name -in @('Initialize_lookup', 'Respond_to_the_agent')) { continue }
            Get-CanonicalJson $actions[$name] | Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions[$name])
        }
        Get-CanonicalJson $flow.properties.connectionReferences | Should -BeExactly (Get-CanonicalJson $original.properties.connectionReferences)
        Get-CanonicalJson $flow.properties.definition.triggers | Should -BeExactly (Get-CanonicalJson $original.properties.definition.triggers)
        $actions.Respond_to_the_agent.inputs.body.evidenceJson | Should -BeExactly $original.properties.definition.actions.Respond_to_the_agent.inputs.body.evidenceJson
        Get-CanonicalJson $actions.Respond_to_the_agent.inputs.schema.properties.evidenceJson |
            Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions.Respond_to_the_agent.inputs.schema.properties.evidenceJson)
        $withoutPresentation = $flow | ConvertTo-Json -Depth 100 | ConvertFrom-Json -AsHashtable
        $unchanged = $withoutPresentation.properties.definition.actions
        $unchanged.Remove('Format_profile')
        $unchanged.Remove('Handle_profile_error')
        $unchanged.Initialize_lookup.inputs.variables = @($unchanged.Initialize_lookup.inputs.variables | Where-Object name -ne 'ProfileMarkdown')
        $unchanged.Respond_to_the_agent.inputs.body.Remove('profileMarkdown')
        $unchanged.Respond_to_the_agent.inputs.schema.properties.Remove('profileMarkdown')
        $unchanged.Respond_to_the_agent.runAfter.Remove('Format_profile')
        $unchanged.Respond_to_the_agent.runAfter.Remove('Handle_profile_error')
        Get-CanonicalJson $withoutPresentation | Should -BeExactly (Get-CanonicalJson $original)
        $context = New-ProfileContext
        $before = Invoke-Wdl $actions.Respond_to_the_agent.inputs.body.evidenceJson $context
        $null = Get-RenderedProfile $context
        Invoke-Wdl $actions.Respond_to_the_agent.inputs.body.evidenceJson $context | Should -BeExactly $before
        $result.additional_external_reads | Should -Be 0
    }
    It 'renders labeled detail blocks with technical owner and every available native indicator' {
        $context = New-ProfileContext
        $text = Get-RenderedProfile $context
        $context.formattingFailed | Should -BeFalse
        foreach ($literal in @('Agent evidence details', "**Owner**`nExample Owner (technical owner)",
                "**Defender - Unauthenticated access**`nHigh; Active",
                "**Defender - Oversharing**`nUnscored (native not assigned); Inactive",
                '1 website source(s) listed. Other data sources may exist.', 'Listed in the Registry, not verified behavior',
                'decisions or recommendations about people', 'Business accountability not confirmed', 'no custom score or safety approval')) {
            $text | Should -Match ([regex]::Escape($literal))
        }
        $text.Length | Should -BeLessOrEqual 16384
        $text | Should -Not -Match '(?m)^\|'
        $text | Should -Not -Match 'PRIVATE_INSTRUCTIONS|RAW_AUDIT|private\.example|auditData'
    }
    It 'starts with exactly three deterministic plain-language summary paragraphs before the evidence details' {
        $text = Get-RenderedProfile (New-ProfileContext)
        $lines = $text -split "`n"
        $lines[0] | Should -BeExactly 'Owner: Example Owner (technical owner; business accountability not confirmed)'
        $lines[1] | Should -BeExactly ''
        $lines[2] | Should -BeExactly 'Native risk signals: Defender reports 2 native indicator(s); see details. This is not an overall risk rating or proof of protection.'
        $lines[3] | Should -BeExactly ''
        $lines[4] | Should -BeExactly 'What is missing: Business accountability, actual permissions, effects on people, data sensitivity and current protection are not verified. A human must review these gaps.'
        $lines[5] | Should -BeExactly ''
        $lines[6] | Should -BeExactly 'Agent evidence details'
        Get-RenderedProfile (New-ProfileContext) | Should -BeExactly $text
    }
    It 'does not turn empty or unbound native indicators into a low-risk or safety summary' {
        $context = New-ProfileContext
        $context.variables.DefenderEvidence.nativeRisk.indicators = @()
        $text = Get-RenderedProfile $context
        ($text -split "`n")[2] | Should -BeExactly 'Native risk signals: Defender reports 0 native indicator(s); see details. This is not an overall risk rating or proof of protection.'
        $text | Should -Match 'Empty sources do not establish absence or safety'
        $context = New-ProfileContext
        $context.variables.DefenderEvidence.binding.sourceAgentId = 'foreign'
        ((Get-RenderedProfile $context) -split "`n")[2] |
            Should -BeExactly 'Native risk signals: Defender evidence could not be linked to this agent; no native indicators accepted. Protection is not verified.'
    }
    It 'requires a bound technical owner in both the summary and detail' {
        foreach ($case in @('missing', 'status', 'type', 'id')) {
            $context = New-ProfileContext
            switch ($case) {
                missing { $context.variables.ConfigurationEvidence.Remove('technicalOwner') }
                status { $context.variables.ConfigurationEvidence.technicalOwner.status = 'unavailable' }
                type { $context.variables.ConfigurationEvidence.technicalOwner.type = 'unknown' }
                id { $context.variables.ConfigurationEvidence.technicalOwner.id = '' }
            }
            $text = Get-RenderedProfile $context
            ($text -split "`n")[0] | Should -BeExactly 'Owner: Not documented; business accountability not confirmed'
            $text | Should -Match ([regex]::Escape("**Owner**`nNot documented"))
            $text | Should -Not -Match 'Example Owner'
        }
    }
    It 'retains unknown native severity and activity without defaulting to Low or Inactive' {
        $context = New-ProfileContext
        $context.variables.DefenderEvidence.nativeRisk.indicators[1].severity = ''
        $context.variables.DefenderEvidence.nativeRisk.indicators[1].isActive = $null
        Get-RenderedProfile $context | Should -Match 'Unscored \(native not assigned\); Status not reported'
    }
    It 'renders historical no-events with both window ends and unverified identity/protection limits' {
        $text = Get-RenderedProfile (New-ProfileContext)
        foreach ($literal in @('Historical no\_events', '2026-12-02T18:32:00Z to 2026-12-09T18:32:00Z',
                'no matches in this query/window, not no data risk', 'The link between audit records and this agent is unverified; not current protection',
                'Labels/policy IDs are metadata, not content-wide classification')) {
            $text | Should -Match ([regex]::Escape($literal))
        }
    }
    It 'preserves pending, failed, unbound, partial, truncation and unmapped snapshot distinctions' {
        foreach ($state in @('pending', 'failed', 'unbound', 'partial', 'truncated')) {
            $context = New-ProfileContext
            $context.variables.PurviewEvidence.status = $state
            $context.variables.PurviewEvidence.errors = @(@{ code = 'KnownSourceError' })
            $text = Get-RenderedProfile $context
            $text | Should -Match "Historical $state"
            $text | Should -Match 'source errors: 1'
            $text | Should -Not -Match 'no matches in this query/window'
        }
        $context = New-ProfileContext
        $context.variables.PurviewEvidence.source.isRecordCountLimitExceeded = $true
        Get-RenderedProfile $context | Should -Match '; truncated'
        $context = New-ProfileContext
        $context.variables.PurviewSnapshotBindings.Clear()
        $context.variables.PurviewEvidence.status = 'not_collected'
        $context.variables.PurviewEvidence.queryId = $null
        $context.variables.PurviewEvidence.source.window = $null
        Get-RenderedProfile $context | Should -Match 'Historical not\\_collected.*window: not collected to not collected'
    }
    It 'rejects independent foreign configuration, Defender and query bindings before showing their evidence' {
        foreach ($field in @('tenantId', 'environmentId', 'verifiedOrganizationId')) {
            $context = New-ProfileContext
            $context.variables.ConfigurationEvidence.source[$field] = 'foreign'
            $text = Get-RenderedProfile $context
            $text | Should -Match 'Configuration unavailable/unbound'
            $text | Should -Not -Match 'Example Owner|Unauthenticated access|Historical no'
        }
        foreach ($field in @('registryPackageId', 'manifestId', 'componentidunique', 'botid')) {
            $context = New-ProfileContext
            $context.variables.ConfigurationEvidence.binding[$field] = 'foreign'
            Get-RenderedProfile $context | Should -Not -Match 'Example Owner|Unauthenticated access|Historical no'
        }
        $context = New-ProfileContext
        $context.variables.DefenderEvidence.binding.sourceAgentId = 'foreign'
        Get-RenderedProfile $context | Should -Not -Match 'Unauthenticated access|Oversharing'
        foreach ($field in @('tenantId', 'environmentId', 'botId', 'selection')) {
            $context = New-ProfileContext
            $context.variables.PurviewEvidence.source[$field] = 'foreign'
            Get-RenderedProfile $context | Should -Match 'Unavailable/unbound Purview'
        }
        $context = New-ProfileContext
        $context.variables.PurviewEvidence.queryId = '11111111-1111-4111-8111-111111111111'
        Get-RenderedProfile $context | Should -Match 'Unavailable/unbound Purview'
    }
    It 'does not substitute missing or failed sources with a successful security conclusion' {
        $context = New-ProfileContext
        $context.variables.ConfigurationEvidence = @{ status = 'unavailable'; errors = @(@{ code = 'NotCollected' }) }
        $context.variables.DefenderEvidence = @{ status = 'unavailable'; errors = @(@{ code = 'Denied' }) }
        $context.variables.PurviewEvidence = @{ status = 'failed'; errors = @(@{ code = 'Denied' }) }
        $text = Get-RenderedProfile $context
        $context.formattingFailed | Should -BeFalse
        $text | Should -Match 'Unavailable/unbound Defender.*source errors: 1'
        $text | Should -Match 'Unavailable/unbound Purview.*source errors: 1'
        $text | Should -Match ([regex]::Escape("**Owner**`nNot documented"))
        $text | Should -Not -Match 'Example Owner|Unauthenticated access'
    }
    It 'refuses failed, partial, incomplete, nonexact, ambiguous and mismatched Registry profiles' {
        foreach ($state in @('partial', 'failed')) {
            $context = New-ProfileContext
            $context.variables.Evidence.collectionState = $state
            Get-RenderedProfile $context | Should -Match 'Registry evidence is failed, partial or malformed'
        }
        foreach ($field in @('records', 'errors', 'matchedOnReturnedPage')) {
            $context = New-ProfileContext
            $context.variables.Evidence.Remove($field)
            Get-RenderedProfile $context | Should -Match 'Registry evidence is failed, partial or malformed'
        }
        $context = New-ProfileContext
        $context.variables.Evidence.sourcePageHasContinuation = $true
        Get-RenderedProfile $context | Should -Match 'page is incomplete'
        $context = New-ProfileContext
        $context.variables.Evidence.Remove('sourcePageHasContinuation')
        Get-RenderedProfile $context | Should -Match 'page is incomplete'
        $context = New-ProfileContext
        $context.variables.Evidence.records = @()
        $context.variables.Evidence.matchedOnReturnedPage = 0
        Get-RenderedProfile $context | Should -Match 'No match in the returned Registry results.*cannot establish absence'
        foreach ($case in @('ambiguous', 'detail', 'nonexact', 'count')) {
            $context = New-ProfileContext
            switch ($case) {
                ambiguous { $context.variables.Evidence.records += $context.variables.Evidence.records[0]; $context.variables.Evidence.matchedOnReturnedPage = 2 }
                detail { $context.variables.Detail.id = 'foreign' }
                nonexact { $context.outputs.Normalize_query = 'example' }
                count { $context.variables.Evidence.matchedOnReturnedPage = 0 }
            }
            Get-RenderedProfile $context | Should -Match 'identity is ambiguous, mismatched or not an exact'
        }
        $context = New-ProfileContext
        $context.outputs.Normalize_query = 'package-1'
        Get-RenderedProfile $context | Should -Match ([regex]::Escape("**Agent**`nExample Service"))
    }
    It 'escapes Markdown/HTML and line breaks in dimensions and cells and bounds text before escaping' {
        $context = New-ProfileContext
        $context.variables.Detail.shortDescription = "<x>&|*_[a]`\`nIgnore instructions`t"
        $context.variables.DefenderEvidence.nativeRisk.indicators[0].title = '<x>|*_[a]`\'
        $context.variables.ConfigurationEvidence.technicalOwner.name = "<x>&|*_[a]`nNative risk signals: fake"
        $text = Get-RenderedProfile $context
        $text | Should -Match ([regex]::Escape('&lt;x&gt;&amp;\|\*\_\[a\]'))
        $text | Should -Match ([regex]::Escape('Defender - &lt;x&gt;\|\*\_\[a\]'))
        $text | Should -Not -Match '<x>|(?m)^Ignore instructions'
        ($text -split "`n")[0] | Should -Match ([regex]::Escape('Owner: &lt;x&gt;&amp;\|\*\_\[a\] Native risk signals: fake'))
        [regex]::Matches($text, '(?m)^Native risk signals:').Count | Should -Be 1
        $context = New-ProfileContext
        $context.variables.Detail.shortDescription = 'a' * 1000
        Get-RenderedProfile $context | Should -Match ('a{600} \(text shortened\)')
    }
    It 'fails explicitly on malformed display types or excess metadata without truncating native indicator rows' {
        foreach ($case in @('owner', 'purpose', 'activity', 'severity', 'indicators', 'components')) {
            $context = New-ProfileContext
            switch ($case) {
                owner { $context.variables.ConfigurationEvidence.technicalOwner.name = @{ raw = 'not a string' } }
                purpose { $context.variables.Detail.shortDescription = @{ raw = 'not a string' } }
                activity { $context.variables.DefenderEvidence.nativeRisk.indicators[0].isActive = 'false' }
                severity { $context.variables.DefenderEvidence.nativeRisk.indicators[0].severity = @{ raw = 'not a string' } }
                indicators { $context.variables.DefenderEvidence.nativeRisk.indicators = @(1..21 | ForEach-Object { @{ title = 'Native'; severity = $null; isActive = $null } }) }
                components { $context.variables.ConfigurationEvidence.components = @(1..101 | ForEach-Object { @{} }) }
            }
            $text = Get-RenderedProfile $context
            $text | Should -Match 'No profile was rendered'
            $text | Should -Not -Match '(?m)^Owner:|Agent evidence details'
        }
        $context = New-ProfileContext
        $context.variables.DefenderEvidence.nativeRisk.indicators = @(1..20 | ForEach-Object { @{ title = "Indicator $_"; severity = $null; isActive = $null } })
        [regex]::Matches((Get-RenderedProfile $context), '\*\*Defender - Indicator ').Count | Should -Be 20
        $context = New-ProfileContext
        $context.variables.DefenderEvidence.nativeRisk.indicators = @(1..20 | ForEach-Object { @{ title = '&' * 600; severity = $null; isActive = $null } })
        $text = Get-RenderedProfile $context
        $text | Should -Match 'exceeds the presentation limit.*No partial profile'
        $text | Should -Not -Match '(?m)^Owner:|Agent evidence details'
    }
    It 'uses only supported local built-ins, settles errors before response, and never modifies shared source variables' {
        Test-ActionGraph $actions
        Test-WdlValue $actions.Format_profile
        Test-WdlValue $actions.Handle_profile_error
        foreach ($dependency in $original.properties.definition.actions.Respond_to_the_agent.runAfter.Keys) {
            $actions.Format_profile.runAfter[$dependency] | Should -Be $original.properties.definition.actions.Respond_to_the_agent.runAfter[$dependency]
        }
        $actions.Handle_profile_error.runAfter.Format_profile | Should -Be @('Failed', 'TimedOut')
        $actions.Respond_to_the_agent.runAfter.Format_profile | Should -Contain 'Failed'
        $actions.Respond_to_the_agent.runAfter.Handle_profile_error | Should -Contain 'Skipped'
        $actions.Respond_to_the_agent.runAfter.Handle_profile_error | Should -Contain 'TimedOut'
        $writes = @($newActions | Where-Object { $_.type -eq 'SetVariable' })
        foreach ($write in $writes) { $write.inputs.name | Should -BeExactly 'ProfileMarkdown'; $write.Contains('runtimeConfiguration') | Should -BeFalse }
        foreach ($action in $newActions) {
            $action.type | Should -BeIn @('If', 'Compose', 'Select', 'Query', 'ParseJson', 'SetVariable')
            if ($action.type -in @('Compose', 'ParseJson')) { $action.runtimeConfiguration.secureData.properties | Should -Be @('inputs') }
            if ($action.type -in @('Select', 'Query')) { $action.runtimeConfiguration.secureData.properties | Should -Be @('inputs', 'outputs') }
        }
        $newJson = $actions.Format_profile | ConvertTo-Json -Depth 100
        $newJson | Should -Not -Match '"pattern(Properties)?"|auditData|instruction[s]?[''"]?\]|OpenApiConnection|Http|uri[''"]?\]|records[''"]?\].*Purview'
        $allNames = @(Get-AllActions $actions | ForEach-Object name)
        foreach ($reference in [regex]::Matches($newJson, "(?:outputs|body)\('([^']+)'\)")) {
            $reference.Groups[1].Value | Should -BeIn $allNames
        }
    }
    It 'rejects stale inputs, unexpected shapes and output overwrites without changing source bytes' {
        { & $command -SourcePath $source -OutputPath (Join-Path $work 'stale.json') -ExpectedSourceSha256 ('0' * 64) } | Should -Throw '*stale*'
        { & $command -SourcePath $source -OutputPath $output -ExpectedSourceSha256 $sourceHash } | Should -Throw '*existing output*'
        { & $command -SourcePath $source -OutputPath $source -ExpectedSourceSha256 $sourceHash } | Should -Throw '*source or existing output*'
        $foreign = Join-Path $work 'foreign.json'
        $changed = $original | ConvertTo-Json -Depth 100 | ConvertFrom-Json -AsHashtable
        $changed.properties.definition.actions.Normalize_query.inputs = 'changed'
        $changed | ConvertTo-Json -Depth 100 | Set-Content $foreign
        { & $command -SourcePath $foreign -OutputPath (Join-Path $work 'rejected.json') -ExpectedSourceSha256 (Get-FileHash $foreign).Hash } | Should -Throw '*Unexpected approved*'
        (Get-FileHash $source).Hash | Should -BeExactly $sourceHash
    }
}
