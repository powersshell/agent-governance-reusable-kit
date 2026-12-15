# Agent Governance Reusable Kit

The working pieces from an agent-governance demo ("stopping agent sprawl") in a
Microsoft 365 tenant, packaged so you can import them into your own Power
Platform environment.

It contains exactly what ran in the lab tenant:

| Piece | What it does |
| --- | --- |
| **Agent Governance Advisor** (Copilot Studio agent) | You name one agent. The Advisor looks it up in the Microsoft 365 Agent Registry (and, if connected, Defender and Purview), checks it against the other known agents for possible duplicates, and explains its risk class: what data it touches, how autonomous it is, and whether it makes decisions about people. |
| **Capstone Governance Workbench** (canvas app) | The dashboard. Shows agents that are waiting for review and the board's decisions, and lets a reviewer send a case for approval. Runs as a Power App or a private Teams tab. |
| **Capstone Workbench - Native Review** (cloud flow) | The approval flow. Sends a Teams/Outlook approval to the reviewer and writes the decision back to Dataverse. If nobody answers in 30 minutes, the run ends and the request needs to be sent again. |
| **Capstone Curator Registry Lookup** (cloud flow) | Called by the Advisor to read the Agent Registry through a read-only custom connector. |
| **Purview pilot site script** (optional) | Creates a private, locked-down SharePoint site for testing sensitivity labels. See [`purview/`](purview/). |

Lifecycle actions (block, reassign or delete an agent) use the **built-in**
Microsoft Entra lifecycle policies and Agent 365 admin actions. The kit has no
custom lifecycle bot.

> **Status:** a demo pattern, not a product. It contains no real tenant data:
> every ID is an example placeholder that you replace with your own.

## What is in the repo

```text
config/environment.template.json   the values you fill in (no secrets)
scripts/New-ConfiguredKit.ps1      puts your values into a copy of the kit
scripts/Build-KitSolution.ps1      turns the solution source into importable zips
solution/src/                      the two Power Platform solutions (source form)
purview/                           optional pilot-site script and its offline test
```

See [`solution/README.md`](solution/README.md) for what each solution holds.

## Before you start

- A Power Platform environment **with Dataverse**, and rights to import
  solutions (System Administrator or System Customizer).
- Copilot Studio and Power Apps/Power Automate licences for the person
  importing and using it. The Advisor's flows use the Dataverse and Approvals
  connectors.
- To read the Agent Registry, Defender or Purview: an Entra app registration for
  each custom connector you plan to use, with admin consent for its read-only
  permissions.
- PowerShell 7.2 or later on Windows, macOS or Linux. Nothing runs on
  `localhost`; all sign-in happens in the Microsoft cloud portals.

## Deploy it

1. **Fill in your values.** Copy `config\environment.template.json` to
   `config\environment.json` (Git ignores this file) and replace each
   `"<...>"`. Each key has a description and says where to find the value.
   Keys marked `packaged` or `optional` can stay as `"<...>"`.

2. **Make your personalised copy.**

   ```powershell
   pwsh -File .\scripts\New-ConfiguredKit.ps1
   ```

   This writes a copy to `.local-data\configured-kit` with the placeholders
   replaced by your values. The original files are not changed.

3. **Build the zips.**

   ```powershell
   pwsh -File .\scripts\Build-KitSolution.ps1 -SourceDirectory .\.local-data\configured-kit\solution\src
   ```

   Output in `.local-data\solution-build`: a `.zip` and a `.settings.json` for
   each solution.

4. **Import, in this order:** `CapstoneDiscoveryReviewProof` first, then
   `CapstoneCatalogCurator`. Either:
   - In the browser: [Power Apps](https://make.powerapps.com) > **Solutions** >
     **Import solution**, choose the zip, and pick or create connections when asked.
   - Or with the [Power Platform CLI](https://learn.microsoft.com/power-platform/developer/cli/introduction):

     ```powershell
     pac solution import --path .local-data\solution-build\CapstoneDiscoveryReviewProof.zip `
         --settings-file .local-data\solution-build\CapstoneDiscoveryReviewProof.settings.json
     ```

## After import (manual steps)

1. **Connections.** In each solution, open **Connection references** and pick
   a connection for any that are empty (Dataverse, Approvals, and the custom
   connectors you use).
2. **Custom connectors.** Open each one, check the host and API name, and enter
   your app registration's client ID and secret. Secrets are never stored in
   this repo.
3. **Standing policy row.** The Workbench needs one active row in the
   *Standing Policy Revision* table. Create it in the table, then put its row ID
   in the `cap_KitStandingPolicyRevisionId` environment variable.
4. **Turn on the flows.** Turn on *Capstone Workbench - Native Review* and
   *Capstone Curator Registry Lookup*.
5. **Security roles.** Give the reviewer the Workbench roles (in the demo one
   person held every role).
6. **Publish the Advisor.** In Copilot Studio, open *Agent Governance
   Advisor*, check authentication, select **Publish**, and add it to Teams if
   you want.
7. **Share the Workbench** app with reviewers, or add it as a Teams tab.
8. **Purview (optional).** Run the pilot-site script in [`purview/`](purview/),
   then create the sensitivity label and label policy in the Microsoft Purview
   portal.
9. **Lifecycle.** Set Microsoft Entra lifecycle policies and use Agent 365
   admin actions for block, reassign and delete.

## Known limits

- The zips are rebuilt from cleaned source and **have not yet been imported
  into a clean environment**. Use a sandbox environment first.
- The demo used one account for every role. Split roles across people before
  any real use.

## Licence

[MIT](LICENSE)
