BeforeAll {
    $script:command = Join-Path $PSScriptRoot 'Set-CuratorClassificationDraft.ps1'
    function New-SyncFixture([string]$Name) {
        $directory = Join-Path $TestDrive $Name
        $null = New-Item -ItemType Directory -Path (Join-Path $directory '.mcs') -Force
        @{
            AgentId = 'e0e0e0e0-0000-4000-8000-000000000015'
            EnvironmentId = 'e0e0e0e0-0000-4000-8000-000000000003'
            DataverseEndpoint = 'https://example-org.crm.dynamics.com/'
        } | ConvertTo-Json | Set-Content (Join-Path $directory '.mcs\conn.json')
        $source = "mcs.metadata:`r`n  componentName: Catalog Curator`r`n" +
            "kind: GptComponentMetadata`ninstructions: |-`n  Original.`n`n" +
            "gptCapabilities:`n  webBrowsing: false`n" +
            "aISettings:`n  model:`n    modelNameHint: GPT5Chat`n"
        [IO.File]::WriteAllText((Join-Path $directory 'agent.mcs.yml'), $source)
        $directory
    }
}

Describe 'Curator classification sync staging' {
    It 'replaces only the literal scalar, preserves settings and safely indents YAML-like instructions' {
        $directory = New-SyncFixture 'literal'
        $path = Join-Path $directory 'agent.mcs.yml'
        $before = [IO.File]::ReadAllText($path)
        $instructions = Join-Path $TestDrive 'instructions.txt'
        "Classify evidence.`r`n`r`nkind: not-an-agent-setting`r`n  nested: text`r`n" |
            Set-Content -LiteralPath $instructions -NoNewline
        $result = & $command -ProjectDirectory $directory -InstructionsPath $instructions
        $after = [IO.File]::ReadAllText($path)
        $result.changed | Should -BeTrue
        $after.Substring(0, $after.IndexOf('instructions:')) |
            Should -BeExactly $before.Substring(0, $before.IndexOf('instructions:'))
        $after.Substring($after.IndexOf("`ngptCapabilities:")) |
            Should -BeExactly $before.Substring($before.IndexOf("`ngptCapabilities:"))
        $after | Should -Match '(?m)^  kind: not-an-agent-setting$'
        $after | Should -Match '(?m)^    nested: text$'
        (& $command -ProjectDirectory $directory -InstructionsPath $instructions).changed |
            Should -BeFalse
    }

    It 'refuses a different native agent without modifying the source' {
        $directory = New-SyncFixture 'identity'
        $connectionPath = Join-Path $directory '.mcs\conn.json'
        $connection = Get-Content $connectionPath -Raw | ConvertFrom-Json
        $connection.AgentId = [guid]::NewGuid().ToString()
        $connection | ConvertTo-Json | Set-Content $connectionPath
        $path = Join-Path $directory 'agent.mcs.yml'
        $hash = (Get-FileHash $path).Hash
        { & $command -ProjectDirectory $directory } | Should -Throw '*approved existing Curator*'
        (Get-FileHash $path).Hash | Should -BeExactly $hash
    }

    It 'refuses an ambiguous or expanded YAML boundary without dropping unrelated configuration' {
        $directory = New-SyncFixture 'boundary'
        $path = Join-Path $directory 'agent.mcs.yml'
        $text = [IO.File]::ReadAllText($path).Replace(
            "gptCapabilities:`n", "anotherSetting: retain-me`ngptCapabilities:`n")
        [IO.File]::WriteAllText($path, $text)
        { & $command -ProjectDirectory $directory } | Should -Throw '*Unexpected agent instruction scalar*'
        [IO.File]::ReadAllText($path) | Should -BeExactly $text
    }

    It 'rejects over-budget instructions before touching the sync source' {
        $directory = New-SyncFixture 'budget'
        $path = Join-Path $directory 'agent.mcs.yml'
        $hash = (Get-FileHash $path).Hash
        $instructions = Join-Path $TestDrive 'too-long.txt'
        [IO.File]::WriteAllText($instructions, ('x' * 8001))
        { & $command -ProjectDirectory $directory -InstructionsPath $instructions } |
            Should -Throw '*8000-character budget*'
        (Get-FileHash $path).Hash | Should -BeExactly $hash
    }

    It 'updates only the tool description, retaining the exact action and connection configuration' {
        $directory = New-SyncFixture 'routing'
        $null = New-Item -ItemType Directory -Path (Join-Path $directory 'actions')
        $path = Join-Path $directory 'actions\CapstoneCuratorRegistryLookup.mcs.yml'
        $original = "kind: TaskDialog`r`nmodelDisplayName: ReadRegistryCatalog`r`n" +
            "modelDescription: Existing lookup.`r`noutputs:`r`n  - propertyName: evidenceJson`r`n" +
            "action:`r`n  kind: InvokeFlowTaskAction`r`n" +
            "  flowId: e0e0e0e0-0000-4000-8000-000000000024`r`n" +
            "  connectionProperties:`r`n    mode: Invoker`r`noutputMode: All`r`n"
        [IO.File]::WriteAllText($path, $original)
        $result = & $command -ProjectDirectory $directory -IncludeClassificationRouting
        $after = [IO.File]::ReadAllText($path)
        $result.routing_changed | Should -BeTrue
        [regex]::Replace($after, '(?m)^modelDescription: [^\r\n]+', 'modelDescription: [CHECKED]') |
            Should -BeExactly ([regex]::Replace($original,
                '(?m)^modelDescription: [^\r\n]+', 'modelDescription: [CHECKED]'))
        $description = [regex]::Match($after, '(?m)^modelDescription: ([^\r\n]+)').Groups[1].Value
        $description.Length | Should -BeLessOrEqual 1024
        $description | Should -Match 'nativeRisk\.indicators'
        $description | Should -Match 'exact package name or ID, never the whole request'
        $repeat = & $command -ProjectDirectory $directory -IncludeClassificationRouting
        $repeat.changed | Should -BeFalse
        $repeat.routing_changed | Should -BeFalse
        [IO.File]::ReadAllText($path) | Should -BeExactly $after
    }

    It 'stages tool-first routing before formatting with bounded native security and explicit unknowns' {
        $directory = New-SyncFixture 'tool-first'
        $result = & $command -ProjectDirectory $directory
        $source = [IO.File]::ReadAllText((Join-Path $directory 'agent.mcs.yml'))
        $body = [regex]::Match($source, '(?s)instructions: \|-\n(.*?)\ngptCapabilities:').Groups[1].Value
        $instructions = [regex]::Replace($body, '(?m)^  ', '').TrimEnd("`n")
        $instructions.Length | Should -Be $result.instructions_characters
        $instructions.Length | Should -BeLessOrEqual 8000
        $instructions | Should -Match '\ATOOL FIRST\n'
        $instructions.IndexOf('call ReadRegistryCatalog BEFORE answering') |
            Should -BeLessThan $instructions.IndexOf('CLASSIFICATION OUTPUT')
        $gapRules = $instructions.Substring($instructions.IndexOf('FACTS FIRST, GAPS EXPLICIT'),
            $instructions.IndexOf('CLASSIFICATION OUTPUT') - $instructions.IndexOf('FACTS FIRST, GAPS EXPLICIT'))
        $gapRules | Should -Match 'Missing action/approval/trigger evidence => effective authority not verified'
        $gapRules | Should -Match 'Rules are not observed/enforced acts'
        $gapRules | Should -Match 'Metadata cannot verify content/sensitivity'
        $gapRules | Should -Match 'partial data sources are nonexclusive'
        $gapRules | Should -Match 'BOTH people decisions AND recommendations'
        $gapRules | Should -Match 'People-decision scope not documented'
        $gapRules | Should -Match 'not verified advisory autonomy'
        $instructions | Should -Match '(?s)exact package name/ID,\nnever the whole request'
        $instructions | Should -Match 'catalog candidates page N'
        $instructions | Should -Not -Match '\bSTOP\b'
        $instructions | Should -Match 'Repeat Defender row for EACH returned indicator even for short requests'
        $instructions | Should -Match 'configurationEvidence\.security\.nativeRisk\.indicators'
        $instructions | Should -Match 'true = Active; false = Inactive; null/missing = Status not reported'
        $instructions | Should -Match 'lastUpdatedDateTime'
        $instructions | Should -Match 'null/missing severity = Unscored \(native not assigned\)'
        $instructions | Should -Match 'not_verified means protection not verified'
        $instructions | Should -Match 'Per-indicator severity is NOT overall agent risk'
        $instructions | Should -Match '(?s)truncated evidence is unknown or\npartial, never no risk or safety'
        $instructions | Should -Match 'No standalone/custom risk agent, parallel scoring or evaluation loop'
    }

    It 'rejects <Name> routing metadata before writing either sync file' -TestCases @(
        @{ Name = 'over-budget'; Description = ('x' * 1025) }
        @{ Name = 'leading colon-space'; Description = 'ReadRegistryCatalog: read-only lookup.' }
        @{ Name = 'embedded colon-space'; Description = 'Read-only lookup with indicators: native severity.' }
    ) {
        param($Name, $Description)
        $directory = New-SyncFixture 'routing-invalid'
        $copyRoot = Join-Path $TestDrive 'isolated-transform'
        $copyScripts = Join-Path $copyRoot 'scripts'
        $copyDrafts = Join-Path $copyRoot 'drafts'
        $null = New-Item -ItemType Directory -Path $copyScripts, $copyDrafts,
            (Join-Path $directory 'actions') -Force
        $copyCommand = Join-Path $copyScripts 'Set-CuratorClassificationDraft.ps1'
        Copy-Item -LiteralPath $command -Destination $copyCommand
        $instructions = Join-Path $copyDrafts 'curator-classification-instructions.txt'
        [IO.File]::WriteAllText($instructions, 'Valid local instructions.')
        [IO.File]::WriteAllText(
            (Join-Path $copyDrafts 'curator-registry-classification-tool-description.txt'), $Description)
        $actionPath = Join-Path $directory 'actions\CapstoneCuratorRegistryLookup.mcs.yml'
        $original = "kind: TaskDialog`nmodelDisplayName: ReadRegistryCatalog`n" +
            "modelDescription: Existing lookup.`naction:`n  kind: InvokeFlowTaskAction`n" +
            "  flowId: e0e0e0e0-0000-4000-8000-000000000024`n" +
            "  connectionProperties:`n    mode: Invoker`n"
        [IO.File]::WriteAllText($actionPath, $original)
        $agentPath = Join-Path $directory 'agent.mcs.yml'
        $agentHash = (Get-FileHash $agentPath).Hash
        { & $copyCommand -ProjectDirectory $directory -IncludeClassificationRouting } |
            Should -Throw '*Unexpected Registry tool routing boundary*'
        (Get-FileHash $agentPath).Hash | Should -BeExactly $agentHash
        [IO.File]::ReadAllText($actionPath) | Should -BeExactly $original
    }
}
