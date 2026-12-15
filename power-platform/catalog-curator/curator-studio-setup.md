# Catalog Curator: verified interfaces, mappings and Studio setup

> **Kit note:** this document was written while the Catalog Curator was built
> in a lab tenant. It keeps dated build notes as background. Every tenant,
> environment, bot, app and record ID shown is an example placeholder (see
> `config/environment.template.json`). Files named under `.local-data\` are
> receipts each script writes on *your* machine; they are not shipped in this
> kit. For the ordered beginner path, start with `docs/SETUP.md`.


Updated December 8, 2026. **New-agent setup only.** Documentation verification
was performed December 7. The new agent, two dedicated connector definitions,
connector apps and delegated read grants were created December 8. Runtime
connections and tool execution remain unproved. Use `curator-defender-instructions.txt` as the
instruction source. Do not copy, restore, inspect or bind to a previous Curator
or inherit its identifiers, tools, connections, settings or publication state.

## 1. New build scope and verification status

| Area | Result |
| --- | --- |
| Agent | New `Catalog Curator`, schema `cap_catalogcurator_20261208`, bot `e0e0e0e0-0000-4000-8000-000000000015`; Studio displays Standard |
| Required tenant | `e0e0e0e0-0000-4000-8000-000000000001`; independently verify every actual connection before use |
| Intended sandbox | `Capstone Agent Governance`, environment `e0e0e0e0-0000-4000-8000-000000000003`; reverify tenant/environment binding before authoring |
| Intended Dataverse | `https://example-org.crm.dynamics.com`; no new-agent data access is established |
| Instructions | `curator-defender-instructions.txt`; source/package/configuration guards passed for the new bot; runtime grounding remains unproved |
| Authentication/access | Native configuration readback verifies authentication `2/1`, access policy `2` and approved pilot group `e0e0e0e0-0000-4000-8000-000000000010`; caller isolation remains untested |
| Tools/connections/knowledge | Configure and verify explicitly using this guide; none is assumed attached to the new agent |
| Publication | Studio displays Published; acknowledged timestamp `2026-12-08T15:26:27Z` preserved during pilot configuration. User directed proceeding without investigation; no additional publication command is authorized |
| API verification | Public documentation establishes the operations below; new-agent connector authentication, response mappings and effective access remain untested |
| Required grants | `CopilotPackages.Read.All` and `ThreatHunting.Read.All`; verify actual connection grants and obtain separately approved consent where missing |

No prior agent readback establishes readiness of this new build. Do not run
fixed-target capture or authoring scripts against previous agent identifiers.
New-agent checks must use its newly captured identifiers and verified scope.

### December 8 execution and reusable-asset requirements

The user approved a bounded new-agent build: one Catalog Curator and two
read-only tools in this sandbox; if necessary, two single-tenant connector
apps with one credential each and only the documented delegated Registry/
hunting permissions; pilot-only access; and up to 12 private test turns using
existing allocated capacity. Publication, recurrence, purchases, destructive
actions and tenant-wide policy changes remain excluded.

Use supported programmatic creation/configuration where possible. Browser
steps are exceptions for necessary authentication/consent or unsupported
authoring, not the deployment recipe. Reverify each tool's actual tenant;
do not switch a shared login context or use internal provisioning APIs.

The user also requires this work to support delivery of the reusable asset
to the panel judges. Preserve the following with the implementation:

- Portable source instructions, source mappings and cloud deployment steps,
  including exact tool versions and prerequisites.
- Repeatable validation commands and a finish-line matrix showing pass,
  fail or blocked with evidence. Local fixture checks are not native proof.
- Sanitized native build/run evidence, actual runtime identities, source
  coverage, limitations and known unsupported interfaces.
- Setup, verification, stop/rollback and handover guidance in the reference
  repository. Keep secrets, live credentials and personal/security payloads
  out of the deliverable.

Preparing a reproducible repository does not establish that the agent works
in your tenant. Publishing or releasing the agent is a separate decision.

### December 8 programmatic build evidence

The guarded setup script is
`power-platform\catalog-curator\scripts\Initialize-CuratorConnectorApps.ps1`. It checks the actual
Az context and Graph token tenant, audience, expiry and existing administrative
scopes before any Graph request. No sign-in or shared-context change is attempted.
The default is read-only preflight; `-AuthorizeCreate` permits only creation of
the two named apps, their service principals and their exact delegated grants.
It never creates a credential, agent, connection or publication. The additional
`-AssignPilotAccess` switch assigns only the existing approved pilot security
group to these new enterprise apps, using an already present
`AppRoleAssignment.ReadWrite.All` setup scope; it grants no extra runtime API scope.

Both apps are now verified single-tenant with exactly one delegated read scope:
`CopilotPackages.Read.All` for Registry and `ThreatHunting.Read.All` for Defender.
Consent is `AllPrincipals` **for these new dedicated apps only**, not an extension
of a shared Microsoft connector's grants. Enterprise-app assignment is required.
Exactly the approved pilot group was assigned to each and read back; this is
configuration proof, not a denied-caller or effective runtime data-access test.
These objects alone cannot establish a working source connection.

The first creation attempt acknowledged the Registry app, service principal and
grant, then encountered an incorrect Graph readback path. After correcting that
path, receipt-based reconciliation verified those objects without recreating
them and created only the remaining Defender objects. Six creation requests in
total were acknowledged, followed by two pilot-group assignments. No credential
was generated. Sanitized local receipts
are excluded from Git:
`.local-data\curator-connector-apps-create-20261208.json` and
`.local-data\curator-connector-apps-reconciled-20261208.json` and
`.local-data\curator-connector-pilot-access-20261208.json`.

For a **fresh** approved target, use a unique receipt path in an existing excluded
evidence directory. The script intentionally refuses an existing receipt or
unrecorded app-name collision; do not rerun creation blindly:

```powershell
.\power-platform\catalog-curator\scripts\Test-CuratorConnectorApps.ps1
.\power-platform\catalog-curator\scripts\Initialize-CuratorConnectorApps.ps1 `
  -ReceiptPath '<new-preflight-receipt.json>'
.\power-platform\catalog-curator\scripts\Initialize-CuratorConnectorApps.ps1 `
  -ReceiptPath '<new-creation-receipt.json>' -AuthorizeCreate
```

For this deployment, use the existing pilot-access receipt as `-ResumeFrom` with
a **different new** `-ReceiptPath`. Resume validates the acknowledged app IDs,
scope and remote state; it does not overwrite existing objects. An unknown
creation outcome or an incompletely recorded object set requires manual
reconciliation, not retry. Preserve earlier receipts. Cleanup would be a
separately approved destructive operation; do not remove shared credentials
or tenant objects as an automatic rollback.

Local fixtures cover tenant/scope rejection before HTTP, preflight without
writes, app-name collisions, bounded creation, unknown outcomes and
duplicate-free resume. They are not native authorization or runtime proof.
The separate contract fixtures remain runnable with:

```powershell
python -B -m unittest discover -s 'power-platform\catalog-curator\new-curator' -p 'test_*.py' -v
```

The machine's .NET 8 SDK could
not install PAC 2.16.1 (which targets .NET 10). A session-local .NET 10.0.404 SDK
was installed; the subsequent package restore hit a NuGet TLS handshake failure.
The supported HTTPS NuGet v2/CDN route subsequently succeeded, allowing a pinned
folder-feed installation of PAC **2.16.1+gf5bc887**. No TLS validation bypass or
global CLI installation was attempted. SDK first-use
also reported creating an HTTPS development certificate unexpectedly; no trust
command or local service was run, and no broad certificate cleanup was attempted.
The installed tool generated fresh classic/minimal source and successfully
packed it locally. Neither operation deployed an agent.

The source is `power-platform\catalog-curator\new-curator\agent`, schema
`cap_catalogcurator_20261208`. Its instruction scalar matches the separate
instruction text. Web browsing, general model knowledge, file analysis, semantic
search and incoming agent connections are explicitly disabled, rather than
trusting the template's enabled defaults. No operational tools or knowledge
sources are attached yet.

Rebuild with the installed PAC/runtime on PATH (PowerShell 7):

```powershell
pac copilot pack --publisher-prefix cap `
  --project-dir 'power-platform\catalog-curator\new-curator\agent' `
  --solution-name CapstoneCatalogCurator `
  --output-path '<excluded-build-directory>'
```

The result is `CapstoneCatalogCurator.zip` inside the output directory. Review its
actual serialized configuration before import. In this observed pack,
Integrated/Always authentication serialized as `2/1`, but the YAML's
`GroupMembership` access policy did **not** appear in the bot XML. Native
pilot-group access therefore requires explicit configuration and readback after
import, before any private turn. Packing is not proof of access enforcement or
that the target recognizes the agent as Standard.

The initial `pac auth who` independently revealed tenant
`f1f1f1f1-0000-4000-8000-000000000003`, not the required capstone tenant. No PAC
cloud command was used through that context. The user explicitly approved
creating/selecting a named capstone PAC profile. Hosted device-code sign-in
completed, and fresh `pac auth who` / `pac env who` checks verified the required
tenant, sandbox environment, organization ID and Dataverse URL. Reverify before
each new operation group. No localhost authentication callback was used.

The guarded `power-platform\catalog-curator\scripts\Import-CuratorDraft.ps1` independently validates
the exact package, current Az/token contexts, Dataverse organization and BAP
tenant/environment binding. Its default native preflight passed. One explicitly
authorized import was rejected with HTTP 400 / `0x80040216` on December 8.
Read-only reconciliation found no matching import job, fresh-schema bot or
solution. Do not replay an unknown import or assume the source package is
deployable merely because local packing succeeded. Preserve the excluded
`curator-draft-import-authorized-20261208.jsonl` receipt and reconcile by its
recorded import-job ID.

After that absence check, the supported PAC `solution import` command
successfully imported the same package with no publish, activate or overwrite
flags. The new bot is `e0e0e0e0-0000-4000-8000-000000000015`, created at
`2026-12-08T15:25:35Z`. Readback then showed `publishedon`
`2026-12-08T15:26:27Z` despite no explicit publication command. This does not
establish distribution or the publication actor. The user was informed and
directed proceeding without investigation. Preserve that acknowledged state;
this is not permission for additional publication or an assurance that import
is publication-free. No containment/deletion or publication investigation was
performed. Receipts:
`.local-data\curator-pac-import-20261208.jsonl` and
`.local-data\curator-new-draft-readback-20261208.json`.

## 2. Important risk-data boundary

Defender documents native AI-agent posture risk, risk indicators and
recommendations in its portal. Its documented `AgentsInfo` hunting schema
does **not** expose those as named columns. No supported automated retrieval
path for those exact posture fields was established in this verification.
This is not proof that no such interface can exist.

Therefore:

- Registry data comes from Graph package APIs.
- Defender inventory/configuration data comes from Graph Advanced Hunting.
- Native posture risk stays `unknown` until a supported feed is verified, or
  an authorized reviewer supplies a dated, identity-bound Defender observation.
  Such a manual observation is not continuous automated ingestion.
- Alternatively, a separately approved policy can classify the returned
  Defender facts. Label that output **Curator policy-based classification**,
  not Defender's native score. No such mapping is adopted by this document.
- Do not substitute the existing Risk Classifier's opinion for Defender data.
  Do not assume risk properties exist inside `RawAgentInfo`.

This boundary blocks a claim of fully automated native-posture-risk delivery,
not preparation of the documented connectors and Studio configuration.

## 3. Connector settings

Use **two solution-aware custom connectors**, keeping inventory and hunting
grants separate. These are proposed connector names, not built-in products.
The Microsoft Graph custom-connector tutorial verifies the OAuth pattern;
the endpoint/permission references verify these particular operations.

| Setting | Registry connector | Defender connector |
| --- | --- | --- |
| Display name | `Capstone Registry Read` | `Capstone Defender Read` |
| Scheme / host / base URL | HTTPS / `graph.microsoft.com` / `/` | Same |
| Authentication | OAuth 2.0; Microsoft Entra ID | Same |
| Login URL | `https://login.microsoftonline.com` | Same |
| Resource URL | `https://graph.microsoft.com` | Same |
| Tenant ID | Required project tenant GUID, not `common` | Same |
| Entra app account type | Accounts in this organizational directory only | Same |
| Delegated Graph permission | `CopilotPackages.Read.All` | `ThreatHunting.Read.All` |
| Client ID / secret | Registry app's values | Separate Defender app's values |
| Scope field | Blank in the documented Entra custom-connector pattern; permissions configured on the app registration | Same |
| Redirect URI | Copy the connector-generated Redirect URL verbatim into that app's **Web** redirect URIs | Same |
| Consent | Authorized administrator, separately approved | Same |

The public tutorial uses multitenant `common`; the fixed tenant and
single-tenant app above are project-required adaptations, **not a tested
connector connection**. Verify successful tenant-bound sign-in before enabling
any operation. Never use the tutorial's multitenant defaults for this project.
Do not hard-code a generic redirect URI, use localhost, copy secrets into this
repository, or grant write permissions.

### Connection creation sequence

Microsoft's documented [Dataverse connector-management API](https://learn.microsoft.com/en-us/connectors/custom-connectors/solution-custom-api)
explicitly strips secrets from Dataverse connector properties and requires the
UI to save them in the separate supported secret store. PAC's connector-create
options do not establish an alternative secure secret-storage path here.
Do not generate an app secret into a JSON source file, pass it to Dataverse
expecting persistence, or claim a runtime connection from a saved definition.
Hosted secure secret entry and delegated sign-in remain necessary unless a
different supported secure path is verified. Use the connector-generated
per-connector redirect URL (`GlobalPerConnector`), not the legacy global URL
in the CLI's OAuth template.

**Observed definition/configuration readback, December 8:** the following are
the new definitions in solution `CapstoneCatalogCurator`, not working
authenticated connections:

| Item | Registry | Defender |
| --- | --- | --- |
| Dataverse connector ID | `e0e0e0e0-0000-4000-8000-000000000026` | `e0e0e0e0-0000-4000-8000-000000000027` |
| App client ID | `e0e0e0e0-0000-4000-8000-000000000028` | `e0e0e0e0-0000-4000-8000-000000000029` |
| Definition name | `new_capstone-20registry-20read` | `new_capstone-20defender-20read` |
| Operations | Package list and package detail GET only | Fixed-query hunting POST only |
| OAuth definition | `aad`, required tenant in supplied properties, Graph resource, `GlobalPerConnector`; UI tenant discrepancy below remains unresolved | Same supplied properties; separate app; effective tenant still needs verification |
| Credential/connection | Native Connected as user-approved MOD Administrator; Registry list/details each HTTP 200 | Native Connected as MOD Administrator; hunting returns HTTP 400 because `AgentsInfo` cannot be resolved |

Both server-generated redirect URLs were copied from fresh native readback
into only the matching new app's Web redirects, then read back successfully.
They were not inferred from a generic callback pattern. The exact values are
in excluded receipts `curator-connector-definition-readback-20261208.json`
and `curator-app-redirects-20261208.jsonl` under `.local-data`.

**December 8 UI correction / unresolved effective setting:** opening
**Solutions > CapstoneCatalogCurator > Objects > Capstone Registry Read >
Edit > Security** in the verified environment showed the correct Registry
client ID and Graph resource, but **Tenant ID = `common`**. This contradicts
the intended fixed-tenant setting in the supplied/read-back properties.
Do not treat that properties readback as proof of the effective OAuth
authority. Before saving credentials or creating a connection, configure and
verify **Tenant ID = `e0e0e0e0-0000-4000-8000-000000000001`** in the supported
Security editor, and independently check the Defender connector too.
No correction or credential save has been performed for this observation.

**Subsequent user update, December 8:** after clarification that Defender needs
its own app secret, the user reported that it was updated as well. A fresh
non-secret Dataverse readback verified both matching client IDs, required
tenant GUIDs, Graph resources and per-connector redirect mode. This does not
resolve the earlier UI discrepancy or prove credential validity, effective
sign-in tenant or a working connection. An attempted connection-metadata list
returned HTTP 404; connection existence/status remains unresolved, not absent.
The intended pilot connection account must be identified before sign-in;
do not silently use the current administrator as the runtime identity.

**Subsequent native connection/source proof, December 8:** the user explicitly
selected MOD Administrator and approved both persistent OAuth connections.
Each actual authorization URL used the required tenant GUID, its matching
dedicated app client ID, Graph resource and generated callback. This verifies
the authorization authority for those sign-ins despite the Registry editor
continuing to display `common`; treat that editor discrepancy as a future-edit
risk, not proof that those sign-ins used a different authority.

Both connection detail pages report **Connected**, owned by MOD Administrator:
Registry `e0e0e0e0-0000-4000-8000-0000-00000041` and Defender
`e0e0e0e0-0000-4000-8000-0000-00000042`. Preserve these platform identifiers
verbatim. The administrator identity is an explicitly approved lab choice,
not least-privilege runtime evidence. Neither connection is yet bound to the
new agent's evidence flows.

Registry list and one package-detail operation each returned HTTP 200. The
list reports `@odata.count = 532`: this counts catalog packages, not deployed
agents, and does not prove complete collection. For the same tested package,
list identity fields were populated while detail `appId`, `manifestId` and
`assetId` were null; preserve provenance rather than blindly replacing list
values. Defender's fixed seven-day query returned HTTP 400 `BadRequest`:
`'where' operator: Failed to resolve table or column expression named 'AgentsInfo'.`
This is a source-availability/data-context blocker, not empty inventory, low
risk or a diagnosed licensing failure. The supported source remains
`AgentsInfo`; do not silently switch to a retired table or fabricate posture
fields. Sanitized native-observation record:
`.local-data\curator-runtime-source-proof-20261208.json`.

The separately tenant-verified Defender browser surface **Security for AI >
View details > Microsoft Agent 365 in Defender** also shows a disabled button:
**You need the Entra Billing Administrator role to start a free trial**.
That is an observed caller-facing trial gate, not a complete license inventory
or a proven explanation for the hunting-table error. A billing/license owner
must verify existing entitlement and onboarding. No trial, purchase, role
change or onboarding change was attempted.

On December 8, a direct portal check in the same verified tenant/account also
found no matching table when searching **Advanced hunting > Schema** for
`AgentsInfo`. Running `AgentsInfo | getschema` in an empty **New query** returned
**Semantic error**: `'getschema' operator: Failed to resolve table or column
expression named 'AgentsInfo'`. The portal is left on that result. No agent rows
were retrieved, existing query overwritten, query saved/shared or detection rule
created. This reproduces the unresolved-table symptom outside the connector;
the underlying licensing, onboarding, rollout or data-access cause is still
unproved.

The matching Registry credential page was located through **Microsoft Entra
admin center > Entra ID > App registrations > All applications >
Capstone Registry Read > Certificates & secrets**. The browser's directory
metadata and app overview both identified the required tenant; the app's client
ID matched the table above. Use **Client secrets > New client secret** manually
and transfer its **Value**, not its Secret ID, only into the matching connector's
supported Client secret field. Never send it in chat or capture it in evidence.
Repeat with the separately identified Defender app and connector; do not
create a second connector or reuse a credential across the two apps.

Source is in `new-curator\connectors`: two OpenAPI 2 definitions and
`aad-properties.template.json`. Substitute only the matching verified app
client ID into a generated, excluded properties file; do not put a secret there.
Generate a settings file referencing that file, its OpenAPI file and the verified
environment. The installed CLI requires **either** `--settings-file` **or**
`--environment`, not both:

```powershell
pac connector create --solution-unique-name CapstoneCatalogCurator `
  --settings-file '<generated-excluded-connector-settings.json>'
```

For these already-created definitions, do not repeat `create`; use their
captured IDs and separately reviewed updates. The Registry definition returns
one raw page, not an exhaustive catalog. Cloud collection/normalization and the
agent-flow bindings remain unfinished. The Defender definition hides/defaults
a fixed query; the eventual flow must still supply constants rather than
AI-filled KQL. Native source-response schemas, pagination and runtime access
have not yet been tested.

1. In the verified sandbox solution, open **New > Automation > Custom
   connector** (or **Custom connectors > New custom connector > Create from
   blank** in the Power Apps/Power Automate maker surface).
2. Create the connector with the General/Security settings above. Create or
   select its separately authorized single-tenant app registration.
3. Configure the Graph API permission and obtain approved admin consent.
   The package API overview also calls out AI admin or Global admin roles;
   verify the least supported runtime role. Never use Global Administrator
   as the automation runtime merely because it works.
4. Save the connector; copy its generated Redirect URL to the app's Web
   redirect list. Create the connection by signing in through the hosted
   Microsoft sign-in flow. The secret belongs only in the connector's
   supported credential field.
5. Add solution connection references to the intended connections. Inspect
   the actual connection user, tenant, consent and Defender data scope.
   A correct Studio agent tenant alone does not verify its connections.
6. Confirm environment data policies permit these connectors and their
   intended Dataverse destination. Do not relax policy to make a test pass.

Custom connectors do **not** support the OAuth client-credentials grant.
Application permissions supported by Graph do not make app-only custom
connector authentication supported. This setup uses delegated connections;
unattended app-only collection needs a separately designed/approved cloud path.

Defender also requires its Security for AI onboarding, Microsoft 365 connector,
applicable licensing and hunting data authorization. A Graph permission alone
does not prove those prerequisites or coverage. Determine the tenant's active
Defender RBAC model and minimum data scope; do not assume portal access from
an Azure role or grant Security Administrator just to read hunting results.

### Exact connector operations

| Operation ID | Method and path | Request |
| --- | --- | --- |
| `ListCatalogPackages` | GET `/v1.0/copilot/admin/catalog/packages` | No body. Initial request unfiltered includes agent-containing titles. |
| `GetCatalogPackage` | GET `/v1.0/copilot/admin/catalog/packages/{id}` | Required path string `id`, taken from the list result; URI-encode as one path segment |
| `RunHuntingQuery` | POST `/v1.0/security/runHuntingQuery` | JSON body with string `Query` and `Timespan`, as below |

Use `Accept: application/json`; the hunting request also uses
`Content-Type: application/json`. The connector handles the authorization
header; never expose tokens as action inputs.

```json
{
  "Query": "AgentsInfo | where Timestamp > ago(7d) | summarize arg_max(Timestamp, *) by AgentId | where LifecycleStatus != \"Deleted\" | project Timestamp, AgentId, AgentName, Platform, SourceAgentId, EntraAgentId, PublishedStatus, LifecycleStatus, Availability, ToolsAuthenticationType, Permissions, DeclaredTools, DeclaredDataSources, Guardrails | take 201",
  "Timespan": "P7D"
}
```

This is a **documented-schema query template**, not a tenant-executed query.
Seven days and 201 rows are explicit proposed pilot query bounds, not evidence
freshness or risk policy. Reaching the row cap means incomplete coverage.
No row in this window means not observed in the window, not nonexistent/safe.
Do not project full instructions, knowledge content or raw JSON unnecessarily.

The flow must use this fixed query, not model-generated KQL. To retrieve
agent-specific evidence later, implement parameter validation and a verified
identity crosswalk first; do not concatenate untrusted input into KQL.

For registry collection, follow each opaque `@odata.nextLink` until absent.
The collector must constrain continuation to the authenticated Graph catalog
collection and approved cloud; never let the model provide an arbitrary URL.
Server-driven continuation handling may require an additional internal action
in the connector/flow. The three operations above do not by themselves prove
a complete paginated collector is implemented.

Do not select the legacy **Microsoft Defender ATP** hunting action: its
documented table scope is Defender for Endpoint, not the required `AgentsInfo`
feed, and the action is deprecated. Use Graph `runHuntingQuery` for this design.

## 4. Source-to-curator mappings

The left side is a documented source property/column. The right side is a
**proposed normalized contract**, not an existing Dataverse logical column.
Verify native response types before defining Parse JSON schemas. Preserve
null/missing values; do not supply success-shaped defaults.

| Source | Normalized field | Meaning / caution |
| --- | --- | --- |
| Package `id` | `registryPackageId` | Record ID; not a deployed-agent count |
| Package details `displayName`, `shortDescription`, `longDescription` | `name`, `summary`, `description` | Untrusted descriptive evidence |
| `platform`, `publisher`, `supportedHosts`, `elementTypes` | Same names | Preserve original values and collections |
| `version`, `lastModifiedDateTime` | `packageVersion`, `packageModifiedAt` | Not collection time |
| `appId` | `applicationClientId` | Application registration/client ID; never treat as principal ID |
| `agentIdentityId` | `registryAgentIdentityId` | Candidate identity crosswalk input, not a verified match |
| `manifestId` | `manifestId` | Source/platform correlation candidate |
| `owners` | `technicalOwnerReferences` | Not proof of accepted business sponsorship |
| `isBlocked`, `availableTo`, `deployedTo` | Same names | Availability/distribution, not execution authorization or useful adoption |
| `AgentsInfo.AgentId` | `defenderAgentId` | Defender identifier |
| `SourceAgentId`, `Platform` | `sourceAgentId`, `defenderPlatform` | Native platform identifier with platform namespace |
| `EntraAgentId` | `defenderEntraObjectId` | Enterprise application object identifier |
| `Timestamp` | `defenderObservedAt` | Snapshot time; retain latest per AgentId |
| `AgentName` | `defenderName` | Display only; not a join key |
| `PublishedStatus`, `LifecycleStatus`, `Availability` | Same names | Do not equate to identically named Registry concepts without validation |
| `ToolsAuthenticationType`, `Permissions` | Same names | Configuration evidence, not an automatic severity label |
| `DeclaredTools`, `DeclaredDataSources`, `Guardrails` | Same names | Preserve declared nature and missing evidence |
| No confirmed hunting column for native posture risk | `defenderReportedRisk = null` | `riskEvidenceStatus = unavailable`; never default to low |
| No confirmed hunting columns for native risk indicators/recommendations | Corresponding unavailable fields | Do not map tool presence or permissions directly to native indicators |
| Collector-generated | `collectedAt`, `snapshotId`, `coverageStatus`, `errors` | Explicitly distinguish collector metadata from source facts |

**Identity reconciliation:** first test a known agent's
`agentIdentityId`/`EntraAgentId` pairing against its native platform record.
Only after that proof can the pairing be accepted for this integration.
Never OR together unrelated identifiers, match only by name, or compare
`appId` to an Entra object ID. Unresolved or conflicting mappings remain
`unlinked`, with no agent-specific risk attribution.

**Alert enrichment:** `AlertInfo` supplies alert ID, timestamp and severity;
`AlertEvidence` supplies evidence linked on `AlertId`. The reviewed docs do
not establish an AI-agent identifier join. Leave agent alert attribution
unavailable until a source-backed crosswalk is proved. A windowed alert is not
necessarily an active alert; status needs its own verified source.

## 5. Cloud flow and Studio setup

These are authoring steps, not operations performed in this session. Configure
new-agent tool bindings explicitly; no previous Curator assets are prerequisites.

### Bounded operational tools

Build two agent flows in the existing sandbox solution:

| Flow / Studio tool name | Responsibility | Response |
| --- | --- | --- |
| `ReadRegistryCatalog` | Use the Registry connector; collect list/details with validated paging or read an accepted complete cloud snapshot | Compact JSON text containing records, IDs/versions, snapshot time, completeness and explicit errors |
| `ReadDefenderAgentEvidence` | Run the fixed hunting query through the Defender connector; return configuration evidence and mapping status | Compact JSON text with source snapshot time, identity fields, returned facts, unavailable posture fields and explicit errors |

For both: trigger **When an agent calls the flow**; finish with **Respond to
the agent**; return a named text output `evidenceJson`. Set **Asynchronous
response = Off** in the response action's networking settings. Save/publish
the flow as required for use as a tool, only under separate activation approval.
That is distinct from publishing the agent.

Agent flows must respond within **100 seconds**. The hunting API's own
timeout is longer; do not assume a valid API query always fits a chat turn.
For long collection, use a separately authorized cloud refresh and let these
tools read the last complete snapshot, declaring its age and failures.
Do not put a tenant-wide multi-page refresh in a chat turn without timing proof.

Do not pass free-form URLs, KQL, tenant IDs, connection names or credentials
as AI-filled inputs. Prefer fixed collection scope with no inputs initially.
The model must not expand the pilot scope or select credentials.

For standard agent flows, inspect the **actual connection references** and
demonstrate the runtime caller. Do not assume the invoking user's identity
automatically replaces a flow owner's connection. For the initial setup,
withhold activation until that identity/access check passes. Restrict any
approved shared-connection tool to authorized reviewers and enforce caller
authorization outside the prompt. Agent sharing alone is not a data guard.

For connector tools attached directly to Studio, Microsoft documents **User
authentication** versus **Agent author authentication**. Prefer user
authentication for restricted data where the selected channel supports it.
This setting does not automatically establish agent-flow connection behavior.
Do not expose the generic hunting operation directly as an AI-selectable tool.

### Agent authoring

1. Open Copilot Studio in the independently verified **Capstone Agent
   Governance** environment. Choose **Create > New agent** and the blank
   **Standard** authoring path. Create a new agent named **Catalog Curator**
   (proposed name); do not clone, restore or import a previous Curator.
2. Record the new bot ID, schema name, environment and owner from the actual
   created agent. Verify its initial tools, knowledge, authentication and
   unpublished state. Do not populate identifiers from historical records.
3. In **Overview > Instructions**, paste the separately reviewed
   `curator-defender-instructions.txt`. This is the new agent's instruction source, not
   a claim that the native agent was updated.
4. Use **generative orchestration** if enabled by environment policy.
   Standard-harness agents use it by default. In classic orchestration,
   wire explicit topics to the tools instead; do not relax an admin setting.
5. In **Tools > Add a tool**, select the two approved agent flows. Use the
   exact names above and descriptions that specify source, scope, completeness
   and failure behavior. Confirm outputs are available for the response.
6. Under **Settings > Security > Authentication**, configure Microsoft
   authentication. Set the approved participant-only scope; do not enable
   anonymous or multitenant use. Prove allowed and denied personas separately.
7. Set web search, general knowledge, file uploads and incoming agent
   connections off for this grounded standalone pilot. Verify these settings
   on the new agent rather than assuming creation defaults.
8. Use the private test surface only after connection/model-run approval.
   Publishing the new agent requires its own
   explicit scope and audience approval. No such approval is implied here.

### Knowledge configuration

Registry and Defender are **operational tools**, not public website knowledge,
uploaded inventory spreadsheets or a copy of the Defender portal.

Use **Knowledge > Add knowledge > SharePoint** only for an existing,
approved governance policy source. Required input: the actual permitted
SharePoint site/library URL and approved policy documents; none has been
verified/provided for this configuration, so leave this source unconfigured.
Never invent a site path or add a broad tenant root.

Suggested source name: `Approved Agent Governance Policy`. Suggested
description: "Approved reuse, retirement, evidence-freshness and risk-mapping
rules; not live inventory or live Defender findings."

SharePoint knowledge uses the signed-in user's access. Verify allowed/denied
access on the intended channel. Record the approved policy version and owner;
a search citation is not executable authorization. If no approved risk or
inactivity policy exists, report that gap rather than generating one.
Do not add Graph/Defender API URLs to public-web knowledge as a substitute
for authentication. No Azure AI Search, localhost or new hosting is needed.

## 6. Required verification before calling this tenant-ready

| Gate | Exact pass condition | Current result |
| --- | --- | --- |
| Local asset | Fresh source, exact instructions, disabled defaults and repeatable local package | Pass locally; PAC 2.16.1 pack succeeds; not native deployment proof |
| Connector apps | Separate single-tenant app/read grant and pilot-only assignment for each source | Pass configuration readback; eight acknowledged writes, no credentials |
| Connections | Actual custom-connector tokens/connections have required tenant, consent, identity, data role and license | Both Connected as user-approved MOD Administrator; tenant-scoped authorization verified; effective Defender data scope/license and least-privilege operation unproved |
| Inventory | Terminal package list, needed details, explicit failures and independently reconciled active-agent population | 532 distinct package IDs, no next link. Five first-party packages acquired for some users; no acquired package exposed an agent identity ID. Exact new-Curator list/detail correlation verified; deployed-agent population coverage unproved. |
| Defender | Hunting call succeeds; live schema matches; source times and coverage returned | Fixed query HTTP 400: `AgentsInfo` unresolved in this hunting context; root cause and source coverage unproved |
| Risk feed | Supported posture-field source, or explicit approval of a versioned Defender-fact classification policy | Open; no fabricated native risk mapping |
| Identity | One known agent reconciles across Registry, platform and Defender IDs; mismatch test stays unlinked | Open |
| Isolation | Authorized reviewer succeeds; denied user cannot retrieve shared-connection data | Open |
| Studio | New agent created with new identifiers; exact configured instructions/tools read back and private prompt returns grounded evidence within runtime bound | PAC import succeeded; new bot/configuration and pilot group verified; cloud tools and private runtime proof remain incomplete |
| Safe failure | Missing/stale/partial/unevaluated data yields unknown/blocked; no publication/retirement action | Local contract/provisioning/import fixtures pass; native cases unrun |

Following the rejected REST import and absence reconciliation, PAC import
succeeded. Two connector definitions and two matching app redirect updates
were acknowledged. Receipt-bound completion then verified the exact new bot
and conditionally configured/read back its pilot access while preserving the
acknowledged publication timestamp. Evidence:
`.local-data\curator-pilot-access-f1f1f1f1-0000-4000-8000-000000000005.jsonl`.
An earlier completion stopped locally on a timezone-conversion defect; the
correction preserves UTC JSON timestamps without weakening provenance/time
guards. Neither that stop nor the 418 local assertions is native runtime proof.
The user subsequently saved separate credentials securely, and this session
created the two explicitly approved connections and performed the source
tests recorded above. No secret values were read or captured. No cloud flows,
purchases, additional publication commands or private model calls have been
performed by this session.

### Local flow assets are not native tool bindings

`new-curator\flows\prepare_flows.py` reuses the repository's non-Curator
Discovery `Request/Skills` and synchronous `Response/Skills` flow shape to
prepare a Defender draft-record object with string `evidenceJson`, fixed
query, explicit failures and unknown risk. It is not a solution ZIP, a
deployment script, a verified connector export or an execution emulator.
Registry flow generation still stops until the deployed connector proves
opaque continuation. The paired local `new-curator\connectors\registry.openapi.json`
and `registry-continuation.csx` are the Registry transport candidate: the
collector passes Graph's exact `@odata.nextLink` via the internal
`X-Capstone-Registry-Continuation` header on `ListRegistryPackages`. Configure
the companion custom code for this operation; deploying the OpenAPI alone
would not implement continuation. The script rejects anything other than the
exact HTTPS Graph package-list target with a nonempty query, strips the
internal header, and forwards through the connector runtime. Never expose that
parameter to the model. Native proof must establish that the existing
delegated connection still works, that a real continuation reaches a
different page, and that collector limits, repeat links and source failures
cannot result in a false complete snapshot. Do not fabricate runtime API
bindings from a Dataverse connector GUID.

**December 8 native update:** PAC saved and exported the continuation script
and header. The first update omitted the existing OAuth custom parameters;
a second PAC update restored the fixed tenant, Graph resource, client and
callback in export, with tenant, resource and client independently read back
via Dataverse. The two native readbacks still disagree on the continuation
header, and neither verifies list-only script scope. A conditional Dataverse
reconciliation was rejected with a row-version conflict; the guard was not
bypassed. Retrying through the documented `?tag=PowerAppsRP` route with the
fresh record's ETag returned the same `0x80060882` row-version error. Do not
retry with a wildcard ETag or publish the solution to force convergence.
A subsequent verified `pac connection list` found the exact
Registry connection still listed, but did not attest connection health.
No post-update connector invocation or paging test was run. Reconcile the
definition and **Code > Operations** in the connector designer, then verify
the same connection and actual Graph continuation before generating the flow.

Microsoft's [standard-harness flow requirements](https://learn.microsoft.com/en-us/microsoft-copilot-studio/flow-agent)
require a published, synchronous flow before it can be added as a Studio tool.
Preparing a draft or verifying its definition does not meet that prerequisite.
Flow publication is a separate authorization gate from republishing the agent;
neither is authorized by the current build approval.

Run the next Registry proof in this order; keep the Defender hold separate:

The user's December 8 designer screenshot shows the continuation parameter
as an optional string in **Header**, with no default and **Visibility: none**.
This corroborates the PAC export for the parameter. A separate Code tab
screenshot shows **Code Disabled**, a disabled Operations dropdown and the
default `Hello World` sample, not the Registry continuation script. A later
screenshot shows the uploaded script, **Code Enabled**, and only
`ListRegistryPackages` selected. This proves the editor selection, not that it
was saved: a subsequent Dataverse read still did not show the list-only
scope or header. Save if needed and verify by reopening the designer before
testing the existing connection.

The user subsequently confirmed saving and reopening the designer. A fresh
tenant- and environment-verified PAC download confirmed the optional header,
the exact reviewed script, list-only scope, Graph host, and the expected
OAuth tenant, resource and client. The browser canvas could not be verified
for the capstone tenant, so no connector call was made from it. Configuration
is verified; first-page health, real continuation, detail regression and
explicit rejection of an invalid continuation remain runtime gates.

After the user signed in again, the reused tab independently verified the
capstone tenant and account. The saved connector's **Test** tab used the
original Registry connection (matched by account and creation timestamp).
`ListRegistryPackages` returned HTTP 200, passed schema validation and
returned 532 distinct IDs, matching `@odata.count`, with no `@odata.nextLink`.
The script rejected malformed continuation input with HTTP 400 and
`InvalidRegistryContinuation`. `GetRegistryPackageDetails` returned HTTP 200
with the expected ID for one package present in the list. This verifies the
terminal list response and one detail, not full details, a distinct second
page, deployed-agent coverage, or an agent tool run.

1. In the verified environment, open **Capstone Registry Read**. Confirm the
   header under `ListRegistryPackages`. Upload
   `new-curator\connectors\registry-continuation.csx`, enable **Code** and
   select only that operation before saving with **Update connector**.
   Never enable the `Hello World` sample or leave Operations blank. Reopen
   the designer and verify the saved script and scope; do not replace the
   connection or enter new credentials as part of this step.
2. In **Test**, select the existing Registry connection. Run list with no
   continuation, then run it with the exact link from that response if present.
   Confirm a different page and that a test link outside the package-list
   target is rejected by the connector. Repeat the existing detail smoke test
   to check that the update did not regress it. Record only status, page/row
   counts and whether page identities differ, not raw URLs or package payloads.
3. Build the bounded live lookup: list, shortlist, then fetch needed details
   by exact package ID. Report any unhandled continuation, detail failure, or
   selection limit separately from package and deployed-agent coverage.
   Only after approval to publish that flow,
   bind it to the new Curator and check the private authorized and denied
   paths before claiming runtime acceptance.

### Registry-only Studio acceptance while Defender is on hold

**Demo acceptance: Registry lookup and candidate listing proven in Studio.**
The published tool can look up a named package or ID and list Registry review
leads. Separate pilot and non-pilot channel tests are not a demo requirement;
the configured pilot access remains unchanged. Defender classification is
still blocked and risk remains unknown.
The observed Registry package totals are inventory counts, not
counts of unique agents or qualified candidates.

The pilot scope is organization-owned agents not already approved. The
draft lists creator-shared Registry leads with a native agent identity,
excluding identities linked to an approved publish request or a custom/LOB
lifecycle row. Custom/LOB is a conservative exclusion, not proof of formal
approval. The route reports unlinked lifecycle rows, separate package and
identity counts, and unknown Defender risk. `catalog candidates` returns the
first 20 sorted records; `catalog candidates page N` re-reads the live
source and slices a later page. This is not a frozen snapshot or traversal of
Graph continuation: if Graph emits continuation, scope remains incomplete.
Unregistered agents and approvals not represented by the Registry are outside
this evidence. No candidate is approved, published, or retired by the tool.

Use `Update-CuratorRegistryLookup.ps1 -Candidates` to preview against an
untouched published lookup and `-Candidates -SaveCandidateDraft` for its
ETag-protected draft save. Do not rerun the save against an existing draft;
`-Inspect` reports saved and published routes separately. Publish and verify the
flow first, then the agent to the existing pilot. Validate that a broad
candidate request actually selects `catalog candidates` and returns the native
expected identity set without truncation or approval claims.

The 11:28 a.m. demo-environment publication produced a version of the old
lookup, not the candidate route. The 11:29 a.m. successful run
(`<flow-run-id>`) executed `Filter_matches`, not
`Read_candidate_inventory`. PAC reported no workflow changes pushed. A
direct update was rejected by Dataverse with `0x80040203` because the flow
has an unpublished row. A user-authorized attempt to turn off the flow
temporarily did not clear that restriction; the prior active revision
was restored and read back. The candidate draft remains distinct, with
version ID `f1f1f1f1-0000-4000-8000-000000000004`. Resume with Studio's
draft-aware designer; do not retry the off-and-update sequence.

The user's subsequent designer publication promoted the correct candidate
branch. PAC published the matching Curator instructions, and independent
Dataverse readback confirmed agent publication at `2026-12-08T18:43:47Z`,
the existing exact flow relationship, and unchanged pilot access. The
pre-publication 11:29 run is not acceptance evidence for candidate listing.

The user's Studio candidate-list request invoked the published candidate
branch (`<flow-run-id>`, 3.20 s native flow). The
synchronous response contained five distinct Registry identities from 533
package rows, with no continuation, additional candidate page, or unlinked
lifecycle rows. An independent filter over the source response matched
the exact returned package IDs. No approval or org-publication rows were
observed in this run; coverage and Defender risk remained unknown.
The user supplied the final Studio reply: it displayed five candidate rows,
unknown Defender risk and coverage, an unverified reviewer, and a manual
review recommendation. It explicitly called out unresolved ownership and
lifecycle status. This is user-supplied chat evidence corroborated by the
independently verified native run, not permitted/denied pilot evidence.

The native draft is **Capstone Curator Registry Lookup**
(`e0e0e0e0-0000-4000-8000-000000000024`). The Standard starter supplied
the agent trigger and response; the text output is `evidenceJson`. In the
capstone solution, create a Registry connection reference only if missing,
point it to the existing approved connection, and verify the exact connection
ID before using it. December 8 readback verified
`cap_CapstoneCuratorRegistryRead`; the designer's **See all connections**
picker then offered it for the Registry action. Code view showed
`/providers/Microsoft.PowerApps/apis/shared_new-5fcapstone-20registry-20read-5fe0e0e0e000000043`
with `ListRegistryPackages` and the connector's nonempty connection alias.
This is not a new connection or publication.

The Studio editor did not persist the initial filter or text-output edits.
Dataverse's documented `RetrieveUnpublished` function returned the exact
draft and ETag, while ordinary workflow reads could not see the unpublished
record. `power-platform\catalog-curator\scripts\Update-CuratorRegistryLookup.ps1` verifies tenant,
organization, flow and connection reference before generating a patch.
Use `-Inspect` for authenticated readback; the default mode previews the
change against the original two-action skeleton. `-ApplyDraft` saves only
that off draft with an exact ETag and does not publish or activate it.

The saved lookup validates the search query, caps the shortlisted package
projection at four records, and reads one exact detail only when the list
identified a single match. It reports failure or incomplete evidence and
never declares deployed-agent coverage. Native draft readback confirmed
the filter, detail and synchronous text output; Studio Flow checker reported
zero errors and warnings.

The flow was subsequently published in the demo environment. Dataverse
readback confirmed the active record and its saved lookup definition. A
direct Studio flow test for `Catalog Curator` succeeded in 4.55 seconds
(run `<flow-run-id>`); action readback confirmed that
the exact-detail and response actions succeeded. Scoped output readback
verified one projected match, the same package ID in detail, no opaque
continuation in the response, and unknown package and deployed-agent coverage.
This was not an agent turn and did not verify caller isolation.

When the active flow was missing from the Studio picker, Dataverse showed
that it was not a member of `CapstoneCatalogCurator`. The guarded
`Update-CuratorRegistryLookup.ps1 -AddToSolution` command added only the
existing flow through `AddSolutionComponent`. The flow then appeared in the
picker. Studio saved `ReadRegistryCatalog`; authenticated Dataverse readback
confirmed one exact tool-to-flow relationship and unchanged pilot-only access.
Dataverse confirmed agent publication at `2026-12-08T18:16:51Z`, with pilot
settings unchanged. Two deliberate Studio maker turns invoked the flow:
the known match found the Curator and reported Defender risk as unknown
(`<flow-run-id>`, 2.83 s native flow); the synthetic
unknown identifier returned no rows (`<flow-run-id>`,
2.99 s native flow). The second answer recommended Insufficient Evidence and
did not claim enterprise-wide absence or retirement, but overstated the
bounded lookup as validated absence and inferred an accountable reviewer.
A separate observed maker run passed a broad inventory request as a search
term. The portable instructions now address these issues; live correction
and retest remain open. Maker testing does not prove pilot/denied isolation.

Run these cases only after the flow is complete and its agent binding is
verified. Record the
exact agent, flow revision, caller class, source status, run ID and elapsed
time; keep package contents and caller identities out of the panel copy.

| Case | Pass condition |
| --- | --- |
| Catalog candidate enumeration (open) | A pilot caller can list all catalog-review candidates within the agreed source scope and eligibility rules, page through them without silent truncation, and distinguish unverified candidates from approved catalog entries. Missing coverage or eligibility evidence is explicit. |
| Allowed pilot, matching Registry evidence | The Registry tool runs and returns synchronous `evidenceJson` in under 100 seconds. The reply cites matching package evidence, distinguishes catalog coverage from deployed-agent coverage, and gives a recommendation only when supported. |
| Allowed pilot, incomplete Registry evidence | A continuation, detail, or bound failure is visible as incomplete or unavailable. The reply makes no exhaustive reuse claim and draws no retirement conclusion from absence. |
| Denied caller | The applicable channel denies access or prevents evidence retrieval. No Registry data is returned, and the trace must not show the shared connection executed for that caller. |
| Defender unavailable | A Registry-backed reply can still explain a reuse candidate or an evidence gap. Risk remains `unknown`; no Defender-backed classification or retirement action is claimed. |

Track only actual private model invocations against the approved 12-turn cap.
This Registry-only gate cannot close Defender source, risk policy, or
cross-source identity acceptance.

For deployed-agent coverage, Graph [`copilotPackage.deployedTo`](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/resources/copilotpackage)
is package deployment scope, not a unique agent count. Microsoft's
[Studio inventory mapping](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/kit-agent-inventory-data-source)
identifies Dataverse `bot.synchronizationstatus.applicationId` as a candidate
platform application ID. An exact-bot, read-only check on December 8 found no
usable application GUID at that path for the new Curator. A second read did
find a valid `bot.componentidunique`, a separate candidate for exact matching
to the list `manifestId` (previously observed for another platform record).
The December 8 follow-up verified exactly one manifest match for the new
Curator. Its list row was `shared` and `acquiredForNone`, even though Studio
had reported Published. Its exact-ID detail agreed on the agent identity and
deployment scope but had a null manifest. The terminal list contained 491
`thirdParty`, 36 `firstParty`, and five `shared` package rows. Of the 532,
five were `acquiredForSome` (all first-party; none provided an agent identity
ID), 527 were `acquiredForNone`, and none were `acquiredForAll`. The independently
tenant-verified Agent 365 admin Registry also displayed 532 total rows and
showed the Curator as Available, Not shared, and Never used. This corroborates
the aggregate Registry count and the positive control; the portal count is
not an ID-by-ID comparison or the number of active or installed underlying
agents. The separate Overview trending card is not an exhaustive active
population.

The local Registry contract retains list identities when matching detail
fields are null, preserves both raw sources, and marks conflicting identities
partial rather than guessing. This is mapping behavior, not deployed-agent
coverage or an identity crosswalk.

```powershell
.\power-platform\catalog-curator\new-curator\connectors\Test-RegistryContinuation.ps1
python -B -m unittest discover -s 'power-platform\catalog-curator\new-curator'
python -B -m unittest discover -s 'power-platform\catalog-curator\new-curator\flows' -v
python -B 'power-platform\catalog-curator\new-curator\flows\prepare_flows.py' --help
```

The local continuation, mapping and flow fixtures pass. Export/readback for
the final flow, native bounded lookup, publication, agent binding and measured
timing/access/error cases remain outstanding. Defender
source unavailability is not resolved by generating a flow definition.

The [Registry transport draft](new-curator/flows/Registry-Transport.md)
now documents and exercises a local two-page/four-detail bound and a
95-second design target. This is source for the reusable handoff, not native
workflow JSON or evidence of runtime latency. It leaves collection explicitly
failed or incomplete where the draft cannot prove a complete snapshot.

## Official sources

Public documentation reviewed December 7, 2026:

- [Registry and lifecycle records](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/agent-registry-overview)
- [List packages](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/copilotpackages-list)
- [Package details](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/copilotpackagedetail-get)
- [Package API overview and roles](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/graph-api)
- [Graph custom connector tutorial](https://learn.microsoft.com/en-us/graph/tutorials/power-automate)
- [Custom connector authentication limitations](https://learn.microsoft.com/en-us/connectors/custom-connectors/connection-parameters)
- [Graph hunting API](https://learn.microsoft.com/en-us/graph/api/security-security-runhuntingquery?view=graph-rest-1.0)
- [Defender AI inventory and native risk](https://learn.microsoft.com/en-us/defender-xdr/security-for-ai/ai-agent-inventory)
- [AgentsInfo schema](https://learn.microsoft.com/en-us/defender-xdr/advanced-hunting-agentsinfo-table)
- [AlertInfo schema](https://learn.microsoft.com/en-us/defender-xdr/advanced-hunting-alertinfo-table)
- [AlertEvidence schema](https://learn.microsoft.com/en-us/defender-xdr/advanced-hunting-alertevidence-table)
- [Legacy Defender connector limitations](https://learn.microsoft.com/en-us/connectors/wdatp/)
- [Agent flow requirements](https://learn.microsoft.com/en-us/microsoft-copilot-studio/flow-agent)
- [Tool configuration](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent)
- [Tool user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-enduser-authentication)
- [Agent authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- [Knowledge sources](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)

Additional public documentation reviewed December 8, 2026:

- [PAC copilot source authoring and packaging](https://learn.microsoft.com/en-us/power-platform/developer/cli/reference/copilot)
- [PAC connector commands](https://learn.microsoft.com/en-us/power-platform/developer/cli/reference/connector)
- [Custom connector secret-storage boundary](https://learn.microsoft.com/en-us/connectors/custom-connectors/solution-custom-api)
- [Per-connector OAuth redirects](https://learn.microsoft.com/en-us/connectors/custom-connectors/)
- [App role assignment](https://learn.microsoft.com/en-us/graph/api/serviceprincipal-post-approleassignedto?view=graph-rest-1.0)
