#requires -Version 7.2
# Logic behind scripts\Deploy-Kit.ps1. Kept in a module so the offline Pester
# tests can replace every external call (az, Az PowerShell, pac, child scripts).

$script:PhaseOrder = @('Preflight', 'EntraApps', 'SolutionImport', 'PurviewSite', 'Validate')
$script:SolutionImportOrder = @('CapstoneDiscoveryReviewProof', 'CapstoneCatalogCurator')

$script:PhaseInfo = [ordered]@{
    Preflight      = @{
        Summary  = 'Check config values, render the configured copy, check Azure CLI and Az PowerShell are signed in to your tenant and subscription, and check the tools.'
        Required = @('TENANT_ID', 'SUBSCRIPTION_ID', 'POWER_PLATFORM_ENVIRONMENT_ID', 'DATAVERSE_URL')
    }
    EntraApps      = @{
        Summary  = 'Create the Registry and Defender connector app registrations (Initialize-CuratorConnectorApps.ps1 -AuthorizeCreate).'
        Required = @('TENANT_ID', 'OPERATOR_OBJECT_ID')
    }
    SolutionImport = @{
        Summary  = 'Build the solution zips and settings files (Build-KitSolution.ps1), then pac solution import: CapstoneDiscoveryReviewProof, then CapstoneCatalogCurator.'
        Required = @('DATAVERSE_URL', 'POWER_PLATFORM_ENVIRONMENT_ID', 'OPERATOR_DATAVERSE_USER_ID', 'DATAVERSE_BUSINESS_UNIT_ID',
            'REVIEWER_UPN', 'REGISTRY_CONNECTOR_APP_CLIENT_ID', 'DEFENDER_CONNECTOR_APP_CLIENT_ID')
    }
    PurviewSite    = @{
        Summary  = 'Create the locked-down pilot SharePoint site (purview\Initialize-PersonalCareSite.ps1 in Windows PowerShell 5.1: preflight, then -Apply).'
        Required = @('TENANT_DOMAIN_PREFIX', 'SITE_OWNER_UPN', 'PILOT_USER_UPN', 'PILOT_SECURITY_GROUP_ID',
            'PURVIEW_CONFIDENTIAL_LABEL_ID', 'PURVIEW_LABEL_POLICY_ID')
    }
    Validate       = @{
        Summary  = 'Read-only checks: both solutions are in the environment, native authority readback, review flow runtime read.'
        Required = @('DATAVERSE_URL')
    }
}

$script:ManualCheckpoints = [ordered]@{
    Preflight      = @(
        'Licences: Copilot Studio, Power Apps/Automate premium, Purview and Entra ID Governance for the pilot users (SETUP section 1).',
        'Create the pilot security group and put its object ID in PILOT_SECURITY_GROUP_ID (SETUP 4a).'
    )
    EntraApps      = @(
        'Grant admin consent for both connector apps (Entra admin center > App registrations > API permissions).',
        'Create a client secret in the portal only; paste it into the custom connector after import. Never save it in a file.',
        'Put the two client IDs in REGISTRY_CONNECTOR_APP_CLIENT_ID and DEFENDER_CONNECTOR_APP_CLIENT_ID, then rerun with -Resume.'
    )
    SolutionImport = @(
        'Plug-in: build, sign with your own key and register the native authority plug-in (SETUP 5d). It is not in the solution package.',
        'Create the standing policy revision row, then set the cap_KitStandingPolicyRevisionId environment variable (and STANDING_POLICY_REVISION_ID).',
        'Bind any connection references left unbound (Solutions > solution > Connection references) and turn on the flows when the owner agrees.',
        'Copilot Studio: set authentication, share the Catalog Curator with the pilot group only, test in the test pane. Publishing is a separate owner decision.'
    )
    PurviewSite    = @(
        'Purview: publish the sensitivity label policy to the pilot group, set the library default label, and turn on audit.'
    )
    Validate       = @(
        'Entra lifecycle (preview features): access reviews, lifecycle workflows, agent identity sponsors (SETUP section 10).',
        'Agent 365 / Microsoft 365 admin center > Agents: inventory review and block / reassign / delete admin actions.'
    )
}

function Get-KitPhaseOrder { $script:PhaseOrder }

# ---- External seams (replaced by Mock in the Pester tests) -------------------

function Invoke-KitExternal {
    param([Parameter(Mandatory)][string]$FilePath, [string[]]$ArgumentList = @())
    $output = & $FilePath @ArgumentList 2>&1
    $exitCode = $LASTEXITCODE
    $output | ForEach-Object { Write-Host "    $_" }
    if ($exitCode) { throw "$FilePath exited with code $exitCode." }
    return ($output | Out-String)
}

function Get-KitAzCliAccount {
    $json = az account show --query '{tenantId:tenantId, id:id}' -o json 2>$null
    if ($LASTEXITCODE -or -not $json) { return $null }
    return ($json | Out-String | ConvertFrom-Json)
}

function Get-KitAzPowerShellContext {
    if (-not (Get-Command Get-AzContext -ErrorAction SilentlyContinue)) { return $null }
    $context = Get-AzContext
    if (-not $context) { return $null }
    return [pscustomobject]@{ TenantId = [string]$context.Tenant.Id; SubscriptionId = [string]$context.Subscription.Id }
}

function Test-KitCommand([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

function Invoke-KitRender {
    param([string]$KitRoot, [string]$ConfigPath, [string]$RenderDirectory, [string]$ReceiptDirectory)
    if (Test-Path -LiteralPath $RenderDirectory) {
        # Keep receipts that child scripts wrote inside the previous copy.
        $oldReceipts = Join-Path $RenderDirectory '.local-data'
        if (Test-Path -LiteralPath $oldReceipts) {
            $null = New-Item -ItemType Directory -Force -Path $ReceiptDirectory
            Copy-Item -Path (Join-Path $oldReceipts '*') -Destination $ReceiptDirectory -Recurse -Force
        }
        Remove-Item -LiteralPath $RenderDirectory -Recurse -Force
    }
    & (Join-Path $KitRoot 'scripts\New-ConfiguredKit.ps1') -ConfigPath $ConfigPath -OutputDirectory $RenderDirectory -AllowIncomplete | Out-Host
}

function Invoke-KitBuild {
    param([string]$KitRoot, [string]$SourceDirectory, [string]$OutputDirectory, [string]$ConfigPath)
    & (Join-Path $KitRoot 'scripts\Build-KitSolution.ps1') -SourceDirectory $SourceDirectory -OutputDirectory $OutputDirectory -ConfigPath $ConfigPath -Force
}

# ---- Checks -------------------------------------------------------------------

function Get-KitConfig([string]$ConfigPath) {
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw "Config not found: $ConfigPath. Copy config\environment.template.json to config\environment.json and fill it in."
    }
    $values = (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json -AsHashtable).values
    if ($null -eq $values) { throw 'The config file must keep the "values" object from the template.' }
    $resolved = @{}
    foreach ($key in $values.Keys) {
        $value = [string]$values[$key].value
        if (-not [string]::IsNullOrWhiteSpace($value) -and $value -notmatch '^<.*>$') { $resolved[$key] = $value.Trim() }
    }
    return $resolved
}

function Get-KitMissingKeys([hashtable]$Config, [string]$Phase) {
    @($script:PhaseInfo[$Phase].Required | Where-Object { -not $Config.ContainsKey($_) })
}

function Assert-KitTenant([hashtable]$Config) {
    $tenant = $Config.TENANT_ID
    $subscription = $Config.SUBSCRIPTION_ID
    $cli = Get-KitAzCliAccount
    if (-not $cli -or -not $cli.tenantId) { throw 'Azure CLI is not signed in (az account show failed). Sign in to your tenant first; see SETUP section 2.' }
    if ($cli.tenantId -ne $tenant) { throw "Tenant mismatch: Azure CLI is on tenant $($cli.tenantId), config TENANT_ID is $tenant. Stopping." }
    if ($subscription -and $cli.id -ne $subscription) { throw "Subscription mismatch: Azure CLI is on $($cli.id), config SUBSCRIPTION_ID is $subscription. Stopping." }
    $context = Get-KitAzPowerShellContext
    if (-not $context -or -not $context.TenantId) { throw 'Az PowerShell has no context with a tenant ID (Get-AzContext). An empty tenant is "unknown", not OK. Run Connect-AzAccount -Tenant <TENANT_ID> -Subscription <SUBSCRIPTION_ID>.' }
    if ($context.TenantId -ne $tenant) { throw "Tenant mismatch: Az PowerShell is on tenant $($context.TenantId), config TENANT_ID is $tenant. Stopping." }
    if ($subscription -and $context.SubscriptionId -ne $subscription) { throw "Subscription mismatch: Az PowerShell is on $($context.SubscriptionId), config SUBSCRIPTION_ID is $subscription. Stopping." }
    Write-Host "  Tenant check passed (Azure CLI and Az PowerShell: $tenant)."
}

function Assert-KitPacEnvironment([hashtable]$Config) {
    if (-not (Test-KitCommand 'pac')) { throw 'The Power Platform CLI (pac) is not installed. Install it, or import the built zips yourself and rerun with -SolutionImportedManually.' }
    $who = Invoke-KitExternal -FilePath 'pac' -ArgumentList @('org', 'who')
    $url = $Config.DATAVERSE_URL.TrimEnd('/')
    if ($who -notmatch [regex]::Escape($url)) {
        throw "pac is not connected to $url. Select the right profile (pac auth list / pac auth select) and check with pac org who. Stopping."
    }
    if ($Config.POWER_PLATFORM_ENVIRONMENT_ID -and $who -match '(?im)^\s*Environment ID\s*:\s*([0-9a-f-]{36})' -and $Matches[1] -ne $Config.POWER_PLATFORM_ENVIRONMENT_ID) {
        throw "pac is on environment $($Matches[1]), config POWER_PLATFORM_ENVIRONMENT_ID is $($Config.POWER_PLATFORM_ENVIRONMENT_ID). Stopping."
    }
    Write-Host "  pac is connected to $url."
}

# ---- State --------------------------------------------------------------------

function Read-KitState([string]$StatePath) {
    if (Test-Path -LiteralPath $StatePath) { return (Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json -AsHashtable) }
    return @{ phases = @{} }
}

function Save-KitState([hashtable]$State, [string]$StatePath) {
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $StatePath -Parent)
    [IO.File]::WriteAllText($StatePath, ($State | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
}

# ---- Phases -------------------------------------------------------------------

function Invoke-KitPhase {
    param([string]$Phase, [hashtable]$Context)
    $config = $Context.Config
    $missing = Get-KitMissingKeys $config $Phase
    if ($missing) { throw "Fill in these keys in $($Context.ConfigPath), then rerun with -Resume: $($missing -join ', ')" }
    $kit = $Context.RenderDirectory
    $receipts = $Context.ReceiptDirectory
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $null = New-Item -ItemType Directory -Force -Path $receipts

    if (-not $Context.Rendered) {
        Invoke-KitRender -KitRoot $Context.KitRoot -ConfigPath $Context.ConfigPath -RenderDirectory $kit -ReceiptDirectory $receipts
        $Context.Rendered = $true
    }
    Assert-KitTenant $config

    switch ($Phase) {
        'Preflight' {
            foreach ($tool in 'az', 'pac', 'powershell.exe') {
                if (Test-KitCommand $tool) { Write-Host "  Found $tool." }
                else { Write-Warning "$tool was not found. Later phases that need it will stop." }
            }
            if (Test-KitCommand 'pac') { Assert-KitPacEnvironment $config }
        }
        'EntraApps' {
            $scriptPath = Join-Path $kit 'power-platform\catalog-curator\scripts\Initialize-CuratorConnectorApps.ps1'
            $arguments = @('-NoProfile', '-File', $scriptPath, '-ReceiptPath', (Join-Path $receipts "connector-apps-$stamp.jsonl"), '-AuthorizeCreate')
            $previous = Get-ChildItem -LiteralPath $receipts -Filter 'connector-apps-*.jsonl' -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
            if ($previous) { $arguments += @('-ResumeFrom', $previous.FullName) }
            if ($Context.AssignPilotAccess) { $arguments += '-AssignPilotAccess' }
            $null = Invoke-KitExternal -FilePath 'pwsh' -ArgumentList $arguments
        }
        'SolutionImport' {
            $build = Join-Path $Context.WorkDirectory 'solution-build'
            $results = @(Invoke-KitBuild -KitRoot $kit -SourceDirectory (Join-Path $kit 'solution\src') -OutputDirectory $build -ConfigPath $Context.ConfigPath)
            if ($Context.SolutionImportedManually) {
                Write-Host "  -SolutionImportedManually: not running pac. The zips are in $build."
                break
            }
            Assert-KitPacEnvironment $config
            foreach ($name in $script:SolutionImportOrder) {
                $result = $results | Where-Object Solution -EQ $name
                if (-not $result) { throw "Build did not produce $name." }
                Write-Host "  Importing $name (unmanaged, not published) ..."
                $null = Invoke-KitExternal -FilePath 'pac' -ArgumentList @('solution', 'import', '--path', $result.Zip, '--settings-file', $result.Settings, '--async', '--max-async-wait-time', '60')
            }
        }
        'PurviewSite' {
            if (-not (Test-KitCommand 'powershell.exe')) { throw 'Windows PowerShell 5.1 (powershell.exe) is required for the SharePoint Online module.' }
            $scriptPath = Join-Path $kit 'purview\Initialize-PersonalCareSite.ps1'
            # The site script only accepts receipts inside its own copy of the kit.
            $null = Invoke-KitExternal -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-File', $scriptPath, '-Connect', '-ReceiptPath', ".local-data\purview-preflight-$stamp.json")
            $null = Invoke-KitExternal -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-File', $scriptPath, '-Connect', '-Apply', '-ReceiptPath', ".local-data\purview-apply-$stamp.json")
            Copy-Item -Path (Join-Path $kit ".local-data\purview-*-$stamp.json") -Destination $receipts -ErrorAction SilentlyContinue
        }
        'Validate' {
            Assert-KitPacEnvironment $config
            $list = Invoke-KitExternal -FilePath 'pac' -ArgumentList @('solution', 'list')
            $absent = @($script:SolutionImportOrder | Where-Object { $list -notmatch "(?m)^\s*$_\b" })
            if ($absent) { throw "Not found in the environment: $($absent -join ', '). Run the SolutionImport phase first." }
            Write-Host '  Both solutions are in the environment.'
            $null = Invoke-KitExternal -FilePath 'pwsh' -ArgumentList @('-NoProfile', '-File', (Join-Path $kit 'power-platform\scripts\Invoke-NativeAuthorityAuthoring.ps1'), '-Phase', 'Readback')
            $null = Invoke-KitExternal -FilePath 'pwsh' -ArgumentList @('-NoProfile', '-File', (Join-Path $kit 'power-platform\scripts\Read-WorkSurfaceRuntime.ps1'), '-OutputPath', (Join-Path $receipts "review-runtime-$stamp.json"))
        }
    }
}

function Write-KitCheckpoints([string]$Phase) {
    foreach ($item in $script:ManualCheckpoints[$Phase]) { Write-Host "  MANUAL: $item" -ForegroundColor Yellow }
}

function Invoke-DeployKit {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$KitRoot,
        [string]$ConfigPath,
        [ValidateSet('Preflight', 'EntraApps', 'SolutionImport', 'PurviewSite', 'Validate')][string[]]$Phase,
        [switch]$Resume,
        [switch]$AssignPilotAccess,
        [switch]$SolutionImportedManually,
        [string]$WorkDirectory
    )
    if (-not $ConfigPath) { $ConfigPath = Join-Path $KitRoot 'config\environment.json' }
    if (-not $WorkDirectory) { $WorkDirectory = Join-Path $KitRoot '.local-data\deploy-kit' }
    $statePath = Join-Path $WorkDirectory 'state.json'
    $selected = if ($Phase) { @($script:PhaseOrder | Where-Object { $_ -in $Phase }) } else { $script:PhaseOrder }
    $config = Get-KitConfig $ConfigPath
    $state = Read-KitState $statePath

    $context = @{
        KitRoot                  = $KitRoot
        ConfigPath               = $ConfigPath
        Config                   = $config
        WorkDirectory            = $WorkDirectory
        RenderDirectory          = Join-Path $WorkDirectory 'kit'
        ReceiptDirectory         = Join-Path $WorkDirectory 'receipts'
        AssignPilotAccess        = [bool]$AssignPilotAccess
        SolutionImportedManually = [bool]$SolutionImportedManually
        Rendered                 = $false
    }

    $report = foreach ($name in $selected) {
        $previous = $state.phases[$name]
        if ($Resume -and $previous -and $previous.status -eq 'completed') {
            Write-Host "[$name] already completed at $($previous.completedAt); skipping (-Resume)."
            [pscustomobject]@{ Phase = $name; Status = 'skipped' }
            continue
        }
        Write-Host "[$name] $($script:PhaseInfo[$name].Summary)"
        if (-not $PSCmdlet.ShouldProcess("tenant $($config.TENANT_ID)", "Deploy-Kit phase $name")) {
            $missing = Get-KitMissingKeys $config $name
            if ($missing) { Write-Warning "[$name] would stop: fill in $($missing -join ', ')." }
            Write-KitCheckpoints $name
            [pscustomobject]@{ Phase = $name; Status = 'preview' }
            continue
        }
        try {
            Invoke-KitPhase -Phase $name -Context $context
        } catch {
            $state.phases[$name] = @{ status = 'failed'; failedAt = (Get-Date).ToString('o'); message = $_.Exception.Message }
            Save-KitState $state $statePath
            Write-Host "[$name] FAILED: $($_.Exception.Message)" -ForegroundColor Red
            Write-Host 'Fix the cause, then rerun with -Resume to continue from this phase.'
            throw
        }
        $state.phases[$name] = @{ status = 'completed'; completedAt = (Get-Date).ToString('o') }
        Save-KitState $state $statePath
        Write-Host "[$name] completed."
        Write-KitCheckpoints $name
        [pscustomobject]@{ Phase = $name; Status = 'completed' }
    }
    return $report
}

Export-ModuleMember -Function Invoke-DeployKit, Get-KitPhaseOrder
