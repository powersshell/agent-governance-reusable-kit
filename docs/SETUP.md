# Setup guide

This guide is for people who are new to Azure and Power Platform.

**There are two ways to deploy the kit:**

1. **Recommended: one script.** Do sections 1 to 3, then follow
   [Deploy with one script](#deploy-with-one-script-recommended). The script
   imports the Power Platform solution package and runs the other scripts for
   you, in order. You still do the ✋ manual steps it lists.
2. **Manual path.** Do sections 4 to 11 yourself, in order, one script at a
   time. Each step names the script and the parameters you pass to it. Use this
   if you want to see each step, or to redo one part.

Section 12 (teardown) is the same for both.

**How to read this guide**

- 🤖 **Scripted**: a script in this repository does the work.
- ✋ **Manual**: you do it yourself in a portal. The kit does not automate it.
- Every script starts in a **read-only** mode. It changes nothing in the cloud
  unless you add the `-Authorize...` switch shown in the step.
- Scripts write their receipts (logs of what they did) under `.local-data\`.
  That folder is git-ignored. Keep it, because later steps check earlier
  receipts by their SHA-256 hash.
- Run PowerShell commands in **PowerShell 7** (`pwsh`) unless the step says
  **Windows PowerShell 5.1**.
- Everything runs against cloud services. You never need to start a local web
  server, and no `localhost` sign-in callback is used. When a tool asks you to
  sign in, choose the **device code** or browser option of that tool.

---

## 1. What you need

### Tools on your computer

| Tool | Version | Used for | How to check |
| --- | --- | --- | --- |
| PowerShell | 7.2 or later | Most scripts | `pwsh -v` |
| Windows PowerShell | 5.1 | Purview site script only | `powershell -c '$PSVersionTable.PSVersion'` |
| Python | 3.11 or later | Generators and tests | `python --version` |
| Az PowerShell (`Az.Accounts`) | 2.x or later | Sign-in tokens for the scripts | `Get-Module Az.Accounts -ListAvailable` |
| Azure CLI | 2.60 or later | Context check | `az version` |
| Power Platform CLI (`pac`) | 1.40 or later | Agent packing and import | `pac help` |
| Pester + powershell-yaml | Pester 5.2.2 or later; powershell-yaml **exactly 0.4.11** | Offline tests only | `Get-Module Pester, powershell-yaml -ListAvailable` |
| .NET SDK | 11 | Building and testing the plug-in | `dotnet --list-sdks` |
| .NET Framework 4.8 Developer Pack | - | Plug-in target framework | - |
| SharePoint Online Management Shell | latest | Purview site script | `Get-Module Microsoft.Online.SharePoint.PowerShell -ListAvailable` |
| Plug-in Registration Tool | latest | Registering the plug-in | `pac tool prt` |

Install the PowerShell modules for your user only:

```powershell
Install-Module Az.Accounts, Pester -Scope CurrentUser
Install-Module powershell-yaml -RequiredVersion 0.4.11 -Scope CurrentUser   # the tests load this exact version
```

### Cloud services and licences

Check the exact licence names with your Microsoft account team. Requirements
change often.

- A Microsoft Entra ID tenant (Entra ID P2 or Entra ID Governance for lifecycle
  workflows and access reviews).
- A **Power Platform environment with Dataverse**. Use a sandbox environment
  first.
- **Copilot Studio** capacity or licences for the makers and pilot users.
- **Power Apps** and **Power Automate** licences for the workbench users. The
  review flow uses the standard Approvals connector.
- Microsoft Teams (the workbench runs in a private team).
- **Microsoft 365 E5 or the Purview add-on** for sensitivity labels and audit.
- Optional: **Microsoft Defender XDR** for the Defender agent-inventory feed.
- **Agent 365 / Microsoft 365 admin center** access for the agent inventory and
  admin actions.

### Roles for the person running setup

Give these roles only for the time setup takes, using Privileged Identity
Management (PIM) if you have it.

| Task | Role |
| --- | --- |
| Create app registrations and the pilot group | Application Administrator + Groups Administrator |
| Grant admin consent for Graph permissions | Privileged Role Administrator or Global Administrator |
| Create Dataverse tables, roles, flows and apps | System Administrator in the target environment |
| Import agents and custom connectors | Environment Maker + System Administrator |
| Create the SharePoint site | SharePoint Administrator |
| Labels and label policies | Compliance Administrator or Information Protection Administrator |
| Lifecycle workflows | Lifecycle Workflows Administrator |
| Agent 365 admin actions | AI Administrator (or Global Administrator) |

---

## 2. Check you are in the right tenant

> ⚠️ **Do this before every group of cloud steps**, after every new sign-in, and
> every time you switch tools. Each tool has its own sign-in. Being signed in to
> the right tenant with Azure CLI does **not** mean PowerShell or `pac` are.

```powershell
# Azure CLI: check tenantId and id (the subscription)
az account show --query "{tenant:tenantId, subscription:id, user:user.name}" -o table

# Az PowerShell: check it separately. An empty Tenant.Id means "unknown", not "OK".
Get-AzContext | Format-List Name, Account, @{n='TenantId';e={$_.Tenant.Id}}, @{n='SubscriptionId';e={$_.Subscription.Id}}

# Power Platform CLI: check the active profile and environment
pac auth list
pac env who
```

All three must show **your** `<TENANT_ID>`, and `pac env who` must show
**your** `<DATAVERSE_URL>`. If anything differs or is empty, **stop**. Sign in
to the correct tenant using a named profile (for example
`pac auth create --name governance-kit --tenant <TENANT_ID> --deviceCode`).
Avoid changing a shared default login that you use for other work.

The cloud scripts also check the token's tenant, the signed-in object ID
(`<OPERATOR_OBJECT_ID>`) and the token audience, and they stop on a mismatch.
This is a second safety net. It does not replace your own check.

To sign in with Az PowerShell to one tenant and subscription only:

```powershell
Connect-AzAccount -Tenant <TENANT_ID> -Subscription <SUBSCRIPTION_ID> -UseDeviceAuthentication
```

---

## 3. Configure your values

The scripts contain **example IDs**, for example
`e0e0e0e0-0000-4000-8000-000000000001` as the tenant. You do not edit the scripts
yourself. Instead, you fill in one settings file and a helper writes a
configured copy of the whole kit.

1. 🤖 Prove the kit runs on your computer (offline, no sign-in needed):

   ```powershell
   pwsh -NoProfile -File .\scripts\test-local.ps1
   ```

2. ✋ Copy the template and fill in the `value` of each entry:

   ```powershell
   Copy-Item .\config\environment.template.json .\config\environment.json
   ```

   `config\environment.json` is git-ignored, so never commit it. Each entry has a
   `description` that tells you where to find the value. Some values, such as
   table metadata IDs or the curator bot ID, only exist after a later step.
   Leave them as `<...>` for now and run the helper again later with
   `-AllowIncomplete`.

   You do **not** need a value for every key:

   - Keys marked `"packaged": true` are fixed by the Power Platform solution
     package (for example the review flow ID and the custom connector IDs).
     Leave them as `<...>` unless you rebuilt that part yourself.
   - Keys marked `"optional": true` are for features you may not use. Left as
     `<...>`, they keep the example value.
   - Keys ending in `_CONNECTION_ID`, `_CONNECTION_NAME` or `_CONNECTION_SUFFIX`
     bind the solution's connection references on import. If you leave them
     empty, you bind the connections in Power Apps after the import.
   - `STANDING_POLICY_REVISION_ID` only exists after you create the standing
     policy row (5c). Fill it in later and rerun.

   Where to find the common values:

   | Value | Where to find it |
   | --- | --- |
   | `TENANT_ID` | Entra admin center > Overview, or `az account show --query tenantId` |
   | `SUBSCRIPTION_ID` | `az account show --query id` (only used for the context checks) |
   | `POWER_PLATFORM_ENVIRONMENT_ID`, `DATAVERSE_URL` | Power Platform admin center > Environments > your environment, or `pac env who` |
   | `DATAVERSE_ORGANIZATION_ID`, `OPERATOR_DATAVERSE_USER_ID`, `DATAVERSE_BUSINESS_UNIT_ID` | `pac env who`, or `GET <DATAVERSE_URL>/api/data/v9.2/WhoAmI` |
   | `*_OBJECT_ID`, `PILOT_SECURITY_GROUP_ID` | Entra admin center > Users / Groups > Object ID |
   | `*_BOT_ID` | Copilot Studio > agent > Settings > Advanced > Metadata |
   | `*_UPN`, `TENANT_DOMAIN_PREFIX` | The sign-in name, for example `alex@contoso.com`, and `contoso` |
   | `REVIEWER_UPN` | Sign-in name of the person who approves workbench reviews |
   | `*_CONNECTION_ID`, `*_CONNECTION_NAME` | Power Automate > Connections > the connection > the ID in the address bar |

   If you use the one-script path, `Deploy-Kit.ps1` does step 3 below for you,
   and step 4 does not apply (the solution package replaces those scripts). You
   can skip to [Deploy with one script](#deploy-with-one-script-recommended).

3. 🤖 Write the configured copy:

   ```powershell
   pwsh -NoProfile -File .\scripts\New-ConfiguredKit.ps1                     # all values filled in
   pwsh -NoProfile -File .\scripts\New-ConfiguredKit.ps1 -AllowIncomplete    # keep examples for unfilled values
   # Optional: -ConfigPath <file>  -OutputDirectory <empty folder>
   ```

   The helper checks the formats (GUID, URL, sign-in name). It works out the
   four security role IDs (`BOARD_ROLE_ID` and the three `AUTHORITY_*_ROLE_ID`
   keys) for you and writes the copy to `.local-data\configured-kit`.
   It never overwrites an existing folder, so to re-run it, delete or rename the
   old copy, or pass a new `-OutputDirectory`.

   > ⚠️ Later steps write their receipts to `.local-data\` **inside the
   > configured copy**. Before you delete an old copy to re-render it, move
   > its `.local-data` folder somewhere safe, then move it into the new copy.

4. ✋ Know about the **hash pins**. Some Catalog Curator `Set-*.ps1` scripts pin
   a SHA-256 "shape hash" of the exact flow they expect. Your real IDs change
   that hash, so in the configured copy the first run of those scripts stops
   with `Observed shape SHA-256: <hash>` and writes nothing. Check that the
   only difference from the expected flow is your IDs. Then replace the pinned
   constant in that script (in the configured copy only) with the observed
   value. The pins chain in this order: ConfigurationFeed → DefenderFeed →
   DefenderTargetedLookup → PurviewFeed → ProfileMarkdown.

   Keep running the offline tests (step 3.1) in the **source** kit. Their
   fixtures use the example IDs, so they are not meant to pass in the
   configured copy.

**Manual path: from here on, run every command from `.local-data\configured-kit`.**

---

## Deploy with one script (recommended)

`scripts\Deploy-Kit.ps1` runs from the **source** kit (not the configured copy).
It writes its own configured copy, its progress (`state.json`) and all receipts
under `.local-data\deploy-kit\`.

1. ✋ Do the [tenant check](#2-check-you-are-in-the-right-tenant). Sign in to
   **your** tenant with Azure CLI, Az PowerShell and `pac` (pick the profile
   for your environment with `pac auth select`). The script checks the tenant
   and subscription again before every phase and stops on any mismatch. It
   never signs you in or out and never changes your login.

2. 🤖 Preview. This makes no calls and changes nothing. It lists the values you
   still need and the manual steps:

   ```powershell
   pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1 -WhatIf
   ```

3. 🤖 Deploy:

   ```powershell
   pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1
   ```

   It runs these phases in order:

   | Phase | What it does | Same as manual step |
   | --- | --- | --- |
   | `Preflight` | Checks your values, writes the configured copy, checks the tenant, subscription and tools | 2, 3 |
   | `EntraApps` | Creates the Registry and Defender connector app registrations (add `-AssignPilotAccess` to also assign the pilot group) | 4b |
   | `SolutionImport` | Builds the [solution package](../solution/README.md) with your values, then imports `CapstoneDiscoveryReviewProof` and then `CapstoneCatalogCurator` with `pac solution import`. It never publishes | 5b, 5c (tables only), 6, 7a to 7c |
   | `PurviewSite` | Creates the locked-down pilot SharePoint site (Windows PowerShell 5.1) | 8 |
   | `Validate` | Read-only checks: both solutions exist, authority readback, review flow runtime read | 11 |

4. When a phase stops, read the message and fix the cause (often a ✋ manual
   step, or a value you add to `config\environment.json`). Then continue.
   Completed phases are skipped:

   ```powershell
   pwsh -NoProfile -File .\scripts\Deploy-Kit.ps1 -Resume
   ```

   Other options: `-Phase SolutionImport,Validate` runs only those phases (still
   in the fixed order). `-SolutionImportedManually` builds the zips under
   `.local-data\deploy-kit\solution-build\` and lets you import them yourself in
   Power Apps (Solutions > Import solution).

**✋ Manual checkpoints.** The script prints these after the phase they belong
to. It cannot do them for you:

| After phase | ✋ Manual step | Details |
| --- | --- | --- |
| Preflight | Licences for the pilot users and makers | [1](#cloud-services-and-licences) |
| Preflight | Create the pilot security group | [4a](#4a--pilot-security-group) |
| EntraApps | Grant **admin consent** for both connector apps. Create the client secret in the portal and paste it into the custom connector (never into a file). Put the two client IDs in your config, then `-Resume` | [4b](#4b--connector-app-registrations) |
| SolutionImport | Build, sign and register the **native authority plug-in** (it is not in the package) | [5d](#5d-native-authority-plug-in) |
| SolutionImport | Create the standing policy revision row, then set `STANDING_POLICY_REVISION_ID` and the `cap_KitStandingPolicyRevisionId` environment variable | [5c](#5c--standing-policy-schema) |
| SolutionImport | Bind any unbound connection references and turn on the flows when the owner agrees | [solution README](../solution/README.md#connection-references) |
| SolutionImport | **Copilot Studio**: set authentication, share the Catalog Curator with the pilot group only, test it, then **publish** only when the owner decides | [7](#7-catalog-curator-agent-copilot-studio) |
| PurviewSite | **Publish the Purview sensitivity label policy** to the pilot group, set the library default label, turn on audit | [8](#8-purview-classification) |
| Validate | **Entra lifecycle (preview features)**: access reviews, lifecycle workflows, agent sponsors | [10](#10-native-lifecycle-entra--agent-365) |
| Validate | **Agent 365 admin actions**: inventory review and block, reassign or delete agents | [10](#10-native-lifecycle-entra--agent-365) |

Not covered by the script: the Risk Classifier agent (7d) and discovery (9).
Use the manual steps for those if you need them.

> ⚠️ The solution package has not yet been imported into a clean environment.
> Use a **sandbox** environment first. See the
> [known limits](../solution/README.md#known-limits-not-yet-proven-by-an-import).

---

## 4. Identity in Microsoft Entra ID

### 4a. ✋ Pilot security group

Create a **security** group (not a Microsoft 365 group) for the pilot users in
the Entra admin center. Add the pilot users and put the group's object ID in
`PILOT_SECURITY_GROUP_ID`. Agents and apps are shared only with this group.

### 4b. 🤖 Connector app registrations

`power-platform\catalog-curator\scripts\Initialize-CuratorConnectorApps.ps1`
creates the two Entra app registrations used by the Registry (Microsoft Graph
Agent Registry) and Defender custom connectors.

```powershell
# Read-only preflight (default)
pwsh -File .\power-platform\catalog-curator\scripts\Initialize-CuratorConnectorApps.ps1 `
  -ReceiptPath .\.local-data\connector-apps.jsonl

# Create the apps (writes)
pwsh -File .\power-platform\catalog-curator\scripts\Initialize-CuratorConnectorApps.ps1 `
  -ReceiptPath .\.local-data\connector-apps.jsonl -AuthorizeCreate
# Add -AssignPilotAccess to assign the pilot group.
# If a run stops part-way, use -ResumeFrom <earlier receipt> instead of starting again.
```

Then:

- ✋ Grant **admin consent** for the delegated Graph permissions in Entra admin
  center > App registrations > *app* > API permissions.
- ✋ Create a client secret **only in the portal**, and paste it straight into
  the custom connector's security settings (step 7c). Never save it in a file.
- Put the two client IDs in `REGISTRY_CONNECTOR_APP_CLIENT_ID` and
  `DEFENDER_CONNECTOR_APP_CLIENT_ID`, then re-run step 3.

The script `Test-CuratorConnectorApps.ps1` in the same folder is its offline
test.

---

## 5. Dataverse schema and the native authority plug-in

### 5a. 🤖 Generate the schema package (offline)

```powershell
python -B .\power-platform\generators\prepare_native_authority_backend.py prepare --output .\.local-data\native-authority-package
```

### 5b. 🤖 Create the governance tables, relationships and role

`power-platform\scripts\Invoke-NativeAuthorityAuthoring.ps1` runs **one phase
at a time**. Run them in this order and read each receipt before you go on:

```powershell
$s = '.\power-platform\scripts\Invoke-NativeAuthorityAuthoring.ps1'
pwsh -File $s -Phase Preflight             # read-only
pwsh -File $s -Phase CreateTables          # optional: -TableNames cap_businessscopeversion, ...
pwsh -File $s -Phase CreateRelationships   # optional: -RelationshipNames ...
pwsh -File $s -Phase CreateRoles
pwsh -File $s -Phase Readback              # read-only, compare with the package
```

Repair phases exist for known problems. They only run against a receipt you
have reviewed:

- `RepairLookupAudit` with `-AuditLookupMetadataId` and `-AuditRepairSnapshot`
- `InspectRoleDefaults` (read-only)
- `RepairRolePrivileges` with `-RoleId`, `-ReviewedRoleReceiptSha256`,
  `-ReviewedInspectionReceipt`, `-ReviewedInspectionReceiptSha256` and
  `-AuthorizeScopedRoleRepair`

If a write fails or you are not sure whether it happened, **do not run it
again**. Use `-ReconcileReceipt <receipt>` first.

After this step, copy the new table, column and relationship metadata IDs into
`AUDIT_*`, `BOARD_TABLE_METADATA_ID` and `OBSERVED_TABLE_METADATA_ID`, then
re-run step 3.

### 5c. 🤖 Standing-policy schema

```powershell
$s = '.\power-platform\scripts\Invoke-PolicySchemaStaging.ps1'
pwsh -File $s -Phase Preflight -OutputPath .\.local-data\policy-preflight.json
$h = (Get-FileHash .\.local-data\policy-preflight.json -Algorithm SHA256).Hash.ToLower()
pwsh -File $s -Phase Apply -OutputPath .\.local-data\policy-apply.json `
  -ReviewedPreflightPath .\.local-data\policy-preflight.json -ReviewedPreflightSha256 $h -AuthorizeSchemaStaging
pwsh -File $s -Phase Readback -OutputPath .\.local-data\policy-readback.json
pwsh -File $s -Phase CreateReceiptKeyOnce -OutputPath .\.local-data\policy-key.json   # once only
```

The offline model of the schema is
`power-platform\generators\prepare_policy_schema_staging.py`
(`--snapshot <readback file>` checks a readback offline).

### 5d. Native authority plug-in

1. 🤖 Build and test:

   ```powershell
   dotnet test .\azure\native-authority-server-tests\NativeAuthority.Server.Tests.csproj
   dotnet build .\azure\native-authority-server\ -c Release
   ```

2. ✋ **Sign the assembly** with your own strong-name key. Never commit the key.
3. ✋ **Register** it with the Plug-in Registration Tool (`pac tool prt`) in the
   **sandbox** isolation mode. Add the steps listed in
   [`azure/native-authority-server/POLICY-DECISION-CONTRACT.md`](../azure/native-authority-server/POLICY-DECISION-CONTRACT.md).
4. ✋ Test with synthetic records only: one allow, one hold and one deny. Check
   the result against the contract.

---

## 6. Workbench app and review flow

### 6a. 🤖 Private team and app bindings

```powershell
$s = '.\power-platform\scripts\Invoke-WorkSurfacePreflight.ps1'
pwsh -File $s -Phase Preflight   -OutputPath .\.local-data\ws-preflight.json
pwsh -File $s -Phase AppBindings -OutputPath .\.local-data\ws-bindings.json
$h = (Get-FileHash .\.local-data\ws-preflight.json -Algorithm SHA256).Hash.ToLower()
pwsh -File $s -Phase CreatePrivateTeam -OutputPath .\.local-data\ws-team.json `
  -ReviewedPreflightPath .\.local-data\ws-preflight.json -ReviewedPreflightSha256 $h -AuthorizePrivateTeamCreation
pwsh -File $s -Phase VerifyPrivateTeam -OutputPath .\.local-data\ws-team-verify.json
```

### 6b. Workbench canvas app

1. 🤖 Generate the app controls and views:

   ```powershell
   python -B .\power-platform\generators\prepare_work_surface_app.py `
     --native-app <folder with controls copied from a blank app you made in Power Apps Studio> `
     --output-directory .\.local-data\workbench-app
   # Options: --views-only, --native-gallery-source <file>
   ```

2. ✋ In **Power Apps Studio**, create the canvas app, paste in the generated
   controls and connect it to the governance tables. Then add it as a tab in the
   private team from 6a. Put its ID in `WORKBENCH_APP_ID`.

### 6c. Review (approval) flow

1. ✋ In Power Automate, create the **Dataverse** and **Approvals**
   connections, the two connection references and an empty, turned-off cloud
   flow in the governance solution. Put their IDs in `WORKBENCH_*`,
   `*_CONNECTION_SUFFIX` and `WORKBENCH_APPROVALS_CONNECTION_ID`, then re-run
   step 3.
2. ✋ Export the four metadata files that the generator reads (Approvals
   dynamic schema, Approvals webhook output, Dataverse API and review table
   metadata) into one folder. The file names are listed in `main()` of
   `prepare_work_surface_review.py`.
3. 🤖 Generate the flow definition:

   ```powershell
   python -B .\power-platform\generators\prepare_work_surface_review.py `
     --metadata-directory .\.local-data\review-metadata `
     --reviewer-upn reviewer@contoso.com `
     --output-directory .\.local-data\review-definition
   ```

   This writes `definition.json` and `manifest.json`. The manifest contains the
   definition's SHA-256.
4. 🤖 Stage it **turned off**, verify, then enable it for a single test:

   ```powershell
   $def = '.\.local-data\review-definition\definition.json'
   $sha = (Get-FileHash $def -Algorithm SHA256).Hash.ToLower()
   $s = '.\power-platform\scripts\Invoke-WorkSurfaceReviewStaging.ps1'
   pwsh -File $s -Phase Stage  -OutputPath .\.local-data\review-stage.json -DefinitionPath $def -ExpectedDefinitionSha256 $sha -AuthorizeOffStaging
   pwsh -File $s -Phase Verify -OutputPath .\.local-data\review-verify.json
   # To replace an existing off definition: -Phase ConfigureOff -AuthorizeConfigureOff
   #   -ExpectedCurrentDefinitionPath <file> -ExpectedCurrentDefinitionSha256 <sha>

   pwsh -File .\power-platform\scripts\Enable-WorkSurfaceReview.ps1 `
     -DefinitionPath $def -ExpectedDefinitionSha256 $sha -OutputPath .\.local-data\review-enable.json -AuthorizeEnableAndTest

   # Read-only check of the running flow
   pwsh -File .\power-platform\scripts\Read-WorkSurfaceRuntime.ps1 -OutputPath .\.local-data\review-runtime.json
   ```

> ⏱️ **Approval timeout:** each approval waits at most **30 minutes** (`PT30M`).
> After that, the flow marks the case **Needs attention** and the run ends. The
> approval request can still appear in Teams or Outlook, but it is **orphaned**:
> answering it later changes nothing. Submit the case again to start a new
> review. The design handles **one case at a time**. It is a pilot pattern, not
> an enterprise queue.

---

## 7. Catalog Curator agent (Copilot Studio)

Background reading:
[`catalog-curator-plan.md`](../power-platform/catalog-curator/catalog-curator-plan.md)
and [`curator-studio-setup.md`](../power-platform/catalog-curator/curator-studio-setup.md).

### 7a. 🤖 Pack and import the agent (unpublished)

```powershell
pac copilot pack --publisher-prefix cap `
  --project-dir .\power-platform\catalog-curator\new-curator\agent `
  --solution-name CapstoneCatalogCurator `
  --output-path .\.local-data\curator-build

pac solution import --path .\.local-data\curator-build\CapstoneCatalogCurator.zip
```

Do **not** add publish or activate flags. Then:

- ✋ Put the new agent's ID in `CATALOG_CURATOR_BOT_ID` and re-run step 3.
- ✋ In Copilot Studio > Settings > Security, set authentication to Microsoft
  Entra ID, and share the agent **only** with the pilot security group. Packing
  does not keep the group access rule, so check it after import.

`power-platform\catalog-curator\scripts\Import-CuratorDraft.ps1` is an optional
guarded alternative and post-import checker. It takes `-PackagePath`,
`-ReceiptPath`, `-SubscriptionId`, and `-AuthorizeImport`, or
`-CompleteFromPacReceipt`, `-AuthorizePilotAccess`, `-ExpectedBotId` and
`-AcknowledgedPublishedOn`. It pins the fingerprint of one specific package, so
for your own package you must update the pinned fingerprint first. Its offline
test is `Test-CuratorDraftImport.ps1 -PackagePath <zip>`. In the lab, the
direct import API returned HTTP 400, but `pac solution import` worked.

### 7b. 🤖 Apply the instructions and topics

Clone the agent locally with the Copilot Studio VS Code extension, or
`pac copilot` source tooling, into a project folder that contains
`.mcs\conn.json`. Then run each script with `-ProjectDirectory <that folder>`:

```powershell
$p = 'C:\work\curator-project'
$d = '.\power-platform\catalog-curator\scripts'
pwsh -File "$d\Set-CuratorClassificationDraft.ps1" -ProjectDirectory $p    # optional: -IncludeClassificationRouting
pwsh -File "$d\Set-CuratorDuplicateReviewDraft.ps1" -ProjectDirectory $p   # duplicate-review topic
pwsh -File "$d\Set-CuratorExplicitRouteDraft.ps1" -ProjectDirectory $p     # explicit classification/duplicate routes
```

These scripts check the project's agent ID and the SHA-256 of the current draft
(`-ExpectedDraftSha256`) before changing anything. The topic sources are in
[`power-platform/catalog-curator/drafts/`](../power-platform/catalog-curator/drafts/).
That folder includes `curator-explicit-duplicate-review.topic.mcs.yml`,
`curator-everyday-router.topic.mcs.yml`, `curator-evidence-details.topic.mcs.yml`
and the capabilities fallback.

> 🧩 **Topic import tip:** when a topic input or output is a **Record** or
> **Table**, Copilot Studio only accepts the nested properties if each one is
> wrapped in `type:`. For example:
>
> ```yaml
> outputType:
>   properties:
>     candidate:
>       type:
>         kind: Record
>         properties:
>           agentId:
>             type: String
> ```
>
> Writing `candidate: { kind: Record, ... }` without the `type:` wrapper fails
> to import.

✋ Push the project back to Copilot Studio, then test it in the **test pane**
only. Publishing to Teams or Microsoft 365 is a separate decision by the owner.

### 7c. Custom connectors and flows

1. ✋ In Power Apps > Custom connectors, import
   `new-curator\connectors\registry.openapi.json`. Use
   `aad-properties.template.json` for the OAuth settings (the client ID from
   step 4b) and paste `registry-continuation.csx` as the connector code. Do the
   same for `defender.openapi.json` with `drafts\defender-targeted-read.csx`.
   Put the connector IDs in `REGISTRY_CONNECTOR_ID` and `DEFENDER_CONNECTOR_ID`.
2. 🤖 Prepare the flow definitions offline:

   ```powershell
   python -B .\power-platform\catalog-curator\new-curator\flows\prepare_flows.py --output .\.local-data\curator-flows
   # Options: --defender-inputs, --registry-transport-draft, --configure-registry-lookup, --add-registry-candidate-route
   ```

   ✋ Create the flows in Power Automate from these definitions, then add them
   to the agent as tools.
3. 🤖 Optional evidence feeds. Each takes `-SourcePath`, `-OutputPath` and
   `-ExpectedSourceSha256`:
   `Set-CuratorConfigurationFeed.ps1`, `Set-CuratorDefenderFeed.ps1`,
   `Set-CuratorDefenderTargetedLookup.ps1`, `Set-CuratorPurviewFeed.ps1`,
   `Set-CuratorProfileMarkdown.ps1`, `Set-DefenderTargetedConnectorDraft.ps1`,
   `New-PurviewAuditConnectorDraft.ps1`.
4. 🤖 Registry lookup wiring with `Update-CuratorRegistryLookup.ps1`. It has
   four modes: `-Inspect` (read-only), `-AddToSolution`,
   `-Candidates [-SaveCandidateDraft]` and `-ApplyDraft` (the default). Start
   with `-Inspect` and read its output before using the others.
5. ✋ After the connections exist, put their names in `REGISTRY_CONNECTION_NAME`
   and `DEFENDER_CONNECTION_NAME`, and the custom connector API name suffixes
   in `CUSTOM_CONNECTOR_API_SUFFIX` / `PURVIEW_CONNECTOR_API_SUFFIX`. Then re-run
   step 3 and update the hash pins as described there.

> Defender risk scores are shown in the Defender portal. The documented hunting
> schema does not expose them as columns, so the curator reports Defender
> evidence and does not invent a score.

### 7d. ✋ Risk Classifier agent (optional)

Create an agent in Copilot Studio and copy the instructions from
`power-platform\risk-classifier\agent-grounded-v2.mcs.yml` (grounded version)
or `agent.mcs.yml`. Share it with the pilot group only.

---

## 8. Purview classification

1. ✋ In the **Microsoft Purview portal**, create or choose a sensitivity label
   (for example "Confidential") and publish it to the pilot group with a label
   policy. Put their IDs in `PURVIEW_CONFIDENTIAL_LABEL_ID` and
   `PURVIEW_LABEL_POLICY_ID`, then re-run step 3.
2. 🤖 Create the locked-down pilot SharePoint site. This uses **Windows
   PowerShell 5.1**:

   ```powershell
   # Read-only preflight, signs in to https://<TENANT_DOMAIN_PREFIX>-admin.sharepoint.com
   powershell.exe -NoProfile -File .\purview\Initialize-PersonalCareSite.ps1 -Connect -ReceiptPath .\.local-data\purview-preflight.json

   # Apply (writes)
   powershell.exe -NoProfile -File .\purview\Initialize-PersonalCareSite.ps1 -Connect -Apply -ReceiptPath .\.local-data\purview-apply.json
   ```

   If you already connected in the same session, pass
   `-VerifiedConnectedTenantId <TENANT_ID> -VerifiedConnectedAdminUrl <admin URL>`
   instead of `-Connect`.
3. ✋ Apply the label as the library default in the site's document library
   settings, and turn on **audit** in Purview if it is not already on.

More detail: [`purview/README.md`](../purview/README.md).

---

## 9. Discovery

Discovery records which approved agents exist and what they can reach.

1. 🤖 Offline handoff for an unattended discovery agent:

   ```powershell
   python -B .\discovery\prepare_unattended_discovery.py prepare
   python -B .\discovery\prepare_unattended_discovery.py validate-response result.json --format tool-result `
     --not-before <ISO time> --now <ISO time> --maximum-age-seconds 120
   ```

2. 🤖 Discovery flow and table generators. These need input files that you
   create yourself in your tenant first. The inputs are **not** shipped:
   - `discovery\prepare_discovery.py` needs `.local-data\risk-classifier-solution.zip`
     (your exported Risk Classifier solution) and a
     `pilot-user-source-read-proof-*.json` read receipt. The template hash
     `TEMPLATE_SHA256` in the script is pinned to the lab package, so update it
     for yours.
   - `discovery\prepare_discovery_flow.py [--replacement]` needs a
     `pilot-user-native-connections-created-*.json` receipt describing your
     connections.
3. ✋ Import the generated solution with `pac solution import` and leave the
   flow **turned off** until the owner approves the first run.

Also use the native inventories: **Microsoft 365 admin center > Agents**
(Agent 365 / Agent Registry), Power Platform admin center > Copilot Studio
agents, and Defender XDR's AI-agent inventory.

---

## 10. Native lifecycle (Entra + Agent 365)

Lifecycle uses **built-in features only**. There is no custom lifecycle bot in
this kit. All of these steps are ✋ manual:

1. **Ownership:** make sure every agent has at least two owners or sponsors.
   Agent identities have a sponsor in Microsoft Entra.
2. **Entra ID Governance:**
   - Set up **access reviews** on the pilot group and on agent identities, for
     example every quarter, so owners must confirm each agent is still needed.
   - Set up **Lifecycle workflows** (leaver workflow) so an agent whose owner
     leaves is reassigned or flagged.
   - Use Conditional Access for agent identities where available.
3. **Agent 365 / Microsoft 365 admin center > Agents:**
   - Review the inventory regularly.
   - Use the admin actions **block**, **reassign owner** and **delete** for
     agents that are unused, have no owner, or are duplicates. The Catalog
     Curator's duplicate review helps you choose.
   - Set the agent sharing and publishing settings so that new agents need
     admin approval.
4. **Power Platform:** use environment groups, DLP policies and the managed
   environment **sharing limits** to keep makers in governed environments.

Write down who approves each action. The kit gives you evidence. A person
makes the decision.

---

## 11. Validate

| Check | Command | Needs cloud? |
| --- | --- | --- |
| All offline tests | `pwsh -NoProfile -File .\scripts\test-local.ps1` (`-SkipPester` to skip the slower Pester suite) | No |
| Plug-in tests | `dotnet test .\azure\native-authority-server-tests\NativeAuthority.Server.Tests.csproj` (needs .NET SDK 11) | No |
| Plug-in local check | `pwsh -File .\power-platform\scripts\Test-NativeAuthorityServerLocal.ps1` (needs .NET SDK 11) | No |
| Schema readback | Step 5b `-Phase Readback`, step 5c `-Phase Readback` | Yes (read-only) |
| Workbench | Step 6c `Verify` and `Read-WorkSurfaceRuntime.ps1` | Yes (read-only) |
| Curator | Copilot Studio test pane: ask for a duplicate review and a classification | Yes |

CI runs the same offline tests on every pull request
(`.github/workflows/validation.yml`). To run them before every local commit,
use `git config core.hooksPath .githooks`.

---

## 12. Teardown

All of these steps are ✋ manual. Work in this order, and run the context check
(step 2) first.

1. Turn off and delete the review flow, the curator flows and the discovery
   flow.
2. In Copilot Studio, unpublish (if it was published) and delete the Catalog
   Curator and Risk Classifier agents. Or delete their solutions with
   `pac solution delete --solution-name <name>`.
3. Delete the custom connectors and the connection references and connections.
4. Remove the workbench app tab and delete the private team.
5. Unregister the plug-in steps and assembly (Plug-in Registration Tool).
6. Delete the governance solution, tables and security role. If you used a
   sandbox only for this kit, it is simpler to delete or reset the sandbox
   environment.
7. Delete the pilot SharePoint site (SharePoint admin center), then remove it
   from the recycle bin if required.
8. Delete the two connector app registrations and their secrets, and the pilot
   group if it is no longer needed.
9. Remove the temporary admin roles you were given.
10. Delete `.local-data\` and `config\environment.json` from your computer when
    you no longer need the receipts.
