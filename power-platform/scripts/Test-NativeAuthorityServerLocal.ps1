[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$DotNetPath = 'dotnet',
    [ValidateNotNullOrEmpty()]
    [string]$ResultsDirectory
)

$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$server = Join-Path $root 'azure\native-authority-server\NativeAuthority.Server.csproj'
$tests = Join-Path $root 'azure\native-authority-server-tests\NativeAuthority.Server.Tests.csproj'
$settings = Join-Path $root 'azure\native-authority-server-tests\local.runsettings'
$proposal = Join-Path $root 'azure\native-authority-server\proposed-metadata-and-steps.json'

Get-Content -LiteralPath $proposal -Raw | ConvertFrom-Json | Out-Null
$dotnet = (Get-Command $DotNetPath -CommandType Application -ErrorAction Stop).Source
$versionOutput = & $dotnet --version
if ($LASTEXITCODE -ne 0 -or ($versionOutput | Out-String).Trim() -cnotmatch '^11\.\d+\.\d+$') {
    throw 'A stable .NET SDK 11 is required. Select it with -DotNetPath; no older SDK fallback or native action is permitted.'
}
& $dotnet build $server --no-restore --configuration Release --verbosity quiet
if ($LASTEXITCODE -ne 0) { throw 'Local Framework adapter build failed. No native action was attempted.' }
$resultArguments = @()
if ($ResultsDirectory) {
    $resultArguments = @('--results-directory', [IO.Path]::GetFullPath($ResultsDirectory),
        '--logger', 'trx;LogFileName=native-authority.trx')
}
& $dotnet test $tests --no-restore --configuration Release --settings $settings --verbosity minimal --logger 'console;verbosity=minimal' @resultArguments
if ($LASTEXITCODE -ne 0) { throw 'Local authority tests failed. No native action was attempted.' }
Write-Output 'LOCAL ONLY: build and synthetic tests passed; registration, caller-channel, transaction and native enforcement proof remain gated.'
