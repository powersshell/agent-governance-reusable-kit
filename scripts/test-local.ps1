#requires -Version 7.2
<#
.SYNOPSIS
Runs every offline check in the kit. No sign-in, no network, no cloud changes.
.DESCRIPTION
1. Python unit tests (discovery, generators, Catalog Curator contracts and flows,
   solution package sanitizer).
2. Plain PowerShell offline test scripts.
3. Pester tests for Deploy-Kit, the solution package build and the Catalog Curator
   scripts (needs Pester 5.2.2 or later and,
   for some tests, the powershell-yaml module).
4. Purview site fixtures under Windows PowerShell 5.1 (Windows only).
5. Optional: .NET plug-in build and tests when a stable .NET 11 SDK is found.
6. A parse check of every .ps1 file.
.PARAMETER SkipPester
Skip the Pester suite (it takes several minutes).
.PARAMETER DotNetPath
dotnet executable to use for the optional C# tests. Skipped unless it is SDK 11.
#>
[CmdletBinding()]
param(
    [switch]$SkipPester,
    [string]$DotNetPath = 'dotnet'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$failures = [Collections.Generic.List[string]]::new()
Push-Location $root
try {
    if (-not (Get-Command python -ErrorAction SilentlyContinue)) { throw 'Python 3.11 or later is required.' }
    foreach ($directory in @('discovery', 'power-platform\generators',
            'power-platform\catalog-curator\new-curator', 'power-platform\catalog-curator\new-curator\flows',
            'solution\tools')) {
        Write-Host "== Python: $directory"
        & python -B -m unittest discover -s $directory -p 'test_*.py'
        if ($LASTEXITCODE -ne 0) { $failures.Add("python:$directory") }
    }

    foreach ($script in @(
            'power-platform\scripts\Test-NativeAuthorityAuthoring.ps1',
            'power-platform\scripts\Test-PolicySchemaStaging.ps1',
            'power-platform\scripts\Test-WorkSurfacePreflight.ps1',
            'power-platform\scripts\Test-WorkSurfaceReviewStaging.ps1',
            'power-platform\catalog-curator\scripts\Test-CuratorConnectorApps.ps1',
            'power-platform\catalog-curator\new-curator\connectors\Test-RegistryContinuation.ps1')) {
        Write-Host "== PowerShell: $script"
        & pwsh -NoProfile -File (Join-Path $root $script)
        if ($LASTEXITCODE -ne 0) { $failures.Add("pwsh:$script") }
    }

    if (-not $SkipPester) {
        Import-Module Pester -MinimumVersion 5.2.2 -ErrorAction Stop
        if (-not (Get-Module powershell-yaml -ListAvailable | Where-Object Version -eq ([version]'0.4.11'))) {
            throw 'The Pester suite needs powershell-yaml 0.4.11: Install-Module powershell-yaml -RequiredVersion 0.4.11 -Scope CurrentUser'
        }
        Write-Host '== Pester: scripts\tests'
        $kitResult = Invoke-Pester -Path (Join-Path $root 'scripts\tests') -PassThru -Output Minimal
        Write-Host "Pester passed $($kitResult.PassedCount) of $($kitResult.TotalCount)."
        if ($kitResult.FailedCount -or $kitResult.FailedContainers.Count -or $kitResult.PassedCount -eq 0) { $failures.Add('pester:scripts') }
        Write-Host '== Pester: power-platform\catalog-curator\scripts'
        $result = Invoke-Pester -Path (Join-Path $root 'power-platform\catalog-curator\scripts') -PassThru -Output Minimal
        Write-Host "Pester passed $($result.PassedCount) of $($result.TotalCount)."
        if ($result.FailedCount -or $result.FailedContainers.Count -or $result.PassedCount -eq 0) { $failures.Add('pester:catalog-curator') }
    }

    if ($IsWindows -and (Get-Command powershell.exe -ErrorAction SilentlyContinue)) {
        Write-Host '== Windows PowerShell 5.1: purview\Test-InitializePersonalCareSite.ps1'
        & powershell.exe -NoProfile -NonInteractive -File (Join-Path $root 'purview\Test-InitializePersonalCareSite.ps1')
        if ($LASTEXITCODE -ne 0) { $failures.Add('winps:purview') }
    } else {
        Write-Warning 'Windows PowerShell 5.1 not available; Purview site fixtures were not run.'
    }

    $dotnet = Get-Command $DotNetPath -CommandType Application -ErrorAction SilentlyContinue
    if ($dotnet -and ((& $dotnet.Source --version) -match '^11\.')) {
        Write-Host '== .NET: native authority plug-in restore, build and tests'
        # Test-NativeAuthorityServerLocal.ps1 builds with --no-restore, so restore the locked packages first.
        foreach ($project in @('azure\native-authority-server\NativeAuthority.Server.csproj',
                'azure\native-authority-server-tests\NativeAuthority.Server.Tests.csproj')) {
            & $dotnet.Source restore (Join-Path $root $project) --locked-mode --verbosity minimal
            if ($LASTEXITCODE -ne 0) { $failures.Add("dotnet-restore:$project") }
        }
        & pwsh -NoProfile -File (Join-Path $root 'power-platform\scripts\Test-NativeAuthorityServerLocal.ps1') -DotNetPath $dotnet.Source
        if ($LASTEXITCODE -ne 0) { $failures.Add('dotnet:native-authority') }
    } else {
        Write-Warning '.NET SDK 11 not found; C# plug-in tests were not run. Install .NET SDK 11 to run them.'
    }

    $files = @(Get-ChildItem -LiteralPath $root -Filter '*.ps1' -Recurse -File |
            Where-Object { $_.FullName -notmatch '\\(\.git|\.local-data|bin|obj)\\' })
    foreach ($file in $files) {
        $tokens = $null; $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
        if ($errors.Count) { $failures.Add("parse:$($file.Name)") }
    }
    Write-Host "Parsed $($files.Count) PowerShell files."
} finally { Pop-Location }

if ($failures.Count) { throw ('Offline checks failed: ' + ($failures -join ', ')) }
Write-Host 'All offline checks passed. No cloud requests were made.'
