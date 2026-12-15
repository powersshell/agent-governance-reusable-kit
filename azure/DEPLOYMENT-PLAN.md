# Deployment plan

This page describes **what** gets deployed, **where** it runs and in **which
order**. The commands for each step are in [`docs/SETUP.md`](../docs/SETUP.md).

## Design choice: no extra Azure runtime

The decision logic (the "native authority" or policy decision server) is a
**Dataverse plug-in**. It runs inside the Power Platform environment and is
triggered by every governed write. That means:

- no Azure App Service, Function, container or virtual machine is deployed;
- no extra network endpoint has to be secured or monitored;
- the only Azure / Microsoft Entra resources are identity objects: app
  registrations for the two custom connectors, a pilot security group and
  lifecycle policies.

The trade-off is that the plug-in must target **.NET Framework 4.8** and fit
the Dataverse sandbox rules (no outbound calls, short run time). If you later
need a hosted API, treat that as a new design decision. This kit does not
contain one.

There is **no Bicep or Terraform** in this kit, because nothing is deployed to
Azure Resource Manager. The Entra and Power Platform objects are created by the
guarded scripts, or by hand where the setup guide says so.

## Components and where they run

| # | Component | Runs in | Created by | Source |
| --- | --- | --- | --- | --- |
| 1 | Pilot security group | Microsoft Entra ID | Manual (Entra admin center) | - |
| 2 | Registry and Defender connector app registrations | Microsoft Entra ID | `Initialize-CuratorConnectorApps.ps1` | `power-platform/catalog-curator/scripts/` |
| 3 | Governance tables, relationships, security role | Dataverse | `Invoke-NativeAuthorityAuthoring.ps1` | `power-platform/scripts/`, `power-platform/generators/prepare_native_authority_backend.py` |
| 4 | Standing-policy schema | Dataverse | `Invoke-PolicySchemaStaging.ps1` | `power-platform/scripts/`, `power-platform/generators/prepare_policy_schema_staging.py` |
| 5 | Native authority plug-in | Dataverse (sandbox) | `dotnet build`, then **manual** registration with the Plug-in Registration Tool | `azure/native-authority-server/` |
| 6 | Workbench private team and app bindings | Microsoft Teams + Dataverse | `Invoke-WorkSurfacePreflight.ps1` | `power-platform/scripts/` |
| 7 | Workbench canvas app | Power Apps (Teams tab) | Generated controls + **manual** build in Power Apps Studio | `power-platform/generators/prepare_work_surface_app.py` |
| 8 | Review (approval) flow | Power Automate | `prepare_work_surface_review.py` → `Invoke-WorkSurfaceReviewStaging.ps1` → `Enable-WorkSurfaceReview.ps1` | `power-platform/` |
| 9 | Catalog Curator agent | Copilot Studio | `pac copilot pack` + `pac solution import`, then `Set-Curator*` scripts | `power-platform/catalog-curator/` |
| 10 | Registry / Defender custom connectors and flows | Power Platform | **Manual** import of the OpenAPI files + `prepare_flows.py` | `power-platform/catalog-curator/new-curator/` |
| 11 | Risk Classifier agent | Copilot Studio | **Manual** (Copilot Studio) using the `.mcs.yml` definitions | `power-platform/risk-classifier/` |
| 12 | Discovery flow and table | Power Automate + Dataverse | Discovery generators, imported **manually** | `discovery/` |
| 13 | Purview pilot site | SharePoint Online | `Initialize-PersonalCareSite.ps1` | `purview/` |
| 14 | Sensitivity label and policy | Microsoft Purview | **Manual** (Purview portal) | - |
| 15 | Lifecycle policies | Entra ID Governance + Microsoft 365 admin center (Agent 365) | **Manual** | - |

## Order and gates

Each step has a gate: a check you must pass before starting the next step.

1. **Context gate.** The tenant, subscription, Power Platform environment and
   signed-in account are confirmed in every tool you will use (Azure CLI, Az
   PowerShell, `pac`). Stop if any of them differ.
2. **Configuration gate.** `config\environment.json` is complete and
   `New-ConfiguredKit.ps1` has produced `.local-data\configured-kit`. All later
   scripts run from that copy.
3. **Offline test gate.** `scripts\test-local.ps1` passes in the source kit. In
   the configured copy, curator shape-hash pins are updated when the scripts
   report them, after a review.
4. **Identity (steps 1–2).** Readback confirms the connector apps and the pilot
   group.
5. **Dataverse schema (steps 3–4).** `Readback` phases match the generated
   package.
6. **Plug-in (step 5).** The plug-in is registered on the governed tables and a
   synthetic allow, hold and deny write behaves as the decision contract says.
7. **Workbench (steps 6–8).** The flow is staged **off**, verified, then enabled
   for a single test. Approvals time out after **30 minutes**. An approval that
   is answered after the timeout is orphaned: it changes nothing and the case
   stays at "Needs attention".
8. **Agents (steps 9–11).** The agents are imported **unpublished** and shared
   only with the pilot group. Publishing is a separate, human decision.
9. **Discovery and Purview (steps 12–14).**
10. **Lifecycle (step 15).** The lifecycle policies are reviewed by the owner
    before they are switched on.

## Rollback

Rollback is manual and runs in the reverse order. See
[Teardown](../docs/SETUP.md#12-teardown). Delete agents and flows before the
tables they use, and delete the connector apps last.

## Known gaps

- No infrastructure-as-code (nothing is deployed to Azure Resource Manager).
- The canvas app and flows are not shipped as a Power Platform solution
  package. They are generated as definitions and controls.
- Plug-in registration, connector import, Studio publishing, Purview labels and
  lifecycle policies are manual.
