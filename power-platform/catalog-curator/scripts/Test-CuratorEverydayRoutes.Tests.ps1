BeforeAll {
    Import-Module powershell-yaml -RequiredVersion 0.4.11
    $root = Join-Path $PSScriptRoot '..\drafts'
    $script:router = Get-Content -Raw (Join-Path $root 'curator-everyday-router.topic.mcs.yml') | ConvertFrom-Yaml
    $script:detail = Get-Content -Raw (Join-Path $root 'curator-evidence-details.topic.mcs.yml') | ConvertFrom-Yaml
    $script:fallback = Get-Content -Raw (Join-Path $root 'curator-capabilities-fallback.topic.mcs.yml') | ConvertFrom-Yaml
    $script:actions = @{}
    function Find-RouterActions($Value) {
        if ($Value -is [Collections.IDictionary]) {
            if ($Value.id) { $actions[$Value.id] = $Value }
            foreach ($child in $Value.Values) { Find-RouterActions $child }
        } elseif ($Value -is [Collections.IEnumerable] -and $Value -isnot [string]) {
            foreach ($child in $Value) { Find-RouterActions $child }
        }
    }
    Find-RouterActions $router
    function Get-RouterPattern([string]$Expression, [int]$Index = 0) {
        [regex]::Matches($Expression, '"([^"]+)"\s*,\s*MatchOptions\.Complete')[ $Index ].Groups[1].Value
    }
    function Get-RoutedName([string]$Text) {
        foreach ($index in @(0, 1)) {
            $pattern = Get-RouterPattern $actions.extractEverydayAgent.value $index
            $match = [regex]::Match($Text.Trim(), '\A(?:' + $pattern + ')\z', 'IgnoreCase')
            if ($match.Success) { return $match.Groups['agentName'].Value }
        }
        return ''
    }
}
Describe 'Everyday Advisor routes (local regex/schema contract, not native execution)' {
    It 'recognizes catalog and reuse questions while leaving explicit routes and unrelated requests alone' {
        $pattern = Get-RouterPattern $router.beginDialog.condition
        foreach ($text in @('Is Product Checker a good candidate for the catalog?', 'Tell me about Product Checker',
            'Is Product Checker risky?', 'Can we reuse Product Checker?', 'Find duplicates for Product Checker',
            'We need an agent that answers product questions for customers', 'Check before you build', 'Reuse')) {
            [regex]::IsMatch($text, '\A(?:' + $pattern + ')\z', 'IgnoreCase') | Should -BeTrue -Because $text
        }
        foreach ($text in @('Classify Product Checker', 'Review duplicates for Product Checker',
            'Show evidence details', 'Delete Product Checker', 'Publish an agent', 'hello')) {
            [regex]::IsMatch($text, '\A(?:' + $pattern + ')\z', 'IgnoreCase') | Should -BeFalse -Because $text
        }
    }
    It 'extracts names from supported questions rather than sending the whole question to the source' {
        foreach ($text in @('Is Product Checker a good candidate for the catalog?', 'Tell me about Product Checker.',
            'Can we reuse Product Checker?', 'Find duplicates for Product Checker')) {
            Get-RoutedName $text | Should -BeExactly 'Product Checker'
        }
        Get-RoutedName 'Reuse' | Should -BeNullOrEmpty
        Get-RoutedName "Tell me about Product Checker`nThen delete it" | Should -BeNullOrEmpty
        $actions.askEverydayAgentName.kind | Should -Be 'Question'
        $actions.askEverydayAgentName.prompt | Should -Match '^Which agent\?'
    }
    It 'keeps proposed needs separate from agent identity and redirects to the existing guarded comparator' {
        $pattern = Get-RouterPattern $actions.extractRequestedCapability.value
        $match = [regex]::Match('We need an agent that answers product questions for customers', '\A(?:' + $pattern + ')\z', 'IgnoreCase')
        $match.Groups['need'].Value | Should -BeExactly 'that answers product questions for customers'
        $actions.compareRequestedCapability.dialog | Should -Be 'cap_catalogcurator_20261208.topic.CuratorExplicitDuplicateReview'
        @($actions.compareRequestedCapability.input.binding.Keys) | Should -Be @('RequestedCapability')
        $actions.guardRequestedCapability.conditions[0].condition | Should -Match 'Len\(Topic.Need\) > 1000'
        $actions.classifyNamedAgent.input.binding.RoutedAgent | Should -Be '=TrimEnds(Topic.AgentName)'
        $actions.reviewNamedAgent.input.binding.RoutedAgent | Should -Be '=TrimEnds(Topic.AgentName)'
        @($actions.Values | Where-Object kind -in @('InvokeFlowAction', 'InvokeAIBuilderModelAction')).Count | Should -Be 0
    }
    It 'offers the last evidence without new collection and provides a useful fallback menu' {
        $detail.beginDialog.actions[0].elseActions[0].activity | Should -Match 'Global.LastAdvisorEvidence'
        $detail.beginDialog.actions[0].conditions[0].actions[0].activity | Should -Match 'no completed catalog comparison'
        $fallback.beginDialog.kind | Should -Be 'OnUnknownIntent'
        $fallback.beginDialog.actions[0].conditions[0].actions[0].activity | Should -Match 'Tell me about Product Checker'
        $fallback.beginDialog.actions[0].conditions[0].actions[0].activity | Should -Match 'people make approval decisions'
        $fallback.beginDialog.actions[0].elseActions[0].dialog | Should -Be 'cap_catalogcurator_20261208.topic.Escalate'
    }
}
