# Power Platform solutions

This folder holds the components as **two unmanaged Power Platform solutions
in source form**. `scripts\Build-KitSolution.ps1`
turns each folder under `src\` into a zip file you can import.

| Solution (display name / unique name) | What is inside |
| --- | --- |
| **Agent Governance Workbench** / `CapstoneDiscoveryReviewProof` | The **Governance Workbench** canvas app (the dashboard), the **Governance Workbench - Native Review** approval flow (Approvals, 30-minute timeout), the governance Dataverse tables and forms, 5 security roles, connection references and environment variables. |
| **Agent Governance Advisor** / `CapstoneCatalogCurator` | The **Agent Governance Advisor** agent (Copilot Studio) with its instructions and topics, the **Governance Advisor Registry Lookup** flow, 3 read-only custom connectors (Agent Registry Read, Agent Defender Read, Agent Purview Read), connection references and environment variables. |

Import the **Workbench solution first**, then the **Advisor solution**.
The full steps are in the [main README](../README.md#deploy-it).

Display names are plain, but some internal names still start with "Capstone":
the solution unique names, folder and file names, connector IDs, the `cap_`
table prefix and the five security role names. Other parts depend on those
exact names (the setup script, for example, derives role IDs from the role
names), so they are deliberately unchanged.

Every tenant, environment, record and connection ID in `src\` is an example
placeholder. `scripts\New-ConfiguredKit.ps1` swaps them for your values before
you build.

## Environment variables

Defined in [`environment-variables.json`](environment-variables.json). Each one
maps to a key in `config\environment.json`. The build writes your value both as
the variable's default and into the `.settings.json` file.

| Variable | Config key | Solution |
| --- | --- | --- |
| `cap_KitTenantId` | `TENANT_ID` | both |
| `cap_KitDataverseUrl` | `DATAVERSE_URL` | both |
| `cap_KitOperatorUserId` | `OPERATOR_DATAVERSE_USER_ID` | Workbench |
| `cap_KitReviewerUpn` | `REVIEWER_UPN` | Workbench |
| `cap_KitStandingPolicyRevisionId` | `STANDING_POLICY_REVISION_ID` | Workbench |
| `cap_KitEnvironmentId` | `POWER_PLATFORM_ENVIRONMENT_ID` | Advisor |
| `cap_KitOrganizationId` | `DATAVERSE_ORGANIZATION_ID` | Advisor |
| `cap_KitPeopleWarningSigns` | none (ships with a default list; edit it after import) | Advisor |

## Connection references

Defined in [`connection-references.json`](connection-references.json). A
connection reference is a placeholder for a connection that you own (for
example your Dataverse or Approvals connection). If you put a connection ID in
the matching config key, the settings file binds it on import. If you leave it
empty, the import still works and you pick the connection afterwards. Flows
stay **off** until you turn them on.

## Known limits

- Built and tested end to end in a working Microsoft 365 tenant. The
  published zips are rebuilt from that build with tenant-specific values
  removed, so import them into a sandbox environment first.
- Power Apps may show a checksum warning the first time you open the canvas
  app in the editor. Save it once.
- After import, check that each custom connector's host and API name are right.
- The duplicate and reuse check shows Defender and Purview signals only for the
  (up to five) lookalikes it reads. Purview activity appears only for agents
  with a saved audit query mapped in the Registry Lookup flow; others show
  "unknown". Offline source checks (no tenant needed):
  `powershell.exe -NoProfile -File .\solution\Test-AdvisorDuplicateReviewSignals.ps1`.
