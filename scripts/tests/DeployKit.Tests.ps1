#requires -Version 7.2
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\DeployKit.psm1') -Force

    function New-TestConfig([string]$Path, [hashtable]$Override = @{}) {
        $values = @{}
        $template = (Get-Content (Join-Path $PSScriptRoot '..\..\config\environment.template.json') -Raw | ConvertFrom-Json -AsHashtable).values
        foreach ($key in $template.Keys) { $values[$key] = @{ value = $template[$key].example } }
        foreach ($key in $Override.Keys) { $values[$key] = @{ value = $Override[$key] } }
        @{ values = $values } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Path
    }

    function Invoke-Kit([hashtable]$Extra = @{}) {
        $arguments = @{ KitRoot = $TestDrive; ConfigPath = $script:Config; WorkDirectory = $script:Work; Confirm = $false }
        foreach ($key in $Extra.Keys) { $arguments[$key] = $Extra[$key] }
        Invoke-DeployKit @arguments 6>$null
    }

    function Get-CallIndex([string]$Pattern) {
        for ($i = 0; $i -lt $global:DeployKitTestCalls.Count; $i++) { if ($global:DeployKitTestCalls[$i] -match $Pattern) { return $i } }
        return -1
    }
}

AfterAll { Remove-Variable -Name DeployKitTestCalls, DeployKitFailPurview -Scope Global -ErrorAction SilentlyContinue }

Describe 'Deploy-Kit' {
    BeforeEach {
        $script:Config = Join-Path $TestDrive 'environment.json'
        $script:Work = Join-Path $TestDrive ('work-' + [guid]::NewGuid())
        New-TestConfig $script:Config
        $global:DeployKitTestCalls = [Collections.Generic.List[string]]::new()
        $global:DeployKitFailPurview = $false

        Mock -ModuleName DeployKit Get-KitAzCliAccount { [pscustomobject]@{ tenantId = 'e0e0e0e0-0000-4000-8000-000000000001'; id = 'e0e0e0e0-0000-4000-8000-000000000002' } }
        Mock -ModuleName DeployKit Get-KitAzPowerShellContext { [pscustomobject]@{ TenantId = 'e0e0e0e0-0000-4000-8000-000000000001'; SubscriptionId = 'e0e0e0e0-0000-4000-8000-000000000002' } }
        Mock -ModuleName DeployKit Test-KitCommand { $true }
        Mock -ModuleName DeployKit Invoke-KitRender { }
        Mock -ModuleName DeployKit Invoke-KitBuild {
            foreach ($name in 'CapstoneCatalogCurator', 'CapstoneDiscoveryReviewProof') {
                [pscustomobject]@{ Solution = $name; Zip = "$name.zip"; Settings = "$name.settings.json" }
            }
        }
        Mock -ModuleName DeployKit Invoke-KitExternal {
            $line = "$FilePath $($ArgumentList -join ' ')"
            $global:DeployKitTestCalls.Add($line)
            if ($global:DeployKitFailPurview -and $line -match 'Initialize-PersonalCareSite') { throw 'powershell.exe exited with code 1.' }
            if ($line -eq 'pac org who') { return "Org URL: https://example-org.crm.dynamics.com/`nEnvironment ID: e0e0e0e0-0000-4000-8000-000000000003" }
            if ($line -eq 'pac solution list') { return "CapstoneDiscoveryReviewProof  1.0`nCapstoneCatalogCurator  1.0" }
            return ''
        }
    }

    It 'runs every phase in the fixed order and imports the core solution before the curator' {
        $report = Invoke-Kit
        $report.Phase | Should -Be (Get-KitPhaseOrder)
        $report.Status | Should -Be (@('completed') * 5)
        $core = Get-CallIndex '^pac solution import --path CapstoneDiscoveryReviewProof\.zip --settings-file CapstoneDiscoveryReviewProof\.settings\.json'
        $curator = Get-CallIndex '^pac solution import --path CapstoneCatalogCurator\.zip'
        $core | Should -BeGreaterThan (Get-CallIndex 'Initialize-CuratorConnectorApps.*-AuthorizeCreate')
        $curator | Should -BeGreaterThan $core
        Get-CallIndex 'Initialize-PersonalCareSite.*-Apply' | Should -BeGreaterThan $curator
        Get-CallIndex 'Read-WorkSurfaceRuntime' | Should -BeGreaterThan (Get-CallIndex 'Initialize-PersonalCareSite.*-Apply')
        $global:DeployKitTestCalls | Where-Object { $_ -match 'publish' } | Should -BeNullOrEmpty
        Should -Invoke -ModuleName DeployKit Get-KitAzCliAccount -Times 5 -Exactly
        Should -Invoke -ModuleName DeployKit Invoke-KitRender -Times 1 -Exactly
    }

    It 'keeps the fixed order when phases are given out of order' {
        $report = Invoke-Kit @{ Phase = @('Validate', 'EntraApps') }
        $report.Phase | Should -Be @('EntraApps', 'Validate')
    }

    It '-WhatIf makes no external calls and writes no state' {
        $report = Invoke-Kit @{ WhatIf = $true }
        $report.Status | Should -Be (@('preview') * 5)
        Should -Invoke -ModuleName DeployKit Invoke-KitExternal -Times 0 -Exactly
        Should -Invoke -ModuleName DeployKit Get-KitAzCliAccount -Times 0 -Exactly
        Should -Invoke -ModuleName DeployKit Get-KitAzPowerShellContext -Times 0 -Exactly
        Should -Invoke -ModuleName DeployKit Invoke-KitRender -Times 0 -Exactly
        Should -Invoke -ModuleName DeployKit Invoke-KitBuild -Times 0 -Exactly
        Test-Path $script:Work | Should -BeFalse
    }

    It '-Resume skips completed phases and retries the failed one' {
        $global:DeployKitFailPurview = $true

        { Invoke-Kit } | Should -Throw '*exited with code 1*'
        $state = Get-Content (Join-Path $script:Work 'state.json') -Raw | ConvertFrom-Json -AsHashtable
        $state.phases.SolutionImport.status | Should -Be 'completed'
        $state.phases.PurviewSite.status | Should -Be 'failed'
        $state.phases.ContainsKey('Validate') | Should -BeFalse

        $global:DeployKitFailPurview = $false
        $global:DeployKitTestCalls.Clear()
        $report = Invoke-Kit @{ Resume = $true }
        $report.Status | Should -Be @('skipped', 'skipped', 'skipped', 'completed', 'completed')
        Get-CallIndex 'pac solution import|Initialize-CuratorConnectorApps' | Should -Be -1
        Get-CallIndex 'Initialize-PersonalCareSite.*-Apply' | Should -BeGreaterOrEqual 0
    }

    It 'stops before any change when Azure CLI is on another tenant' {
        Mock -ModuleName DeployKit Get-KitAzCliAccount { [pscustomobject]@{ tenantId = '11111111-1111-4111-8111-111111111111'; id = 'e0e0e0e0-0000-4000-8000-000000000002' } }
        { Invoke-Kit } | Should -Throw '*Tenant mismatch*'
        Should -Invoke -ModuleName DeployKit Invoke-KitExternal -Times 0 -Exactly
        (Get-Content (Join-Path $script:Work 'state.json') -Raw | ConvertFrom-Json).phases.Preflight.status | Should -Be 'failed'
    }

    It 'stops when Az PowerShell has no tenant' {
        Mock -ModuleName DeployKit Get-KitAzPowerShellContext { [pscustomobject]@{ TenantId = ''; SubscriptionId = '' } }
        { Invoke-Kit } | Should -Throw '*Az PowerShell*unknown*'
        Should -Invoke -ModuleName DeployKit Invoke-KitExternal -Times 0 -Exactly
    }

    It 'stops when pac points at another Dataverse environment' {
        Mock -ModuleName DeployKit Invoke-KitExternal { 'Org URL: https://other-org.crm.dynamics.com/' }
        { Invoke-Kit @{ Phase = 'SolutionImport' } } | Should -Throw '*pac is not connected*'
        Should -Invoke -ModuleName DeployKit Invoke-KitExternal -Times 0 -Exactly -ParameterFilter { $ArgumentList -contains 'import' }
    }

    It 'stops a phase whose values are still placeholders, before signing in' {
        New-TestConfig $script:Config @{ REGISTRY_CONNECTOR_APP_CLIENT_ID = '<REGISTRY_CONNECTOR_APP_CLIENT_ID>' }
        { Invoke-Kit @{ Phase = 'SolutionImport' } } | Should -Throw '*REGISTRY_CONNECTOR_APP_CLIENT_ID*'
        Should -Invoke -ModuleName DeployKit Get-KitAzCliAccount -Times 0 -Exactly
    }

    It '-SolutionImportedManually builds the package without running pac import' {
        Invoke-Kit @{ Phase = 'SolutionImport'; SolutionImportedManually = $true } | Out-Null
        Should -Invoke -ModuleName DeployKit Invoke-KitBuild -Times 1 -Exactly
        Get-CallIndex 'pac solution import' | Should -Be -1
    }
}
