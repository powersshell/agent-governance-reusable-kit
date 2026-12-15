#requires -Version 7.2
<#
.SYNOPSIS
Packs the kit's Power Platform solution source into importable solution zips.
.DESCRIPTION
Reads each solution folder under solution\src (normally the copy that
New-ConfiguredKit.ps1 has personalised with your IDs) and writes, per solution:

  <Name>.zip            the unmanaged solution, ready for `pac solution import`
  <Name>.settings.json  a deployment settings file for `pac solution import --settings-file`
                        (environment variable values and connection references)

Canvas app folders (*.msapp.src) are packed back into .msapp files first.

Offline only: no sign-in, no network calls, no cloud changes.
.PARAMETER SourceDirectory
Folder that holds one sub-folder per solution (each with a solution.xml).
.PARAMETER OutputDirectory
Where to write the zips and settings files. Existing files for the same
solution are replaced only with -Force.
.PARAMETER ConfigPath
Your config\environment.json. Used only to fill connection references in the
settings file; without it every connection reference is left unbound.
.PARAMETER SolutionName
Build only these solutions (folder names). Default: all of them.
.EXAMPLE
pwsh -NoProfile -File .\scripts\Build-KitSolution.ps1 -SourceDirectory .\.local-data\configured-kit\solution\src
#>
[CmdletBinding()]
param(
    [string]$SourceDirectory = (Join-Path (Split-Path $PSScriptRoot -Parent) 'solution\src'),
    [string]$OutputDirectory = (Join-Path (Split-Path $PSScriptRoot -Parent) '.local-data\solution-build'),
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'config\environment.json'),
    [string[]]$SolutionName,
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$root = Split-Path $PSScriptRoot -Parent
$referenceSpecPath = Join-Path $root 'solution\connection-references.json'

function New-ZipFromFolder([string]$Folder, [string]$ZipPath, [string]$Separator) {
    $base = [IO.Path]::GetFullPath($Folder).TrimEnd('\', '/')
    $stream = [IO.File]::Open($ZipPath, [IO.FileMode]::CreateNew)
    try {
        $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($file in Get-ChildItem -LiteralPath $base -Recurse -File | Sort-Object FullName) {
                $name = $file.FullName.Substring($base.Length + 1) -replace '[\\/]', $Separator
                $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $name, [IO.Compression.CompressionLevel]::Optimal)
            }
        } finally { $archive.Dispose() }
    } finally { $stream.Dispose() }
}

function Get-ConfigValue([hashtable]$Config, [string]$Key) {
    if (-not $Config -or -not $Key -or -not $Config.ContainsKey($Key)) { return $null }
    $value = [string]$Config[$Key].value
    if ([string]::IsNullOrWhiteSpace($value) -or $value -match '^<.*>$') { return $null }
    return $value.Trim()
}

$source = [IO.Path]::GetFullPath($SourceDirectory)
if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw "Solution source not found: $source" }
$folders = @(Get-ChildItem -LiteralPath $source -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'solution.xml') })
if ($SolutionName) {
    $unknown = @($SolutionName | Where-Object { $_ -notin $folders.Name })
    if ($unknown) { throw "Unknown solution(s): $($unknown -join ', '). Available: $($folders.Name -join ', ')" }
    $folders = @($folders | Where-Object Name -In $SolutionName)
}
if (-not $folders) { throw "No solution folders (with solution.xml) under $source" }

$config = $null
if ($ConfigPath -and (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    $config = (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json -AsHashtable).values
}
$referenceSpec = (Get-Content -LiteralPath $referenceSpecPath -Raw | ConvertFrom-Json -AsHashtable).references

$output = [IO.Path]::GetFullPath($OutputDirectory)
$null = New-Item -ItemType Directory -Force -Path $output
$results = foreach ($folder in $folders) {
    $zipPath = Join-Path $output "$($folder.Name).zip"
    $settingsPath = Join-Path $output "$($folder.Name).settings.json"
    foreach ($path in $zipPath, $settingsPath) {
        if (Test-Path -LiteralPath $path) {
            if (-not $Force) { throw "Output already exists: $path (use -Force to replace it)." }
            Remove-Item -LiteralPath $path -Force
        }
    }

    $staging = Join-Path $output ".staging-$($folder.Name)"
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    Copy-Item -LiteralPath $folder.FullName -Destination $staging -Recurse
    try {
        # Canvas app packages store their entry names with backslashes, as Power Apps writes them.
        foreach ($app in @(Get-ChildItem -LiteralPath $staging -Recurse -Directory -Filter '*.msapp.src')) {
            $msapp = Join-Path $app.Parent.FullName ($app.Name -replace '\.src$', '')
            New-ZipFromFolder $app.FullName $msapp '\'
            Remove-Item -LiteralPath $app.FullName -Recurse -Force
        }
        New-ZipFromFolder $staging $zipPath '/'

        $variables = foreach ($definition in @(Get-ChildItem -LiteralPath (Join-Path $staging 'environmentvariabledefinitions') -Recurse -Filter 'environmentvariabledefinition.xml' -ErrorAction SilentlyContinue | Sort-Object FullName)) {
            $xml = [xml](Get-Content -LiteralPath $definition.FullName -Raw)
            [ordered]@{
                SchemaName = $xml.environmentvariabledefinition.schemaname
                Value      = [string]$xml.environmentvariabledefinition.defaultvalue
            }
        }

        $customizations = [xml](Get-Content -LiteralPath (Join-Path $staging 'customizations.xml') -Raw)
        $unbound = [Collections.Generic.List[string]]::new()
        $references = foreach ($reference in @($customizations.SelectNodes('//connectionreferences/connectionreference'))) {
            $logicalName = $reference.connectionreferencelogicalname
            $spec = $referenceSpec[$logicalName]
            $value = if ($spec) { Get-ConfigValue $config $spec.configKey }
            $connectionId = if ($value) { [string]::Format($spec.format, $value) } else { '' }
            if (-not $connectionId) { $unbound.Add($logicalName) }
            [ordered]@{
                LogicalName  = $logicalName
                ConnectionId = $connectionId
                ConnectorId  = [string]$reference.SelectSingleNode('connectorid').InnerText
            }
        }

        $settings = [ordered]@{
            EnvironmentVariables = @($variables)
            ConnectionReferences = @($references)
        }
        [IO.File]::WriteAllText($settingsPath, ($settings | ConvertTo-Json -Depth 5) + "`n", [Text.UTF8Encoding]::new($false))
    } finally {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    }

    [pscustomobject]@{
        Solution             = $folder.Name
        Zip                  = $zipPath
        Settings             = $settingsPath
        EnvironmentVariables = @($variables).Count
        ConnectionReferences = @($references).Count
        Unbound              = @($unbound)
    }
}

foreach ($result in $results) {
    Write-Host "$($result.Solution): $($result.Zip)"
    Write-Host "  settings: $($result.Settings) ($($result.EnvironmentVariables) environment variables, $($result.ConnectionReferences) connection references)"
    if ($result.Unbound.Count) {
        Write-Host "  left unbound (pick the connection after import): $($result.Unbound -join ', ')"
    }
}
$results
