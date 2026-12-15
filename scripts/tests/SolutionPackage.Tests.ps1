#requires -Version 7.2
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    function Get-ZipEntryNames([string]$Path) {
        $zip = [IO.Compression.ZipFile]::OpenRead($Path)
        try { @($zip.Entries.FullName) } finally { $zip.Dispose() }
    }

    function New-TestConfig([string]$Path, [hashtable]$Override = @{}) {
        $values = @{}
        $template = (Get-Content (Join-Path $script:Root 'config\environment.template.json') -Raw | ConvertFrom-Json -AsHashtable).values
        foreach ($key in $template.Keys) { if (-not $template[$key].derived) { $values[$key] = @{ value = $template[$key].example } } }
        foreach ($key in $Override.Keys) { $values[$key] = @{ value = $Override[$key] } }
        @{ values = $values } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Path
    }
}

Describe 'Build-KitSolution' {
    BeforeEach {
        $run = Join-Path $TestDrive ([guid]::NewGuid())
        $script:Source = Join-Path $run 'src'
        $script:Out = Join-Path $run 'out'
        $solution = Join-Path $script:Source 'Sample'
        $null = New-Item -ItemType Directory -Force -Path (Join-Path $solution 'CanvasApps\app_DocumentUri.msapp.src\Src'), (Join-Path $solution 'environmentvariabledefinitions\cap_KitTenantId')
        Set-Content (Join-Path $solution 'solution.xml') '<ImportExportXml />'
        Set-Content -LiteralPath (Join-Path $solution '[Content_Types].xml') '<Types />'
        Set-Content (Join-Path $solution 'CanvasApps\app_DocumentUri.msapp.src\Src\App.pa.yaml') 'App: {}'
        Set-Content (Join-Path $solution 'environmentvariabledefinitions\cap_KitTenantId\environmentvariabledefinition.xml') `
            '<environmentvariabledefinition schemaname="cap_KitTenantId"><defaultvalue>1234</defaultvalue></environmentvariabledefinition>'
        Set-Content (Join-Path $solution 'customizations.xml') @'
<ImportExportXml><connectionreferences>
  <connectionreference connectionreferencelogicalname="cap_WorkbenchApprovals"><connectorid>/providers/Microsoft.PowerApps/apis/shared_approvals</connectorid></connectionreference>
  <connectionreference connectionreferencelogicalname="cap_WorkbenchDataverse"><connectorid>/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps</connectorid></connectionreference>
  <connectionreference connectionreferencelogicalname="cap_WorkbenchAdvisor"><connectorid>/providers/Microsoft.PowerApps/apis/shared_microsoftcopilotstudio</connectorid></connectionreference>
</connectionreferences></ImportExportXml>
'@
        $script:Config = Join-Path $TestDrive 'environment.json'
        @{ values = @{
                WORKBENCH_APPROVALS_CONNECTION_ID = @{ value = 'abc123' }
                DATAVERSE_CONNECTION_SUFFIX       = @{ value = '<DATAVERSE_CONNECTION_SUFFIX>' }
            } } | ConvertTo-Json -Depth 4 | Set-Content $script:Config
    }

    It 'packs the solution and canvas app with the entry names Power Platform expects' {
        $result = & (Join-Path $script:Root 'scripts\Build-KitSolution.ps1') -SourceDirectory $script:Source -OutputDirectory $script:Out -ConfigPath $script:Config 6>$null
        $result.Solution | Should -Be 'Sample'
        $entries = Get-ZipEntryNames $result.Zip
        $entries | Should -Contain 'CanvasApps/app_DocumentUri.msapp'
        $entries | Should -Contain 'environmentvariabledefinitions/cap_KitTenantId/environmentvariabledefinition.xml'
        $entries | Should -Contain '[Content_Types].xml'
        $entries | Where-Object { $_ -match '\.src|\\' } | Should -BeNullOrEmpty

        $unpacked = Join-Path $script:Out 'unpacked'
        [IO.Compression.ZipFile]::ExtractToDirectory($result.Zip, $unpacked)
        Get-ZipEntryNames (Join-Path $unpacked 'CanvasApps\app_DocumentUri.msapp') | Should -Be @('Src\App.pa.yaml')
        Test-Path (Join-Path $script:Source 'Sample\CanvasApps\app_DocumentUri.msapp.src') | Should -BeTrue
    }

    It 'writes a pac deployment settings file from the package and your config' {
        $result = & (Join-Path $script:Root 'scripts\Build-KitSolution.ps1') -SourceDirectory $script:Source -OutputDirectory $script:Out -ConfigPath $script:Config 6>$null
        $settings = Get-Content $result.Settings -Raw | ConvertFrom-Json
        $settings.EnvironmentVariables[0].SchemaName | Should -Be 'cap_KitTenantId'
        $settings.EnvironmentVariables[0].Value | Should -Be '1234'
        $byName = @{}; $settings.ConnectionReferences | ForEach-Object { $byName[$_.LogicalName] = $_ }
        $byName.cap_WorkbenchApprovals.ConnectionId | Should -Be 'abc123'
        $byName.cap_WorkbenchApprovals.ConnectorId | Should -Be '/providers/Microsoft.PowerApps/apis/shared_approvals'
        $byName.cap_WorkbenchDataverse.ConnectionId | Should -Be ''
        $byName.cap_WorkbenchAdvisor.ConnectionId | Should -Be ''
        $result.Unbound | Should -Be @('cap_WorkbenchDataverse', 'cap_WorkbenchAdvisor')
    }

    It 'does not replace earlier output without -Force' {
        & (Join-Path $script:Root 'scripts\Build-KitSolution.ps1') -SourceDirectory $script:Source -OutputDirectory $script:Out -ConfigPath $script:Config 6>$null | Out-Null
        { & (Join-Path $script:Root 'scripts\Build-KitSolution.ps1') -SourceDirectory $script:Source -OutputDirectory $script:Out -ConfigPath $script:Config 6>$null } | Should -Throw '*-Force*'
    }

    It 'builds the shipped package source' {
        $result = & (Join-Path $script:Root 'scripts\Build-KitSolution.ps1') -OutputDirectory $script:Out -ConfigPath (Join-Path $TestDrive 'none.json') 6>$null
        $result.Solution | Should -Be @('CapstoneCatalogCurator', 'CapstoneDiscoveryReviewProof')
        ($result | Where-Object Solution -EQ 'CapstoneDiscoveryReviewProof').EnvironmentVariables | Should -Be 5
        Get-ZipEntryNames ($result | Where-Object Solution -EQ 'CapstoneDiscoveryReviewProof').Zip |
            Should -Contain 'CanvasApps/cap_capstonegovernanceworkbench_65491_DocumentUri.msapp'
    }
}

Describe 'New-ConfiguredKit with the solution package' {
    It 'derives the four authority role IDs the package uses and renders topic data files' {
        $config = Join-Path $TestDrive 'environment.json'
        New-TestConfig $config @{
            PURVIEW_CONNECTOR_ID            = '<PURVIEW_CONNECTOR_ID>'
            WORKBENCH_SOURCE_AGENT_B_BOT_ID = ''
        }
        $out = Join-Path $TestDrive 'kit-examples'
        $log = & (Join-Path $script:Root 'scripts\New-ConfiguredKit.ps1') -ConfigPath $config -OutputDirectory $out 6>&1 3>$null | Out-String
        # Example inputs derive the example role IDs, so the shipped package is internally consistent.
        $log | Should -Match 'AUTHORITY_BOARD_RECORDER_ROLE_ID: e1087753-7b58-5325-a93f-631b56060540'
        $log | Should -Match 'AUTHORITY_SPONSOR_ROLE_ID: 1342c3a2-8ffe-5ccf-b6cc-0a3cb7d8ba92'
        $log | Should -Match 'AUTHORITY_PREPARATION_READER_ROLE_ID: e37bb1bc-e987-5148-92d6-884f6313036f'
        $log | Should -Match 'BOARD_ROLE_ID: e412ec1c-1252-5cad-ae57-20a63071f76f'

        $tenant = '0f0f0f0f-1234-4abc-8def-123456789abc'
        New-TestConfig $config @{ TENANT_ID = $tenant }
        $out = Join-Path $TestDrive 'kit-custom'
        & (Join-Path $script:Root 'scripts\New-ConfiguredKit.ps1') -ConfigPath $config -OutputDirectory $out 6>$null 3>$null
        $topic = 'solution\src\CapstoneCatalogCurator\botcomponents\cap_catalogcurator_20261208.topic.CuratorBoardIntakeTriage\data'
        Get-Content (Join-Path $out $topic) -Raw | Should -Match $tenant
        $customizations = Get-Content (Join-Path $out 'solution\src\CapstoneDiscoveryReviewProof\customizations.xml') -Raw
        $customizations | Should -Not -Match 'e1087753-7b58-5325-a93f-631b56060540'
        $image = 'solution\src\CapstoneDiscoveryReviewProof\CanvasApps\cap_capstonegovernanceworkbench_65491_BackgroundImageUri'
        (Get-FileHash (Join-Path $out $image)).Hash | Should -Be (Get-FileHash (Join-Path $script:Root $image)).Hash
    }
}
