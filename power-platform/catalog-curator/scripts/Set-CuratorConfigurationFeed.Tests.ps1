BeforeAll {
    $script:command = Join-Path $PSScriptRoot 'Set-CuratorConfigurationFeed.ps1'
    $script:work = Join-Path $PSScriptRoot ('.configuration-feed-tests-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $work
    # Self-contained copy of the approved original; no ignored sync directory or tenant is required.
    $script:approvedJson = @'
{"properties":{"connectionReferences":{"shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043":{"api":{"name":"shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043","logicalName":"new_capstone-20registry-20read"},"connection":{"connectionReferenceLogicalName":"cap_CapstoneCuratorRegistryRead"},"runtimeSource":"embedded"}},"definition":{"metadata":{"defaultToEmbeddedConnections":true},"$schema":"https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#","contentVersion":"1.0.0.0","parameters":{"$authentication":{"defaultValue":{},"type":"SecureObject"},"$connections":{"defaultValue":{},"type":"Object"}},"triggers":{"manual":{"metadata":{"operationMetadataId":"f1f1f1f1-0000-4000-8000-000000000012"},"type":"Request","kind":"Skills","inputs":{"schema":{"type":"object","properties":{"text":{"title":"query","type":"string","x-ms-content-hint":"TEXT","x-ms-dynamically-added":true}},"required":["text"]}}}},"actions":{"Initialize_lookup":{"runAfter":{},"type":"InitializeVariable","inputs":{"variables":[{"name":"Evidence","type":"object","value":{"tool":"ReadRegistryCatalog","sourceApi":"/v1.0/copilot/admin/catalog/packages","collectionState":"failed","coverageStatus":"unknown","deployedAgentCoverageStatus":"unknown","records":[],"detail":null,"errors":[{"code":"RegistryLookupFailed"}]}},{"name":"Detail","type":"object","value":{}},{"name":"LookupError","type":"string","value":""}]}},"Normalize_query":{"runAfter":{"Initialize_lookup":["Succeeded"]},"type":"Compose","inputs":"@toLower(trim(coalesce(triggerBody()?['text'],'')))"},"Search_registry":{"actions":{"If_valid_candidate_page":{"actions":{"Candidate_page":{"runAfter":{},"type":"Compose","inputs":"@if(equals(outputs('Normalize_query'),'catalog candidates'),1,int(last(split(outputs('Normalize_query'),' '))))"},"Read_candidate_inventory":{"runAfter":{"Candidate_page":["Succeeded"]},"limit":{"timeout":"PT35S"},"type":"OpenApiConnection","inputs":{"host":{"apiId":"/providers/Microsoft.PowerApps/apis/shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043","operationId":"ListRegistryPackages","connectionName":"shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043"},"retryPolicy":{"type":"none"}}},"Filter_approval_or_org_publication":{"runAfter":{"Read_candidate_inventory":["Succeeded"]},"type":"Query","inputs":{"from":"@body('Read_candidate_inventory')?['value']","where":"@or(and(equals(item()?['requestType'],'publish'),equals(item()?['requestStatus'],'approved')),equals(toLower(coalesce(item()?['type'],'')),'lob'),equals(toLower(coalesce(item()?['type'],'')),'custom'))"}},"Select_approval_identities":{"runAfter":{"Filter_approval_or_org_publication":["Succeeded"]},"type":"Select","inputs":{"from":"@body('Filter_approval_or_org_publication')","select":"@toLower(trim(coalesce(item()?['agentIdentityId'],'')))"}},"Filter_unlinked_lifecycle_rows":{"runAfter":{"Select_approval_identities":["Succeeded"]},"type":"Query","inputs":{"from":"@body('Read_candidate_inventory')?['value']","where":"@and(empty(toLower(trim(coalesce(item()?['agentIdentityId'],'')))),or(equals(toLower(coalesce(item()?['type'],'')),'shared'),equals(toLower(coalesce(item()?['type'],'')),'lob'),equals(toLower(coalesce(item()?['type'],'')),'custom'),and(equals(item()?['requestType'],'publish'),equals(item()?['requestStatus'],'approved'))))"}},"Filter_shared_candidates":{"runAfter":{"Filter_unlinked_lifecycle_rows":["Succeeded"]},"type":"Query","inputs":{"from":"@body('Read_candidate_inventory')?['value']","where":"@and(equals(toLower(coalesce(item()?['type'],'')),'shared'),not(empty(toLower(trim(coalesce(item()?['agentIdentityId'],''))))),not(empty(item()?['id'])),not(contains(body('Select_approval_identities'),toLower(trim(coalesce(item()?['agentIdentityId'],''))))))"}},"Select_candidate_rows":{"runAfter":{"Filter_shared_candidates":["Succeeded"]},"type":"Select","inputs":{"from":"@body('Filter_shared_candidates')","select":{"packageId":"@item()?['id']","name":"@take(coalesce(item()?['displayName'],''),160)","registryAgentIdentityId":"@toLower(trim(coalesce(item()?['agentIdentityId'],'')))","basis":"creator-shared; no linked approval observed on returned Registry page","isBlocked":"@item()?['isBlocked']","requestStatus":"@item()?['requestStatus']","risk":"unknown"}}},"Select_candidate_identities":{"runAfter":{"Select_candidate_rows":["Succeeded"]},"type":"Select","inputs":{"from":"@body('Select_candidate_rows')","select":"@item()?['registryAgentIdentityId']"}},"Keep_candidate_evidence":{"runAfter":{"Select_candidate_identities":["Succeeded"]},"type":"SetVariable","inputs":{"name":"Evidence","value":{"tool":"ReadRegistryCatalog","operation":"catalogCandidates","sourceApi":"/v1.0/copilot/admin/catalog/packages","collectionState":"succeeded","coverageStatus":"unknown","deployedAgentCoverageStatus":"unknown","sourcePageHasContinuation":"@not(empty(body('Read_candidate_inventory')?['@odata.nextLink']))","scope":"Creator-shared Registry records; unregistered agents are not covered","unlinkedLifecycleRows":"@length(body('Filter_unlinked_lifecycle_rows'))","approvalOrOrgPublicationRowsOnReturnedPage":"@length(body('Filter_approval_or_org_publication'))","candidatePackageCountOnReturnedPage":"@length(body('Select_candidate_rows'))","distinctCandidateIdentitiesOnReturnedPage":"@length(union(body('Select_candidate_identities'),body('Select_candidate_identities')))","page":"@outputs('Candidate_page')","hasMoreCandidatePages":"@greater(length(body('Select_candidate_rows')),add(mul(sub(outputs('Candidate_page'),1),20),20))","records":"@take(skip(sort(body('Select_candidate_rows'),'packageId'),mul(sub(outputs('Candidate_page'),1),20)),20)","errors":[]}}}},"runAfter":{},"else":{"actions":{"Keep_invalid_candidate_page":{"runAfter":{},"type":"SetVariable","inputs":{"name":"LookupError","value":"CandidatePageMustBe1To999"}}}},"expression":"@or(equals(outputs('Normalize_query'),'catalog candidates'),contains(range(1,999),int(if(isInt(last(split(outputs('Normalize_query'),' '))),last(split(outputs('Normalize_query'),' ')),'0'))))","type":"If"}},"runAfter":{"Normalize_query":["Succeeded"]},"else":{"actions":{"Search_by_name_or_id":{"actions":{"Read_one_Registry_package_page":{"runAfter":{},"limit":{"timeout":"PT35S"},"type":"OpenApiConnection","inputs":{"host":{"apiId":"/providers/Microsoft.PowerApps/apis/shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043","operationId":"ListRegistryPackages","connectionName":"shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043"},"retryPolicy":{"type":"none"}}},"Filter_matches":{"runAfter":{"Read_one_Registry_package_page":["Succeeded"]},"type":"Query","inputs":{"from":"@body('Read_one_Registry_package_page')?['value']","where":"@or(equals(toLower(coalesce(item()?['id'],'')),outputs('Normalize_query')),contains(toLower(coalesce(item()?['displayName'],'')),outputs('Normalize_query')))"}},"Project_shortlist":{"runAfter":{"Filter_matches":["Succeeded"]},"type":"Select","inputs":{"from":"@take(body('Filter_matches'),4)","select":{"id":"@item()?['id']","displayName":"@item()?['displayName']","manifestId":"@item()?['manifestId']","agentIdentityId":"@item()?['agentIdentityId']","appId":"@item()?['appId']","type":"@item()?['type']","deployedTo":"@item()?['deployedTo']","availableTo":"@item()?['availableTo']","isBlocked":"@item()?['isBlocked']"}}},"Build_list_evidence":{"runAfter":{"Project_shortlist":["Succeeded"]},"type":"Compose","inputs":"@setProperty(setProperty(setProperty(setProperty(setProperty(variables('Evidence'),'collectionState','succeeded'),'errors',json('[]')),'records',body('Project_shortlist')),'matchedOnReturnedPage',length(body('Filter_matches'))),'sourcePageHasContinuation',not(empty(body('Read_one_Registry_package_page')?['@odata.nextLink'])))"},"Keep_list_evidence":{"runAfter":{"Build_list_evidence":["Succeeded"]},"type":"SetVariable","inputs":{"name":"Evidence","value":"@outputs('Build_list_evidence')"}},"If_single_match":{"actions":{"Read_detail":{"runAfter":{},"limit":{"timeout":"PT35S"},"type":"OpenApiConnection","inputs":{"host":{"apiId":"/providers/Microsoft.PowerApps/apis/shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043","operationId":"GetRegistryPackageDetails","connectionName":"shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043"},"parameters":{"id":"@first(body('Project_shortlist'))?['id']"},"retryPolicy":{"type":"none"}}},"If_matching_detail":{"actions":{"Set_detail":{"runAfter":{},"type":"SetVariable","inputs":{"name":"Detail","value":{"id":"@body('Read_detail')?['id']","shortDescription":"@take(coalesce(body('Read_detail')?['shortDescription'],''),400)"}}}},"runAfter":{"Read_detail":["Succeeded"]},"else":{"actions":{"Detail_identity_mismatch":{"runAfter":{},"type":"Compose","inputs":"RegistryDetailIdentityMismatch"},"Keep_detail_identity_error":{"runAfter":{"Detail_identity_mismatch":["Succeeded"]},"type":"SetVariable","inputs":{"name":"LookupError","value":"@outputs('Detail_identity_mismatch')"}}}},"expression":"@equals(body('Read_detail')?['id'],first(body('Project_shortlist'))?['id'])","type":"If"}},"runAfter":{"Keep_list_evidence":["Succeeded"]},"else":{"actions":{}},"expression":"@and(equals(length(body('Filter_matches')),1),not(empty(first(body('Project_shortlist'))?['id'])))","type":"If"}},"runAfter":{},"else":{"actions":{"Keep_invalid_query":{"runAfter":{},"type":"SetVariable","inputs":{"name":"LookupError","value":"RegistryQueryMustBe3To128Characters"}}}},"expression":"@and(greaterOrEquals(length(outputs('Normalize_query')),3),lessOrEquals(length(outputs('Normalize_query')),128))","type":"If"}}},"expression":"@or(equals(outputs('Normalize_query'),'catalog candidates'),startsWith(outputs('Normalize_query'),'catalog candidates page '))","type":"If"},"Keep_source_error":{"runAfter":{"Search_registry":["Failed","TimedOut"]},"type":"SetVariable","inputs":{"name":"LookupError","value":"RegistrySourceOrDetailFailed"}},"Respond_to_the_agent":{"runAfter":{"Keep_source_error":["Succeeded","Skipped"]},"metadata":{"operationMetadataId":"f1f1f1f1-0000-4000-8000-000000000013"},"type":"Response","kind":"Skills","inputs":{"schema":{"type":"object","properties":{"evidenceJson":{"title":"evidenceJson","type":"string","x-ms-content-hint":"TEXT","x-ms-dynamically-added":true}}},"statusCode":200,"body":{"evidenceJson":"@string(setProperty(setProperty(setProperty(variables('Evidence'),'detail',if(empty(variables('Detail')),null,variables('Detail'))),'collectionState',if(empty(variables('LookupError')),variables('Evidence')?['collectionState'],if(equals(variables('Evidence')?['collectionState'],'failed'),'failed','partial'))),'errors',if(empty(variables('LookupError')),variables('Evidence')?['errors'],createArray(setProperty(json('{}'),'code',variables('LookupError'))))))"}}}},"outputs":{},"description":"When an agent calls the flow and send back a response."}},"schemaVersion":"1.0.0.0"}
'@
    $script:source = Join-Path $work 'source.json'
    [IO.File]::WriteAllText($source, $approvedJson)
    $script:original = $approvedJson | ConvertFrom-Json -AsHashtable
    $script:output = Join-Path $work 'output.json'
    $script:result = & $command -SourcePath $source -OutputPath $output
    $script:flow = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json -AsHashtable
    $script:actions = $flow.properties.definition.actions
    $script:eligible = $actions.Enrich_configuration.actions.If_configuration_eligible
    $script:manifest = $eligible.actions.If_safe_manifest_id
    $script:organization = $manifest.actions.If_expected_configuration_organization
    $script:bound = $organization.actions.If_unique_manifest_binding
    $script:config = $bound.actions

    function Get-CanonicalJson($Value) {
        return (ConvertTo-Json -InputObject (Get-CanonicalObject $Value) -Depth 100 -Compress)
    }
    function Get-CanonicalObject($Value) {
        if ($Value -is [Collections.IDictionary]) {
            $ordered = [ordered]@{}
            foreach ($key in @($Value.Keys | Sort-Object -CaseSensitive)) {
                $ordered[$key] = Get-CanonicalObject $Value[$key]
            }
            return ,$ordered
        }
        if ($Value -is [array]) {
            return ,@(foreach ($child in $Value) { ,(Get-CanonicalObject $child) })
        }
        return ,$Value
    }
    function Get-AllActions($Items) {
        foreach ($entry in $Items.GetEnumerator()) {
            [pscustomobject]@{ name = $entry.Key; action = $entry.Value }
            if ($entry.Value.actions) { Get-AllActions $entry.Value.actions }
            if ($entry.Value.else.actions) { Get-AllActions $entry.Value.else.actions }
        }
    }

    # Small, non-evaluating WDL parser/interpreter for fixture tests of the emitted
    # guards/projections. This is not a Power Automate execution or native validation.
    function Read-WdlNode($Tokens, [ref]$Cursor) {
        $token = $Tokens[$Cursor.Value]
        $Cursor.Value++
        if ($token.kind -eq 'name' -and $Tokens[$Cursor.Value].value -eq '(') {
            $Cursor.Value++
            $arguments = @()
            while ($Tokens[$Cursor.Value].value -ne ')') {
                $arguments += Read-WdlNode $Tokens $Cursor
                if ($Tokens[$Cursor.Value].value -eq ',') { $Cursor.Value++ }
                elseif ($Tokens[$Cursor.Value].value -ne ')') { throw 'Expected comma or closing parenthesis.' }
            }
            $Cursor.Value++
            $node = @{ kind = 'call'; name = $token.value; arguments = $arguments }
        }
        else {
            $value = switch ($token.kind) {
                'string' { $token.value.Substring(1, $token.value.Length - 2).Replace("''", "'") }
                'number' { [int]$token.value }
                'name' {
                    switch ($token.value) {
                        'null' { $null }
                        'true' { $true }
                        'false' { $false }
                        default { throw "Unexpected WDL literal: $($token.value)" }
                    }
                }
                default { throw "Unexpected WDL token: $($token.value)" }
            }
            $node = @{ kind = 'literal'; value = $value }
        }
        while ($Tokens[$Cursor.Value].value -in @('?', '[')) {
            if ($Tokens[$Cursor.Value].value -eq '?') { $Cursor.Value++ }
            if ($Tokens[$Cursor.Value].value -ne '[') { throw 'Expected path bracket.' }
            $Cursor.Value++
            $key = $Tokens[$Cursor.Value]
            $Cursor.Value++
            if ($Tokens[$Cursor.Value].value -ne ']') { throw 'Expected closing path bracket.' }
            $Cursor.Value++
            $keyValue = if ($key.kind -eq 'number') { [int]$key.value } else {
                $key.value.Substring(1, $key.value.Length - 2).Replace("''", "'")
            }
            $node = @{ kind = 'path'; parent = $node; key = $keyValue }
        }
        return $node
    }
    function ConvertFrom-Wdl([string]$Expression) {
        $text = $Expression.TrimStart('@')
        $tokens = @()
        $position = 0
        while ($position -lt $text.Length) {
            $match = [regex]::Match($text, "\G\s*(?:(?<string>'(?:[^']|'')*')|(?<number>-?\d+)|(?<name>[A-Za-z_][A-Za-z0-9_]*)|(?<symbol>[(),?\[\]]))", [Text.RegularExpressions.RegexOptions]::None, [TimeSpan]::FromSeconds(1))
            # \G begins at the supplied position, not at every possible match.
            if ($position -gt 0) {
                $regex = [regex]::new("\G\s*(?:(?<string>'(?:[^']|'')*')|(?<number>-?\d+)|(?<name>[A-Za-z_][A-Za-z0-9_]*)|(?<symbol>[(),?\[\]]))")
                $match = $regex.Match($text, $position)
            }
            if (-not $match.Success) { throw "Invalid WDL near: $($text.Substring($position))" }
            $kind = @(@('string', 'number', 'name', 'symbol') | Where-Object { $match.Groups[$_].Success })
            $tokens += @{ kind = $kind[0]; value = $match.Groups[$kind[0]].Value }
            $position += $match.Length
        }
        $tokens += @{ kind = 'end'; value = 'END' }
        $cursor = 0
        $node = Read-WdlNode $tokens ([ref]$cursor)
        if ($cursor -ne $tokens.Count - 1) { throw "Unconsumed WDL tokens: $Expression" }
        return $node
    }
    function Invoke-WdlNode($Node, $Context) {
        if ($Node.kind -eq 'literal') { return ,$Node.value }
        if ($Node.kind -eq 'path') {
            $parent = Invoke-WdlNode $Node.parent $Context
            if ($null -eq $parent) { return $null }
            if ($parent -is [array] -and $Node.key -is [int] -and $Node.key -ge $parent.Count) { return $null }
            return ,$parent[$Node.key]
        }
        $v = @(foreach ($argument in $Node.arguments) { ,(Invoke-WdlNode $argument $Context) })
        $value = $null
        switch ($Node.name) {
            'variables' { $value = $Context.variables[$v[0]]; break }
            'outputs' { $value = $Context.outputs[$v[0]]; break }
            'body' { $value = $Context.body[$v[0]]; break }
            'item' { $value = $Context.item; break }
            'utcNow' { $value = '2026-12-08T21:02:04Z'; break }
            'and' { $value = -not ($v -contains $false); break }
            'or' { $value = $v -contains $true; break }
            'not' { $value = -not $v[0]; break }
            'equals' { $value = $v[0] -ceq $v[1]; break }
            'empty' { $value = $null -eq $v[0] -or $v[0].Count -eq 0 -or ($v[0] -is [string] -and $v[0].Length -eq 0); break }
            'coalesce' {
                foreach ($candidate in $v) { if ($null -ne $candidate) { $value = $candidate; break } }
                break
            }
            'string' {
                $value = if ($null -eq $v[0]) { '' } elseif ($v[0] -is [Collections.IDictionary] -or $v[0] -is [array]) {
                    ConvertTo-Json -InputObject $v[0] -Depth 100 -Compress
                } else { [string]$v[0] }; break
            }
            'json' { $value = ConvertFrom-Json -InputObject $v[0] -AsHashtable -NoEnumerate; break }
            'length' { $value = if ($v[0] -is [string]) { $v[0].Length } else { $v[0].Count }; break }
            'toLower' { $value = $v[0].ToLowerInvariant(); break }
            'trim' { $value = $v[0].Trim(); break }
            'split' { $value = $v[0].Split([string]$v[1], [StringSplitOptions]::None); break }
            'replace' { $value = $v[0].Replace([string]$v[1], [string]$v[2]); break }
            'substring' { $value = $v[0].Substring($v[1], $v[2]); break }
            'concat' { $value = $v -join ''; break }
            'startsWith' { $value = $v[0].StartsWith($v[1], [StringComparison]::OrdinalIgnoreCase); break }
            'contains' { $value = if ($v[0] -is [string]) { $v[0].Contains([string]$v[1]) } else { $v[0] -ccontains $v[1] }; break }
            'greater' { $value = $v[0] -gt $v[1]; break }
            'if' {
                if ($v[0]) { $value = $v[1] } else { $value = $v[2] }
                break
            }
            'take' {
                $value = if ($v[0] -is [string]) { $v[0].Substring(0, [Math]::Min($v[0].Length, $v[1])) } else {
                    @($v[0] | Select-Object -First $v[1])
                }; break
            }
            'decodeUriComponent' { $value = [uri]::UnescapeDataString($v[0]); break }
            'createArray' { $value = $v; break }
            'setProperty' {
                $value = [ordered]@{}
                foreach ($entry in $v[0].GetEnumerator()) { $value[$entry.Key] = $entry.Value }
                $value[$v[1]] = $v[2]; break
            }
            'union' {
                $value = @($v[0]) + @($v[1])
                $value = @($value | Group-Object { ConvertTo-Json -InputObject $_ -Compress } | ForEach-Object { $_.Group[0] }); break
            }
            default { throw "Unsupported fixture WDL function: $($Node.name)" }
        }
        return ,$value
    }
    function Invoke-Wdl([string]$Expression, $Context) {
        return ,(Invoke-WdlNode (ConvertFrom-Wdl $Expression) $Context)
    }
    function New-LookupContext {
        return @{
            variables = @{
                LookupError = ''
                Evidence = @{
                    collectionState = 'succeeded'; matchedOnReturnedPage = 1; errors = @()
                    records = @(@{ id = 'package-1'; displayName = 'Product Checker'; manifestId = 'f1f1f1f1-0000-4000-8000-000000000008' })
                }
                Detail = @{ id = 'package-1' }
                InstructionEvidence = @{ errors = @(); status = 'available' }
                ConfigurationEvidence = @{ status = 'partial'; binding = @{ botid = 'f1f1f1f1-0000-4000-8000-000000000006' } }
            }
            outputs = @{ Normalize_query = 'product checker' }
            body = @{
                Read_configuration_organization = @{ value = @(@{ organizationid = 'e0e0e0e0-0000-4000-8000-000000000004' }) }
                Read_bound_bot = @{ value = @(@{
                    botid = 'f1f1f1f1-0000-4000-8000-000000000006'
                    componentidunique = 'f1f1f1f1-0000-4000-8000-000000000008'
                    name = 'Different native name must not affect binding'
                }) }
            }
        }
    }
}

AfterAll {
    if ($work -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force }
}

Describe 'Curator local configuration-feed transformation' {
    It 'preserves Registry actions, candidate behavior, connections, trigger and one tool response schema' {
        foreach ($name in @('Normalize_query', 'Search_registry', 'Keep_source_error')) {
            Get-CanonicalJson $actions[$name] | Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions[$name])
        }
        Get-CanonicalJson $flow.properties.definition.triggers | Should -BeExactly (Get-CanonicalJson $original.properties.definition.triggers)
        $key = @($original.properties.connectionReferences.Keys)[0]
        Get-CanonicalJson $flow.properties.connectionReferences[$key] | Should -BeExactly (Get-CanonicalJson $original.properties.connectionReferences[$key])
        Get-CanonicalJson $actions.Respond_to_the_agent.inputs.schema | Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions.Respond_to_the_agent.inputs.schema)
        Get-CanonicalJson @($actions.Initialize_lookup.inputs.variables | Select-Object -First 3) |
            Should -BeExactly (Get-CanonicalJson $original.properties.definition.actions.Initialize_lookup.inputs.variables)
        @($flow.properties.definition.triggers.Keys).Count | Should -Be 1
        @($actions.Respond_to_the_agent.inputs.body.Keys).Count | Should -Be 1
        $result.cloud_write | Should -BeFalse
        [IO.File]::ReadAllText($source) | Should -BeExactly $approvedJson
    }

    It 'emits byte-identical JSON from identical source and refuses source/output overwrite and stale input' {
        $second = Join-Path $work 'second.json'
        $again = & $command -SourcePath $source -OutputPath $second -ExpectedSourceSha256 (Get-FileHash $source).Hash
        $again.output_sha256 | Should -BeExactly $result.output_sha256
        { & $command -SourcePath $source -OutputPath $source } | Should -Throw '*separate, new file*'
        { & $command -SourcePath $source -OutputPath $output } | Should -Throw '*separate, new file*'
        $staleOutput = Join-Path $work 'stale.json'
        { & $command -SourcePath $source -OutputPath $staleOutput -ExpectedSourceSha256 ('0' * 64) } |
            Should -Throw '*source is stale*'
        Test-Path -LiteralPath $staleOutput | Should -BeFalse
    }

    It 'rejects altered connector, action, candidate filter or response boundaries before writing' {
        $changes = @(
            { param($j) $j.properties.connectionReferences.Values[0].runtimeSource = 'invoker' },
            { param($j) $j.properties.definition.actions.Search_registry.actions.If_valid_candidate_page.actions.Read_candidate_inventory.inputs.host.operationId = 'CreateRecord' },
            { param($j) $j.properties.definition.actions.Search_registry.expression = '@true' },
            { param($j) $j.properties.definition.actions.Respond_to_the_agent.inputs.body.evidenceJson = '@string(variables(''Evidence''))' }
        )
        $index = 0
        foreach ($change in $changes) {
            $j = $approvedJson | ConvertFrom-Json -AsHashtable
            & $change $j
            $altered = Join-Path $work "altered-$index.json"
            $target = Join-Path $work "refused-$index.json"
            $j | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $altered
            { & $command -SourcePath $altered -OutputPath $target } | Should -Throw '*approved Registry connector/flow action shape*'
            Test-Path -LiteralPath $target | Should -BeFalse
            $index++
        }
    }

    It 'only enriches one successful exact name or package-ID match with matching detail; candidates never enter the feed' {
        $context = New-LookupContext
        Invoke-Wdl $eligible.expression $context | Should -BeTrue
        $context.variables.Evidence.records[0].id = ' PACKAGE-1 '
        $context.variables.Detail.id = ' PACKAGE-1 '
        $context.outputs.Normalize_query = 'package-1'
        Invoke-Wdl $eligible.expression $context | Should -BeTrue
        foreach ($query in @('product', 'package', 'catalog candidates', 'catalog candidates page 2')) {
            $context.outputs.Normalize_query = $query
            Invoke-Wdl $eligible.expression $context | Should -BeFalse
        }
        $context = New-LookupContext
        $context.variables.Detail.id = 'wrong-package'
        Invoke-Wdl $eligible.expression $context | Should -BeFalse
        $context = New-LookupContext
        $context.variables.LookupError = 'RegistryDetailIdentityMismatch'
        Invoke-Wdl $eligible.expression $context | Should -BeFalse
        $context = New-LookupContext
        $context.variables.Evidence.records += $context.variables.Evidence.records[0]
        Invoke-Wdl $eligible.expression $context | Should -BeFalse
        $context = New-LookupContext
        $context.variables.Evidence.records = @()
        Invoke-Wdl $eligible.expression $context | Should -BeFalse
        @((Get-AllActions $actions.Search_registry.actions) | Where-Object { $_.action.inputs.host.connectionName -eq 'shared_commondataserviceforapps' }).Count | Should -Be 0
    }

    It 'validates the manifest UUID shape and hex whitelist before constructing an OData filter' {
        $context = New-LookupContext
        Invoke-Wdl $manifest.expression $context | Should -BeTrue
        foreach ($id in @('', $null, 'f1f1f1f1-0000-4000-8000-000000000008 or true', 'f1f1f1f1-0000-4000-8000-00000000000z', 'f1f1f1f1x0000-4000-8000-00000000000-', 'f1f1f1f1000040008000000000000008', "00000000-0000-0000-0000-0000000000'1")) {
            $context.variables.Evidence.records[0].manifestId = $id
            Invoke-Wdl $manifest.expression $context | Should -BeFalse
        }
        $context.variables.Evidence.records[0].manifestId = 'f1f1f1f1-0000-4000-8000-000000000008'
        Invoke-Wdl $manifest.expression $context | Should -BeTrue
        Invoke-Wdl $organization.actions.Read_bound_bot.inputs.parameters.'$filter' $context |
            Should -BeExactly 'componentidunique eq f1f1f1f1-0000-4000-8000-000000000008'
        $manifest.else.actions.Keep_manifest_unavailable.inputs.value.errors[0].code | Should -Be 'InvalidRegistryManifestId'
    }

    It 'checks exactly one expected organization with no continuation before any bot or component read' {
        $context = New-LookupContext
        Invoke-Wdl $organization.expression $context | Should -BeTrue
        foreach ($rows in @(
            @{ value = @() },
            @{ value = @(@{ organizationid = 'e0e0e0e0-0000-4000-8000-000000000001' }) },
            @{ value = @(@{ organizationid = 'e0e0e0e0-0000-4000-8000-000000000004' }, @{ organizationid = 'another' }) },
            @{ value = @(@{ organizationid = 'e0e0e0e0-0000-4000-8000-000000000004' }); '@odata.nextLink' = 'unfollowed' }
        )) {
            $context.body.Read_configuration_organization = $rows
            Invoke-Wdl $organization.expression $context | Should -BeFalse
        }
        @($manifest.actions.Keys).Count | Should -Be 2
        $organization.runAfter.Read_configuration_organization | Should -Contain 'Succeeded'
        @($organization.else.actions.Keys).Count | Should -Be 1
        $organization.else.actions.Keep_organization_unavailable.inputs.value.status | Should -Be 'unavailable'
        @((Get-AllActions $organization.else.actions) | Where-Object { $_.action.type -eq 'OpenApiConnection' }).Count | Should -Be 0
    }

    It 'binds by manifest ID, not native name, rejects ambiguous/continued results and validates the parent bot UUID' {
        $context = New-LookupContext
        Invoke-Wdl $bound.expression $context | Should -BeTrue
        $context.body.Read_bound_bot.value[0].componentidunique = [guid]::NewGuid().ToString()
        Invoke-Wdl $bound.expression $context | Should -BeFalse
        $context = New-LookupContext
        $context.body.Read_bound_bot.value += $context.body.Read_bound_bot.value[0]
        Invoke-Wdl $bound.expression $context | Should -BeFalse
        $context = New-LookupContext
        $context.body.Read_bound_bot['@odata.nextLink'] = 'unfollowed'
        Invoke-Wdl $bound.expression $context | Should -BeFalse
        $context = New-LookupContext
        $context.body.Read_bound_bot.value[0].botid = 'f1f1f1f1-0000-4000-8000-000000000006 or true'
        Invoke-Wdl $bound.expression $context | Should -BeFalse
        $context = New-LookupContext
        Invoke-Wdl $config.Read_bound_components.inputs.parameters.'$filter' $context |
            Should -BeExactly '_parentbotid_value eq f1f1f1f1-0000-4000-8000-000000000006'
    }

    It 'adds only three fixed-environment GET/list operations with no retry, pagination, directory or Defender reads' {
        $newReads = @((Get-AllActions $actions) | Where-Object {
            $_.action.type -eq 'OpenApiConnection' -and $_.action.inputs.host.connectionName -eq 'shared_commondataserviceforapps'
        })
        $newReads.Count | Should -Be 3
        @($newReads | ForEach-Object { $_.action.inputs.parameters.entityName } | Sort-Object) -join ',' |
            Should -Be 'botcomponents,bots,organizations'
        foreach ($read in $newReads.action) {
            $read.inputs.host.operationId | Should -Be 'ListRecordsWithOrganization'
            $read.inputs.parameters.organization | Should -BeExactly 'https://example-org.crm.dynamics.com'
            $read.inputs.retryPolicy.type | Should -Be 'none'
            $read.runtimeConfiguration.secureData.properties | Should -Contain 'inputs'
            $read.runtimeConfiguration.secureData.properties | Should -Contain 'outputs'
            $read.runtimeConfiguration.paginationPolicy | Should -BeNullOrEmpty
            $read.inputs.parameters.'$skiptoken' | Should -BeNullOrEmpty
        }
        $organization.actions.Read_bound_bot.inputs.parameters.'$expand' |
            Should -BeExactly 'owninguser($select=fullname,systemuserid),owningteam($select=name,teamid)'
        ($newReads | ConvertTo-Json -Depth 100) | Should -Not -Match '(?i)email|authorization|clientdata|defender.*operationId'
        $result.maximum_additional_external_calls_per_lookup | Should -Be 3
    }

    It 'uses documented secure-data options by action type without exposing raw source actions' {
        $originalNames = @(Get-AllActions $original.properties.definition.actions).name
        $newActions = @((Get-AllActions $actions) | Where-Object { $_.name -notin $originalNames })
        foreach ($entry in $newActions) {
            $properties = @($entry.action.runtimeConfiguration.secureData.properties)
            switch ($entry.action.type) {
                { $_ -in @('Compose', 'ParseJson') } {
                    $properties -join ',' | Should -BeExactly 'inputs' -Because "$($entry.name) hides outputs through Secure Inputs only"
                }
                { $_ -in @('OpenApiConnection', 'Select', 'Query') } {
                    $properties -join ',' | Should -BeExactly 'inputs,outputs' -Because "$($entry.name) requires explicit source/projection protection"
                }
                { $_ -in @('SetVariable', 'Scope', 'If') } {
                    $entry.action.runtimeConfiguration.secureData | Should -BeNullOrEmpty -Because "$($entry.action.type) supports neither secure-data flag"
                }
                default { throw "Unreviewed action type: $($entry.action.type)" }
            }
        }
        $config.Read_instruction_projection.actions.Parse_bot_configuration.runtimeConfiguration.secureData.properties -join ',' |
            Should -BeExactly 'inputs'
        $config.Validate_component_response.runtimeConfiguration.secureData.properties -join ',' |
            Should -BeExactly 'inputs'
        $actions.Handle_configuration_error.actions.Build_configuration_error.runtimeConfiguration.secureData.properties -join ',' |
            Should -BeExactly 'inputs'
    }

    It 'maps every Dataverse action alias to the declared embedded logical connection reference' {
        $references = $flow.properties.connectionReferences
        foreach ($entry in @((Get-AllActions $actions) | Where-Object {
            $_.action.inputs.host.apiId -eq '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps'
        })) {
            $alias = $entry.action.inputs.host.connectionName
            $references.Contains($alias) | Should -BeTrue
            $references[$alias].api.name | Should -BeExactly 'shared_commondataserviceforapps'
            $references[$alias].connection.connectionReferenceLogicalName | Should -BeExactly 'cap_CuratorConfigurationRead'
            $references[$alias].runtimeSource | Should -BeExactly 'embedded'
        }
        # Local mapping is authoring evidence only, not compiled runtime resolution or connectivity.
        $references.Count | Should -Be 2
    }

    It 'projects bounded StaticSegment values only and explicitly signals unsupported or missing instructions' {
        $instructions = $config.Read_instruction_projection.actions
        $context = New-LookupContext
        $context.item = @{ '$kind' = 'StaticSegment'; value = ('a' * 3001) }
        Invoke-Wdl $instructions.Filter_static_instruction_segments.inputs.where $context | Should -BeTrue
        (Invoke-Wdl $instructions.Project_instruction_segments.inputs.select.value $context).Length | Should -Be 3000
        Invoke-Wdl $instructions.Project_instruction_segments.inputs.select.truncated $context | Should -BeTrue
        $context.item = @{ '$kind' = 'DynamicSegment'; value = 'do not expose this unsupported value' }
        Invoke-Wdl $instructions.Filter_static_instruction_segments.inputs.where $context | Should -BeFalse
        $context.item = @{ kind = 'StaticSegment'; value = ('a' * 1728) }
        Invoke-Wdl $instructions.Project_instruction_segments.inputs.select.value $context |
            Should -BeExactly $context.item.value
        Invoke-Wdl $instructions.Project_instruction_segments.inputs.select.truncated $context | Should -BeFalse
        $context.body.Filter_static_instruction_segments = @(1, 2, 3, 4)
        (Invoke-Wdl $instructions.Project_instruction_segments.inputs.from $context).Count | Should -Be 3
        $context.outputs.Parse_bot_configuration = @{ agentSettings = @{ instructions = @{ segments = @(1, 2, 3, 4) } } }
        $context.body.Filter_truncated_instruction_segments = @()
        Invoke-Wdl $instructions.Keep_instruction_projection.inputs.value.status $context | Should -Be 'partial'
        $context.body.Filter_static_instruction_segments = @(1)
        $context.outputs.Parse_bot_configuration.agentSettings.instructions.segments = @(1)
        Invoke-Wdl $instructions.Keep_instruction_projection.inputs.value.status $context | Should -Be 'available'
        $context.body.Filter_static_instruction_segments = @()
        Invoke-Wdl $instructions.Keep_instruction_projection.inputs.value.status $context | Should -Be 'unavailable'
        $config.Handle_instruction_error.inputs.value.status | Should -Be 'unavailable'
        $config.Build_instruction_evidence.runAfter.Handle_instruction_error | Should -Contain 'Skipped'
        $config.Build_instruction_evidence.runAfter.Read_instruction_projection | Should -Contain 'Failed'
    }

    It 'projects a bounded technical user or team owner without treating missing data as accepted accountability' {
        $select = $config.Keep_bot_metadata.inputs.value.technicalOwner
        $context = New-LookupContext
        Invoke-Wdl $select.status $context | Should -Be 'unavailable'
        Invoke-Wdl $select.type $context | Should -Be 'unknown'
        $bot = $context.body.Read_bound_bot.value[0]
        $bot._ownerid_value = 'owner-fixture-id'
        Invoke-Wdl $select.status $context | Should -Be 'partial'
        $bot.owninguser = @{ fullname = ('u' * 170); systemuserid = 'owner-fixture-id' }
        Invoke-Wdl $select.id $context | Should -Be 'owner-fixture-id'
        Invoke-Wdl $select.status $context | Should -Be 'available'
        Invoke-Wdl $select.type $context | Should -Be 'user'
        (Invoke-Wdl $select.name $context).Length | Should -Be 160
        $bot.Remove('owninguser')
        $bot.owningteam = @{ name = 'Platform team'; teamid = 'owner-fixture-id' }
        Invoke-Wdl $select.type $context | Should -Be 'team'
        Invoke-Wdl $select.name $context | Should -Be 'Platform team'
        $select.basis | Should -Match 'NOT accepted business ownership'
    }

    It 'returns only safe component structure, never raw YAML, file contents or untrusted source-kind values' {
        $select = $config.Project_bound_components.inputs.select
        $context = New-LookupContext
        $context.item = @{
            botcomponentid = 'component-1'; componenttype = 16; schemaname = 'knowledge'
            description = ('d' * 450); modifiedon = '2026-12-08'
            data = "kind: KnowledgeSourceConfiguration`r`n  kind: WebsiteKnowledgeSource`r`n  siteUrl: https://example.invalid/private`r`n  secret: DO-NOT-RETURN"
        }
        Invoke-Wdl $select.sourceKind $context | Should -Be 'WebsiteKnowledgeSource'
        Invoke-Wdl $select.configuredWebsiteSource $context | Should -BeTrue
        (Invoke-Wdl $select.description $context).Length | Should -Be 400
        Invoke-Wdl $select.metadataTruncated $context | Should -BeTrue
        $projected = @{}
        foreach ($entry in $select.GetEnumerator()) { $projected[$entry.Key] = Invoke-Wdl $entry.Value $context }
        $projected | ConvertTo-Json | Should -Not -Match 'DO-NOT-RETURN|siteUrl|example.invalid'
        foreach ($data in @('', 'kind: WebsiteKnowledgeSourceInjected', 'description: kind: WebsiteKnowledgeSource', 'kind: Web siteKnowledgeSource')) {
            $context.item.data = $data
            Invoke-Wdl $select.sourceKind $context | Should -Be 'unknown'
        }
        $context.item = @{ componenttype = 14; description = 'Product-Facts-Knowledge.txt' }
        Invoke-Wdl $select.sourceKind $context | Should -Be 'unknown'
    }

    It 'makes component continuation partial and leaves associated flow behavior and security explicitly unavailable' {
        $context = New-LookupContext
        $context.body.Read_bound_components = @{ value = @(1, 2, 3); '@odata.nextLink' = 'must-not-follow-or-return' }
        $context.body.Project_bound_components = @(@{ sourceKind = 'WebsiteKnowledgeSource' })
        $projected = Invoke-Wdl $config.Build_configuration_projection.inputs $context
        $projected.status | Should -Be 'partial'
        $projected.componentCollection.sourcePageHasContinuation | Should -BeTrue
        $projected.componentCollection.truncated | Should -BeTrue
        $projected.errors.code | Should -Contain 'ComponentListTruncated'
        $projected | ConvertTo-Json -Depth 100 | Should -Not -Match 'must-not-follow-or-return'
        $metadata = $config.Keep_bot_metadata.inputs.value
        $metadata.actions.status | Should -Be 'unavailable'
        $metadata.triggers.status | Should -Be 'unavailable'
        $metadata.security.status | Should -Be 'unavailable'
        $metadata.technicalOwner.basis | Should -Match 'NOT accepted business ownership'
        $metadata | ConvertTo-Json -Depth 100 | Should -Not -Match '"riskScore"|"securityScore"'
    }

    It 'rejects absent, null, non-array or non-record component values instead of reporting an empty success' {
        $schema = $config.Validate_component_response.inputs.schema | ConvertTo-Json -Depth 10 -Compress
        foreach ($invalid in @('{}', '{"value":null}', '{"value":{}}', '{"value":"[]"}', '{"value":[1]}')) {
            Test-Json -Json $invalid -Schema $schema -ErrorAction SilentlyContinue | Should -BeFalse
        }
        foreach ($valid in @('{"value":[]}', '{"value":[{"botcomponentid":"component-1"}]}')) {
            Test-Json -Json $valid -Schema $schema | Should -BeTrue
        }
        $config.Project_bound_components.runAfter.Validate_component_response | Should -Contain 'Succeeded'
        $config.Project_bound_components.inputs.from | Should -Not -Match 'coalesce'
        $config.Handle_component_response_error.runAfter.Validate_component_response | Should -Contain 'Failed'
        $context = New-LookupContext
        $context.variables.ConfigurationEvidence =
            Invoke-Wdl $config.Handle_component_response_error.actions.Build_component_response_error.inputs $context
        $context.variables.ConfigurationEvidence.componentCollection.status | Should -Be 'unavailable'
        $context.variables.ConfigurationEvidence =
            Invoke-Wdl $actions.Handle_configuration_error.actions.Build_configuration_error.inputs $context
        $context.variables.ConfigurationEvidence.errors.code | Should -Contain 'ComponentResponseInvalid'
        $response = Invoke-Wdl $actions.Respond_to_the_agent.inputs.body.evidenceJson $context | ConvertFrom-Json -AsHashtable
        $response.collectionState | Should -Be 'succeeded'
        $response.configurationEvidence.status | Should -Be 'partial'
        $response.configurationEvidence.componentCollection.status | Should -Be 'unavailable'
    }

    It 'isolates enrichment errors without changing Registry LookupError semantics, and waits for failure handling' {
        $context = New-LookupContext
        $context.variables.ConfigurationEvidence = Invoke-Wdl $actions.Handle_configuration_error.actions.Build_configuration_error.inputs $context
        $context.variables.ConfigurationEvidence.status | Should -Be 'partial'
        $enriched = Invoke-Wdl $actions.Respond_to_the_agent.inputs.body.evidenceJson $context | ConvertFrom-Json -AsHashtable
        $enriched.collectionState | Should -Be 'succeeded'
        $enriched.configurationEvidence.errors[0].code | Should -Be 'ConfigurationEnrichmentFailed'
        $enriched.errors.Count | Should -Be 0
        $context.variables.LookupError = 'RegistrySourceOrDetailFailed'
        $enriched = Invoke-Wdl $actions.Respond_to_the_agent.inputs.body.evidenceJson $context | ConvertFrom-Json -AsHashtable
        $enriched.collectionState | Should -Be 'partial'
        $enriched.errors[0].code | Should -Be 'RegistrySourceOrDetailFailed'
        $context.variables.ConfigurationEvidence = @{ status = 'unavailable'; binding = $null }
        (Invoke-Wdl $actions.Handle_configuration_error.actions.Build_configuration_error.inputs $context).status |
            Should -Be 'unavailable'
        $actions.Respond_to_the_agent.runAfter.Enrich_configuration | Should -Contain 'Failed'
        $actions.Respond_to_the_agent.runAfter.Enrich_configuration | Should -Contain 'TimedOut'
        $actions.Respond_to_the_agent.runAfter.Handle_configuration_error | Should -Contain 'Succeeded'
        $actions.Respond_to_the_agent.runAfter.Handle_configuration_error | Should -Contain 'Skipped'
        @((Get-AllActions $actions.Enrich_configuration.actions) | Where-Object {
            $_.action.type -eq 'SetVariable' -and $_.action.inputs.name -in @('Evidence', 'Detail', 'LookupError')
        }).Count | Should -Be 0
    }

    It 'parses every emitted WDL expression and references only present sibling dependencies and action names' {
        function Test-WdlTree($Value) {
            if ($Value -is [string] -and $Value.StartsWith('@')) {
                $null = ConvertFrom-Wdl $Value
                $Value.Length | Should -BeLessOrEqual 8192
            }
            elseif ($Value -is [Collections.IDictionary]) {
                foreach ($entry in $Value.GetEnumerator()) { Test-WdlTree $entry.Value }
            }
            elseif ($Value -is [array]) { foreach ($child in $Value) { Test-WdlTree $child } }
        }
        function Test-Dependencies($Items, [int]$Depth = 1) {
            $Depth | Should -BeLessOrEqual 8
            foreach ($entry in $Items.GetEnumerator()) {
                $entry.Key.Length | Should -BeLessOrEqual 80
                foreach ($dependency in $entry.Value.runAfter.Keys) {
                    $Items.Contains($dependency) | Should -BeTrue -Because "$($entry.Key) depends on $dependency"
                }
                if ($entry.Value.actions) { Test-Dependencies $entry.Value.actions ($Depth + 1) }
                if ($entry.Value.else.actions) { Test-Dependencies $entry.Value.else.actions ($Depth + 1) }
            }
        }
        Test-WdlTree $flow
        Test-Dependencies $actions
        $allNames = @(Get-AllActions $actions).name
        $allNames.Count | Should -BeLessOrEqual 500
        $allNames.Count | Should -Be (@($allNames | Sort-Object -Unique).Count)
        foreach ($match in [regex]::Matches(($flow | ConvertTo-Json -Depth 100), "(?:body|outputs)\('([^']+)'\)")) {
            $allNames | Should -Contain $match.Groups[1].Value
        }
    }
}
