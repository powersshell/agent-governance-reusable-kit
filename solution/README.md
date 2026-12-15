# Power Platform solutions

This folder holds the components as **two unmanaged Power Platform solutions
in source form**. They keep their original technical names, which start with
"Capstone". `scripts\Build-KitSolution.ps1`
turns each folder under `src\` into a zip file you can import.

| Solution | What is inside |
| --- | --- |
| `CapstoneDiscoveryReviewProof` | The **Capstone Governance Workbench** canvas app (the dashboard), the **Capstone Workbench - Native Review** approval flow (Approvals, 30-minute timeout), the governance Dataverse tables and forms, 5 security roles, connection references and environment variables. |
| `CapstoneCatalogCurator` | The **Agent Governance Advisor** agent (Copilot Studio) with its instructions and topics, the **Capstone Curator Registry Lookup** flow, 3 read-only custom connectors (Agent Registry, Defender, Purview), connection references and environment variables. |

Import **CapstoneDiscoveryReviewProof first**, then **CapstoneCatalogCurator**.
The full steps are in the [main README](../README.md#deploy-it).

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

## Connection references

Defined in [`connection-references.json`](connection-references.json). A
connection reference is a placeholder for a connection that you own (for
example your Dataverse or Approvals connection). If you put a connection ID in
the matching config key, the settings file binds it on import. If you leave it
empty, the import still works and you pick the connection afterwards. Flows
stay **off** until you turn them on.

## Known limits

- The zips are rebuilt from cleaned source and **have not yet been imported
  into a clean environment**. Try a sandbox environment first.
- Power Apps may show a checksum warning the first time you open the canvas
  app in the editor. Save it once.
- After import, check that each custom connector's host and API name are right.
