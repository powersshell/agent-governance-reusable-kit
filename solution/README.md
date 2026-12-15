# Power Platform solution package

This folder holds the kit's Power Platform parts as **two unmanaged solutions in
source form**. `scripts\Deploy-Kit.ps1` (phase `SolutionImport`) builds them into
importable zip files with your values and imports them with `pac`. You can also
build them yourself:

```powershell
pwsh -NoProfile -File .\scripts\Build-KitSolution.ps1 -ConfigPath .\config\environment.json
# Output: .local-data\solution-build\<Solution>.zip and <Solution>.settings.json
pac solution import --path .local-data\solution-build\CapstoneDiscoveryReviewProof.zip `
    --settings-file .local-data\solution-build\CapstoneDiscoveryReviewProof.settings.json
```

Import **CapstoneDiscoveryReviewProof first**, then **CapstoneCatalogCurator**.
Run the build from the configured copy (`New-ConfiguredKit.ps1` output), so the
example IDs in the source are already replaced with yours. Deploy-Kit does this
for you.

## What is in each solution

| Solution | Contents |
| --- | --- |
| `CapstoneDiscoveryReviewProof` (core) | 7 governance tables (authority head, board decision, business scope version, observation, policy evaluation receipt, sponsor attestation, standing policy revision) plus their relationships and forms. 5 security roles (Board Recorder, Sponsor, Preparation Reader, Scope Submitter, Observation Writer). The Workbench canvas app. The native review flow (Approvals, 30-minute timeout). 6 connection references and 5 environment variables. |
| `CapstoneCatalogCurator` | The Catalog Curator agent (Copilot Studio) with its instructions, topics and actions. The registry lookup flow. 3 custom connectors (Registry, Defender, Purview read). 4 connection references and 4 environment variables. |

The source came from a read-only `ExportSolution` of a working lab environment
(both at version 1.0; 23 and 34 components). It was then cleaned by
`tools\sanitize_solution_export.py`, so every tenant, environment, record and
connection ID is an example placeholder.

## Environment variables

Defined in [`environment-variables.json`](environment-variables.json). Each one
maps to a key in `config\environment.json`. The build writes your value both as
the variable's default and into the settings file.

| Variable | Config key | Solution |
| --- | --- | --- |
| `cap_KitTenantId` | `TENANT_ID` | both |
| `cap_KitDataverseUrl` | `DATAVERSE_URL` | both |
| `cap_KitOperatorUserId` | `OPERATOR_DATAVERSE_USER_ID` | core |
| `cap_KitReviewerUpn` | `REVIEWER_UPN` | core |
| `cap_KitStandingPolicyRevisionId` | `STANDING_POLICY_REVISION_ID` | core |
| `cap_KitEnvironmentId` | `POWER_PLATFORM_ENVIRONMENT_ID` | curator |
| `cap_KitOrganizationId` | `DATAVERSE_ORGANIZATION_ID` | curator |

## Connection references

Defined in [`connection-references.json`](connection-references.json). A
connection reference is a placeholder for a connection that you own. If you put a
connection ID in the matching config key, the settings file binds it on import.
If you leave it empty, the import still works and you bind it afterwards
(✋ **Manual**: Solutions > the solution > Connection references). The flows
stay **off** until the owner turns them on.

## Not in the package (still manual or scripted separately)

- ✋ **Native authority plug-in.** It was not registered in the source
  environment, so it could not be exported. Build, sign it with your own key
  and register it (SETUP section 5d).
- ✋ **Standing policy revision row.** This is data, not a solution component.
  Create it (SETUP 5c), then set `cap_KitStandingPolicyRevisionId`.
- **Risk Classifier agent and the discovery flow/table.** These were not in the
  exported solutions. Use the existing scripts (SETUP 7d and 9).
- ✋ **Copilot Studio authentication, sharing and publishing**, admin consent,
  client secrets, licences, Purview label policies and Entra/Agent 365 lifecycle
  settings. See the manual checkpoints in [docs/SETUP.md](../docs/SETUP.md).

## Known limits (not yet proven by an import)

- The packages were rebuilt from sanitized source and **have not been imported
  into a clean environment yet**. Test in a sandbox environment first.
- The environment variable definitions were added offline. The flows read them
  instead of fixed IDs, but this has not been checked on a live import.
- The canvas app is repacked from source. Power Apps may report a checksum
  warning when you first open it in the editor; save it once.
- The custom connectors keep the API name suffix from the source. Check that
  each connector's host and API name are right after import.
- `pac` (Power Platform CLI) is needed for the import.

## For maintainers: refreshing the source from an export

Export the solutions from **your** environment (read-only), then run:

```powershell
python solution\tools\sanitize_solution_export.py --export <Solution>.zip `
    --output solution\src\<Solution> --map <private-id-map.json> --force
python -B -m unittest discover -s solution\tools -p "test_*.py"
```

The map file lists `[real, placeholder]` pairs under `guids` and `strings`.
Keep it, and the raw export, **outside** the repository. The sanitizer stops if
any mapped real value is left in the output. Search the repository for your
real IDs and URLs before you commit.
