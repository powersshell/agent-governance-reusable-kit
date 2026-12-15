# Agent Governance Reusable Kit

A starter kit for keeping AI agents under control in a Microsoft 365 tenant,
also called "stopping agent sprawl". It contains the reusable scripts, agent
definitions, Dataverse schema tooling and tests that came out of a working lab
build. It does **not** contain any real tenant data. Every tenant, environment,
object and record ID is an example placeholder that you replace with your own
values (see [Configure your values](docs/SETUP.md#3-configure-your-values)).

> **Status:** this is a demo pattern, not a product. You deploy it in three
> steps: fill in one config file, preview with `Deploy-Kit.ps1 -WhatIf`, then
> run `Deploy-Kit.ps1`. It imports a Power Platform solution package and runs
> the kit's guarded scripts in order. A few steps still need a person in a
> portal (licences, admin consent, publishing, label policies, lifecycle
> settings). The script and the setup guide mark these as ✋ **MANUAL**.

## What the kit does

| Capability | What it gives you | Where |
| --- | --- | --- |
| **Discovery** | Builds an "off" Power Automate flow and Dataverse table that record which approved agents exist, and checks agent responses offline | [`discovery/`](discovery/) |
| **Risk classification** | A Copilot Studio agent definition that applies a written AI-risk policy to an agent description | [`power-platform/risk-classifier/`](power-platform/risk-classifier/) |
| **Catalog Curator** (duplicate review and classification) | A Copilot Studio agent that reads the Microsoft 365 Agent Registry (and, optionally, Defender and Purview evidence), finds possible duplicate agents and explains the risk class. Includes instructions, topics, custom connectors, flows and import scripts | [`power-platform/catalog-curator/`](power-platform/catalog-curator/) |
| **Native authority / policy decision server** | A Dataverse plug-in (C#, .NET Framework 4.8) that makes the allow/hold/deny decision inside Dataverse, so no separate web service is needed. Includes the decision contract and more than 200 synthetic tests | [`azure/native-authority-server/`](azure/native-authority-server/) |
| **Dataverse schema** | Generators and guarded runners that create the governance tables, relationships, security role and standing-policy schema | [`power-platform/generators/`](power-platform/generators/), [`power-platform/scripts/`](power-platform/scripts/) |
| **Workbench review app and approval flow** | Generates the controls for a canvas "workbench" app (in a private Teams tab) and its Approvals-based review flow, then stages and enables them safely | [`power-platform/generators/`](power-platform/generators/), [`power-platform/scripts/`](power-platform/scripts/) |
| **Purview classification** | Creates a private, locked-down pilot SharePoint site for labelled content and documents the label and policy setup | [`purview/`](purview/) |
| **Lifecycle** | Handled by **native** features: Microsoft Entra lifecycle policies and Agent 365 admin actions (block, reassign or delete agents). There is no custom lifecycle bot | [`docs/SETUP.md`](docs/SETUP.md#10-native-lifecycle-entra--agent-365) |

## Architecture

```mermaid
flowchart LR
    subgraph M365["Microsoft 365 tenant"]
        REG["Agent 365 / Agent Registry"]
        DEF["Microsoft Defender<br/>(AI agent inventory)"]
        PV["Microsoft Purview<br/>labels + audit"]
        ENTRA["Microsoft Entra ID<br/>app registrations, groups,<br/>lifecycle policies"]
        SP["SharePoint pilot site"]
    end

    subgraph PP["Power Platform environment (Dataverse)"]
        CUR["Catalog Curator agent<br/>(Copilot Studio)"]
        RISK["Risk Classifier agent<br/>(Copilot Studio)"]
        DISC["Discovery flow (off by default)"]
        DV[("Dataverse governance tables<br/>cases, policies, decisions")]
        PLUG["Native authority plug-in<br/>(.NET 4.8, runs in Dataverse)"]
        WB["Workbench canvas app<br/>(private Teams tab)"]
        FLOW["Review flow<br/>(Approvals, 30 min timeout)"]
    end

    REG -- "custom connector (read)" --> CUR
    DEF -- "custom connector (read)" --> CUR
    PV -- "audit read" --> CUR
    CUR --> RISK
    DISC --> DV
    WB -- "submit case" --> DV
    DV --> FLOW
    FLOW -- "approve / reject" --> DV
    DV -- "every write checked by" --> PLUG
    ENTRA -. "sign-in, connector apps,<br/>pilot group" .-> PP
    PV -. "sensitivity label" .-> SP
```

The decision logic runs **inside Dataverse** as a plug-in, so the kit does not
deploy an Azure web app, function or virtual machine. Azure's part is Microsoft
Entra ID (sign-in, app registrations for the custom connectors, security
groups and lifecycle policies) and the Az PowerShell / Azure CLI session the
scripts use to get scoped tokens. Everything runs in the cloud; no local web
server or `localhost` sign-in callback is needed.

## Folder map

```text
azure/
  DEPLOYMENT-PLAN.md               How the pieces are deployed, in order
  native-authority-server/         Dataverse plug-in source + POLICY-DECISION-CONTRACT.md
  native-authority-server-tests/   MSTest suite (.NET 11 SDK)
config/
  environment.template.json        Every value you must supply, with an example
solution/
  src/                             Power Platform solution package (source form):
                                   tables, roles, workbench app, review flow,
                                   Catalog Curator agent, custom connectors
  environment-variables.json       Environment variables the package uses
  connection-references.json       Connection references and the config keys that bind them
  tools/                           Maintainer tool that cleans a solution export
discovery/                         Discovery flow/table generators + tests
docs/
  SETUP.md                         Step-by-step beginner setup guide
power-platform/
  catalog-curator/                 Curator agent: drafts/, new-curator/ (agent, connectors, flows), scripts/
  generators/                      Python generators for schema, workbench app and review flow
  risk-classifier/                 Risk Classifier agent definitions (.mcs.yml)
  scripts/                         Guarded PowerShell runners for Dataverse and the workbench
purview/                           Pilot SharePoint site script, fixtures and notes
scripts/
  Deploy-Kit.ps1                   One script that deploys everything, phase by phase
  Build-KitSolution.ps1            Builds the solution zips and pac settings files
  New-ConfiguredKit.ps1            Writes a copy of the kit with your values filled in
  test-local.ps1                   Runs every offline test
.github/workflows/validation.yml   CI: the same offline tests + .NET build
.githooks/pre-commit               Optional: run the offline tests before each commit
```

## Prerequisites (short version)

- Windows 10/11 with **PowerShell 7.2+** and **Windows PowerShell 5.1**
- **Python 3.11+**
- **Az PowerShell** (`Az.Accounts`), **Azure CLI**, **Power Platform CLI (`pac`)**
- **Pester 5.2.2+** and **powershell-yaml 0.4.11** (exact version; only for the offline tests)
- **.NET SDK 11** (only to build and test the plug-in) and the .NET Framework 4.8 targeting pack
- SharePoint Online Management Shell (only for the Purview site step)
- A Power Platform environment **with Dataverse**, Copilot Studio, and the
  admin roles and licences listed in [docs/SETUP.md](docs/SETUP.md#1-what-you-need)

## Quick start

```powershell
# 1. Prove the kit works on your machine (offline, no sign-in)
pwsh -NoProfile -File .\scripts\test-local.ps1

# 2. Fill in your values (config\environment.json is git-ignored)
Copy-Item .\config\environment.template.json .\config\environment.json
#    ...edit config\environment.json...

# 3. Sign in to YOUR tenant with Azure CLI, Az PowerShell and pac, then preview.
#    -WhatIf makes no calls and changes nothing. It lists missing values and
#    the manual steps.
pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1 -WhatIf

# 4. Deploy. It stops at the first problem; fix it, then rerun with -Resume.
pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1
pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1 -Resume
```

`Deploy-Kit.ps1` runs five phases in order and checks the tenant before each one:

| Phase | What it does |
| --- | --- |
| `Preflight` | Checks your values, writes a configured copy, checks Azure CLI and Az PowerShell are on your tenant and subscription |
| `EntraApps` | Creates the Registry and Defender connector app registrations |
| `SolutionImport` | Builds the [solution package](solution/README.md) with your values and imports it with `pac` |
| `PurviewSite` | Creates the locked-down pilot SharePoint site |
| `Validate` | Read-only checks |

Use `-Phase` to run only some phases, and `-SolutionImportedManually` if you
imported the zips yourself in Power Apps. After each phase it prints the ✋
**MANUAL** steps for that phase. The full step-by-step guide, including a
manual path that runs each script yourself, is in [docs/SETUP.md](docs/SETUP.md).
## Safety rules built into the scripts

- **Check the tenant first.** Every cloud runner checks the tenant, the
  signed-in object ID and the token audience before calling an API, and stops if
  anything differs. Run the [context checks](docs/SETUP.md#2-check-you-are-in-the-right-tenant)
  yourself as well.
- **Preview first.** `Deploy-Kit.ps1 -WhatIf` shows the plan without any calls.
- **Read-only by default.** The individual scripts write only with an explicit `-Authorize...` switch and,
  for later phases, the SHA-256 of the receipt you reviewed.
- **No blind retries.** Each write has a single-use reservation and a receipt
  under `.local-data\`. If a run stops halfway, reconcile it using the receipt;
  do not rerun.
- **No secrets in files.** Tokens are only held in memory, and receipts store
  IDs and hashes, not content.

## Licence

Released under the [MIT License](LICENSE).

Microsoft product names are used only to describe compatibility. This kit is
not a Microsoft product and is provided as is, without warranty.
