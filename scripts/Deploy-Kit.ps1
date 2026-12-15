#requires -Version 7.2
<#
.SYNOPSIS
Deploys the governance kit into your environment, one phase after another.
.DESCRIPTION
Runs these phases in order, reusing the kit's existing scripts:

  Preflight       check config values, render the configured copy, check that
                  Azure CLI and Az PowerShell are on your tenant and subscription
  EntraApps       create the Registry and Defender connector app registrations
  SolutionImport  build the Power Platform solution package and import it with
                  pac (CapstoneDiscoveryReviewProof, then CapstoneCatalogCurator)
  PurviewSite     create the locked-down pilot SharePoint site (Windows PowerShell 5.1)
  Validate        read-only checks

Before every phase the script checks the tenant again and stops on any mismatch.
Progress is saved in .local-data\deploy-kit\state.json. If a phase fails, fix
the cause and rerun with -Resume: completed phases are skipped.

Some steps need a person (licences, admin consent, plug-in signing, publishing,
label policies, lifecycle settings). The script prints them as MANUAL after the
phase they belong to. See docs\SETUP.md.
.PARAMETER Phase
Run only these phases. They still run in the fixed order above.
.PARAMETER Resume
Skip phases that already completed in an earlier run.
.PARAMETER AssignPilotAccess
Also assign the pilot security group to the connector apps (EntraApps phase).
.PARAMETER SolutionImportedManually
Build the solution zips but do not run pac. Use this if you imported the zips
yourself in Power Apps (Solutions > Import solution).
.PARAMETER ConfigPath
Your filled-in config file. Default: config\environment.json.
.EXAMPLE
pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1 -WhatIf
Shows the plan and the missing values. Makes no calls and changes nothing.
.EXAMPLE
pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1
.EXAMPLE
pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1 -Resume
.EXAMPLE
pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1 -Phase SolutionImport,Validate
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Preflight', 'EntraApps', 'SolutionImport', 'PurviewSite', 'Validate')]
    [string[]]$Phase,
    [switch]$Resume,
    [switch]$AssignPilotAccess,
    [switch]$SolutionImportedManually,
    [string]$ConfigPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'config\environment.json')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'DeployKit.psm1') -Force
$arguments = @{
    KitRoot                  = Split-Path $PSScriptRoot -Parent
    ConfigPath               = $ConfigPath
    Resume                   = $Resume
    AssignPilotAccess        = $AssignPilotAccess
    SolutionImportedManually = $SolutionImportedManually
    WhatIf                   = $WhatIfPreference
}
if ($Phase) { $arguments.Phase = $Phase }
$report = Invoke-DeployKit @arguments
$report | Format-Table -AutoSize | Out-Host
