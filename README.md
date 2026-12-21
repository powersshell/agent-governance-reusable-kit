# Agent Governance Reusable Kit

Agent-governance components for Microsoft 365, packaged so you can import
them into your own Power Platform environment, plus tool-neutral templates for
the method behind them.

> **Status:** a reference implementation, not a supported product. It contains
> no real tenant data: every ID is an example placeholder that you replace
> with your own.

**Contents:** [Why this kit](#why-this-kit) ·
[The components](#the-components) ·
[Architecture](#architecture) ·
[What it looks like](#what-it-looks-like) ·
[Design choices and lessons](#design-choices-and-lessons) ·
[What is in the repo](#what-is-in-the-repo) ·
[Before you start](#before-you-start) ·
[Permissions](#permissions-for-the-registry-defender-and-purview-connectors) ·
[Deploy it](#deploy-it) ·
[After import](#after-import-manual-steps) ·
[Defender setup](#defender-setup-security-for-ai) ·
[Known limits](#known-limits) ·
[References](#references)

## Why this kit

**The problem.** Once anyone can build an agent in Copilot Studio, Teams or
Foundry, agents multiply faster than anyone can review them. Many have no
clear owner, several do the same job, and a few touch sensitive data or
help make decisions about people. Microsoft provides the controls to find,
block and remove agents. What most organisations lack is the step before
that: a consistent way to decide whether an agent should exist, who answers
for it, and a record of why.

**Who it's for.** Architects, platform owners and governance or risk leads
who need an agent review process that a board can run and an auditor can
check.

**What you get.** A repeatable review: each agent is classified from
evidence, clear low-risk cases are approved by a written rule, everything
else goes to a named person, and every decision is recorded with its reason.
Enforcement stays with Microsoft's own admin and lifecycle controls.

### How it compares

| Option | What it covers | What this kit adds |
| --- | --- | --- |
| [CoE Starter Kit](https://learn.microsoft.com/power-platform/guidance/coe/starter-kit) | Inventory and admin dashboards for Power Platform resources, including Copilot Studio agents | A per-agent risk review with evidence from the Agent Registry, Defender and Purview, and a board decision record |
| [Agent 365 and Microsoft 365 admin center](https://learn.microsoft.com/microsoft-agent-365/admin/manage-copilot-agents-integrated-apps) | Agent inventory, publish approval, blocking and lifecycle actions | The decision before enforcement: risk class, duplicate check, low-risk rule, named reviewer and recorded reason. The kit uses these admin controls rather than replacing them |
| Manual review (forms, email, spreadsheets) | Works anywhere, no build needed | The same method made consistent and auditable. If you stay manual, use the [`pattern/`](pattern/) templates |

## The components

| Piece | What it does |
| --- | --- |
| **Agent Governance Advisor** (Copilot Studio agent) | You name one agent, or describe one you want to build. Every answer starts with a recommendation (for example *Not ready for the catalog yet*, *Keep: no duplicate found* or *Reuse an existing agent instead of building a new one*) and a next step. The evidence follows: the agent's record in the Microsoft 365 Agent Registry (and, if connected, Defender and Purview), possible duplicates among the other known agents, and its risk class: what data it touches, how autonomous it is, and whether it makes decisions about people. It advises; a person decides. |
| **Governance Workbench** (canvas app) | The dashboard. Shows agents that are waiting for review and the board's decisions, and lets a reviewer send a case for approval. Runs as a Power App or a private Teams tab. |
| **Native Review** (cloud flow) | The approval flow. Sends a Teams/Outlook approval to the reviewer, showing the Advisor's recommendation first and labeled as advice only, and writes the decision back to Dataverse. If nobody answers in 30 minutes, the run ends and the request needs to be sent again. |
| **Registry Lookup** (cloud flow) | Called by the Advisor. Reads the agent's record from the Agent 365 catalog, Defender and Purview through three read-only custom connectors. |
| **Purview pilot site script** (optional) | Creates a private, locked-down SharePoint site for testing sensitivity labels. See [`purview/`](purview/). |

Lifecycle actions (block, reassign or delete an agent) use the **built-in**
Microsoft Entra lifecycle policies and Agent 365 admin actions. The kit has no
custom lifecycle bot.

> **Not on Power Platform?** The method works without this build. The
> [`pattern/`](pattern/) folder has tool-neutral templates: an intake form,
> a risk classification guide, board decision rules with a decision-record
> template, and a roles table.

## Architecture

![How it all works together: existing agents from Copilot Studio, Microsoft Foundry and connected third-party platforms flow automatically into the Agent 365 registry. New agent requests go through the Governance Workbench, which saves each case in Dataverse, and the Agent Governance Advisor, then the board's rule approves low-risk agents or sends the rest to a person in Teams Approvals; once approved, the owner publishes the agent and it joins the registry. The Advisor checks the registry for risk and duplicates and suggests reuse. Defender and Purview read the registry, and their signals feed the Advisor read-only.](docs/how-it-works.svg)

The moving picture shows how the pieces work together. The diagram below
shows which product runs each piece.

![Architecture: people work in Teams, governance services run on Power Platform with Workbench cases stored in Dataverse, the Microsoft control plane provides inventory, identity, security and data signals, and agents keep running where they are built](docs/architecture.png)

How a case moves through the kit:

1. **Queue.** The Governance Workbench shows agents waiting for review, in
   Teams or as a Power App.
2. **Look up.** A reviewer names an agent to the Agent Governance Advisor,
   which calls the Registry Lookup flow to read the agent's record from the
   Agent 365 catalog and, if connected, Defender and Purview.
3. **Classify.** The Advisor recommends what to do next, then explains the
   agent's risk class (data, autonomy, decisions about people) and flags
   likely duplicates or an existing agent to reuse.
4. **Decide.** The reviewer sends the case for approval. The Native Review
   flow runs the `board-lowrisk-v1` rule: clearly low-risk agents are
   approved by rule; everything else goes to a named reviewer as a Teams or
   Outlook approval.
5. **Record.** The decision, reason and evidence are written to Dataverse
   and shown in the Workbench.
6. **Enforce.** The agent's owner publishes it, or an admin blocks,
   reassigns or removes it, using Microsoft's own admin and Entra lifecycle
   controls.

Each connector reads as the signed-in person with one read-only permission.
See [Permissions for the Registry, Defender and Purview
connectors](#permissions-for-the-registry-defender-and-purview-connectors) for
the exact APIs and roles. Defender can also alert the board about new or risky
agents; see the
[optional section](docs/defender-setup.md#optional-defender-alerts-in-the-boards-teams-channel).

Everything runs in Microsoft's cloud services. There is no web server, Azure
virtual machine or `localhost` component to host.

## What it looks like

Screenshots from a test tenant with sample data and fictional people.

**Governance Workbench: board posture.** What is waiting for the board,
what the low-risk rule approved, and why other agents needed a person.

![Governance Workbench board posture dashboard in a Teams tab, showing counts for waiting, auto-approved, needs attention, owner gaps and duplicates, how submissions were routed, why agents needed a person, and the board queue](docs/workbench-board-posture.jpg)

**Agent Governance Advisor: classifying one agent in Teams.** The Advisor
starts with a recommendation, then names the owner, reports Defender's risk
signals and lists what a person still needs to check. It recommends only; a
person decides.

![Agent Governance Advisor in Teams answering "Classify Product Checker" with a recommendation (not ready for the catalog yet), then the owner, Defender risk signals and what is still missing, with callouts on each row](docs/advisor-classify.jpg)

## Design choices and lessons

The kit is built on one idea: **the board decides and records; Microsoft's
built-in controls enforce.** Every choice below follows from it.

### Design choices

- **The board decides, Microsoft enforces.** The kit records who reviewed an
  agent, what was decided and why. Blocking, removing, sharing limits and
  publish approval stay in the
  [Microsoft 365 admin center](https://learn.microsoft.com/microsoft-agent-365/admin/manage-copilot-agents-integrated-apps)
  and [Entra lifecycle policies](https://learn.microsoft.com/entra/id-governance/agent-lifecycle-policies).
  The kit doesn't rebuild controls Microsoft already provides, and it never
  needs rights to change other people's agents.
- **Approval doesn't publish.** An approved case is a recorded decision. The
  agent's owner then
  [publishes it in Copilot Studio](https://learn.microsoft.com/microsoft-copilot-studio/publication-fundamentals-publish-channels)
  as usual. This keeps the flow read-only towards the agents it reviews.
- **Rules first, people for the rest.** A standing policy approves clearly
  low-risk agents and saves a receipt that explains why. Everything else goes
  to the board through a
  [Power Automate approval](https://learn.microsoft.com/power-automate/get-started-approvals).
  Board time is spent on agents that need judgement.
- **Three risk questions.** The Advisor classifies each agent by what data it
  touches, how much it acts on its own, and whether it makes decisions about
  people. These are questions a business owner can answer, not only a
  security specialist.
- **Check the catalog before building.** The Advisor compares the agent with
  the other known agents in the Agent 365 catalog and points out likely
  duplicates, so teams can reuse an existing agent instead of building another.
  It ends with one recommendation (merge, keep, reuse before you build, or
  build new) and a next step for the owner.
  For each lookalike it checks (up to five), it also shows that agent's
  Defender security warnings and its Purview audit activity (is it used?), read
  only from the same lookup. These are checks before reuse, not a risk score;
  a missing signal is shown as unknown. A person still decides; nothing is
  merged or retired.
- **Read-only, delegated connectors.** Each connector holds one read-only
  permission and reads as the signed-in person. The Advisor can never see more
  than that person can.
- **Defender detects, the board decides.** Defender's agent inventory can
  raise an alert for a new or risky agent (see the
  [optional section](docs/defender-setup.md#optional-defender-alerts-in-the-boards-teams-channel)).
  The alert opens a review; it doesn't replace one.

### Lessons from building it

- **Read the platform's real state, not your own records.** During the build,
  an agent showed as published even though nobody in our process asked for
  it. Look up the actual state in the catalog before acting on a decision.
- **A passing check isn't a working agent.** Copilot Studio's design-time
  checker reported no errors while the agent still failed in a real
  conversation. Test the actual conversation and the actual flow run.
- **Approvals expire.** The approval step waits 30 minutes. Unanswered requests
  need to be sent again, so reviewers should know when to expect them.
- **Add Teams tabs in Teams.** A tab created through Microsoft Graph existed
  but didn't appear in the new Teams client. Adding it in Teams worked.

### Automated-decision rules (Colorado and California)

Two US state rules apply from 1 January 2027 to automated tools that make or
shape important decisions about people, such as hiring:
[Colorado SB26-189](https://leg.colorado.gov/bills/sb26-189) and the
[California CCPA ADMT regulations](https://cppa.ca.gov/announcements/2025/20250923.html).
Colorado's attorney general adopted rules that take effect on 14 January 2027
and said it won't enforce the law for the first three months after that.
The kit supports compliance work; it doesn't make anyone compliant.
Sources were rechecked on 18 December 2026.

| What the rules require | What the kit provides | Who still does it |
|---|---|---|
| Know which tools are covered (Colorado: consequential decisions; California: significant decisions) | The intake asks whether each agent decides about people; the registry inventory makes sure every agent is asked. [People warning signs](#people-warning-signs) in Defender or Purview evidence also flag an agent, even if the maker said no. The review flow tags each case with the rules to check (`Colorado ADMT`, `California ADMT`) and the approver sees them | Legal confirms whether a flagged agent is covered |
| California risk assessment before use (sensitive personal information, selling or sharing, significant decisions, profiling employees or applicants, training decision tools) | The review flow adds `California risk assessment` tags from the data sensitivity answer: sensitive data, or personal/unknown data to check for sharing, training and profiling | The privacy team writes it before the processing starts; existing processing by 31 December 2027; summary and attestation by 1 April 2028 |
| Human review (Colorado: on request after an adverse outcome, where commercially reasonable; California: a way to appeal or opt out) | The board rule never auto-approves an agent that decides about people, and the board can require a review route as a condition | The business owner reviews individual decisions; the board approves the agent, not each decision |
| Keep records for at least 3 years (Colorado: deployers, 3 years after each decision) | Board decisions, rule tags, Advisor recommendations, owners and approval receipts are stored on the case in Dataverse. [Keep records for three years](pattern/board-decision-rules.md#keep-records-for-three-years) names the settings | An admin sets Dataverse and Purview audit retention to 3 years or more before go-live (the kit doesn't configure it); the agent owner keeps the records of each decision the agent shapes |
| Documentation of intended use, limits and review instructions (Colorado) | The request records purpose, data and actions; the Advisor explains the risk class | The maker or vendor writes the full documentation |
| Tell people: pre-use notice, explanation after an adverse outcome, access and correction (both); opt-out (California) | Not built in; the board can require them as approval conditions | The agent owner and Legal build them into the agent and process |
| Track readiness | The Workbench Board Posture screen shows **ADMT ready N of M**: agents that decide about people (or show warning signs) with a named owner, a board decision and rule tags, out of all such agents. It also counts agents by [CO/CA AI law status](#agent-365-registry-tags) | Leadership tracks it; the reviewer records Legal's answer on the case |
| Show each agent's status where admins look | Each case gets a **Regulatory status** in Dataverse, and the kit tells a person which [Agent 365 Registry tag](#agent-365-registry-tags) to add, replace or remove | An admin adds the tag by hand (no Graph API for tags) |

#### People warning signs

A maker can say "no, this agent doesn't decide about people" and be wrong.
So the kit also looks for warning signs in the evidence it already reads:

- **Defender**: the agent's description, tools, data sources, capabilities
  and MCP servers (from the `AgentsInfo` table). Not its instructions.
- **Purview**: the sensitivity label IDs on files the agent used.

If a sign is found, the agent is treated as one that may decide about people.
It is rated High, it is never auto-approved, the Colorado and California
rule tags are added, and the reviewer sees a plain reason, for example:
*Warning signs suggest this agent may make decisions about people (it uses
Workday). A person needs to check.*

A warning sign is only a reason for a person to look. It is not a legal
finding, and no warning signs does not prove the agent is safe.

**Change the list.** The list lives in one place: the
`cap_KitPeopleWarningSigns` environment variable. It is a comma-separated
list of words, such as `HR, Workday, payroll, applicant, resume`. Matching
ignores case. Words of three letters or fewer (like `HR` or `CV`) match only
as whole words; longer words match anywhere in the text. To flag a Purview
sensitivity label, add its label ID (a GUID). Keep the list short: each
extra word can cause false alarms.

#### Agent 365 Registry tags

Each agent's status lives with the agent in the Agent 365 Registry, as one
of two tags:

- `CO/CA AI law: check needed`: warning signs were found, or the maker said
  the agent decides about people. Legal hasn't decided yet.
- `CO/CA AI law: covered`: Legal confirmed the Colorado/California rules
  apply.
- No tag: not flagged, or Legal said it's not covered.

Microsoft Graph has no API for Registry tags yet, so a person adds them in
the Microsoft 365 admin center. The kit tells them exactly what to do: the
approval message and the Workbench case screen show one line, such as
*Action in Agent 365: open this agent in Agents > Registry and add the tag
"CO/CA AI law: check needed".* The status is also stored on the case in
Dataverse (**Regulatory status**), and the reviewer records Legal's answer
there. See [Agent 365 Registry tags](pattern/agent-365-registry-tags.md).

This is design guidance, not legal advice.

### What could go wrong, and what stops it

| Risk | What stops it | What remains |
|---|---|---|
| Hidden instructions in an agent's name or description try to make the Advisor say "low risk" | The Advisor only recommends. Auto-approval also needs the maker's declared answers (no decisions about people, a named owner, public or internal data, no duplicate) and the board rule. An unreadable Advisor result sends the case to the board. The connectors are read-only. | Not tested against deliberate attacks. Turn on Defender real-time protection, in audit mode first (see [Defender setup](#defender-setup-security-for-ai)). |
| A maker gives a wrong answer, such as "this agent makes no decisions about people" | The Advisor reads the agent separately; a High result goes to the board whatever the maker declared. [People warning signs](#people-warning-signs) (such as Workday or payroll) in Defender or Purview evidence also stop auto-approval. Every auto-approval leaves a receipt. | If the maker and the Advisor are both wrong, the agent is auto-approved. Lifecycle review is the backstop. |
| The maker approves their own agent | Approvals go to the reviewer set in `cap_KitReviewerUpn`, not to the maker. | One account plays every role while you try it out. Use a separate reviewer, ideally a group, for real use. |
| The Advisor exposes data it shouldn't | Three connectors, each with one delegated read-only Graph permission. They read agent metadata and audit records, not business content. | Do your own permission review before real use. |
| The Advisor is wrong or invents a reason | It works from the agent's registry record, its reason is stored on the case, and failures go to the board. | Small test only (below). |
| Someone changes the rule, the case or the agent while a decision is pending | Each receipt names the rule revision. Before writing the decision back, Native Review checks that neither the case nor the source agent changed. | No tamper-evident hash; the rule is protected only by Dataverse security roles. |
| The approval times out or the write-back fails | The case is marked "Needs attention" and is never approved by default. | One failed write-back needed a manual fix during testing. |

### How the Advisor was tested

| Test | Result | Limit |
|---|---|---|
| Prepared cases | 8 of 8 gave the expected risk class and response format, with no high-risk agent rated low. | A small sample, not production accuracy. |
| What the test caught | An earlier version gave the right risk class for an invented reason. The instructions were corrected, and the reason is now stored so people can check it. | A right label isn't enough; spot-check the reasons. |
| Recommendation-first answers | On 18 Dec 2026, live in Teams, classify, duplicate review and reuse each led with a recommendation and a next step. | Single runs of each question. |
| Live runs | 4 of 4 agents took the expected route: two High agents went to the board (one rejected), a duplicate went to the board, and one Low agent was auto-approved with a receipt. | Shows the routes work; doesn't measure reliability. |
| Why a model at all | Spotting duplicates and reading risk from free-text descriptions needs judgment. The approval decision itself stays a fixed board rule. | No side-by-side comparison with rules alone. |
| Speed and cost | Single runs of an earlier discovery flow took about 6 to 11 seconds. | The current route wasn't timed. Cost per decision and throughput are unmeasured; one approval holds the flow's only concurrency slot for up to 30 minutes. |

Before real use, add a larger test set that includes deliberate attempts to
mislead the Advisor.

## What is in the repo

```text
pattern/                           tool-neutral templates: intake, risk, board rules, roles
docs/                              architecture diagram, screenshots, Defender setup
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
  importing and using it. The flows use the Dataverse, Approvals and Copilot
  Studio connectors.
- **Why Dataverse holds Workbench cases.** Each case, decision and receipt is
  a related record, not a loose file. Dataverse security roles control who
  can see and change them, and Dataverse auditing records each change. Power
  Apps, Power Automate and Copilot Studio connect to it natively, so there is
  no extra database or service to run, and the data stays inside your
  tenant. **Licensing:** the Workbench is a custom app on full Dataverse, so
  each Workbench user needs a **Power Apps Premium** (per user) license, or
  the environment needs a **pay-as-you-go plan** that bills per active user
  per app through Azure. The limited Dataverse rights that come with
  Microsoft 365 do not cover custom apps like this one. See
  [Licensing overview for Microsoft Power Platform](https://learn.microsoft.com/power-platform/admin/pricing-billing-skus)
  and [Pay-as-you-go meters](https://learn.microsoft.com/power-platform/admin/pay-as-you-go-meters).
- A **Microsoft Agent 365** licence in the tenant. Microsoft requires it for
  the catalog API that the Registry connector reads.
- Microsoft Defender (for its advanced hunting `AgentsInfo` table) and
  Microsoft Purview Audit, for the extra risk signals the Advisor reads. See
  [Defender setup](#defender-setup-security-for-ai).
- Three Entra app registrations with admin consent. See
  [Permissions](#permissions-for-the-registry-defender-and-purview-connectors).
- PowerShell 7.2 or later on Windows, macOS or Linux. Nothing runs on
  `localhost`; all sign-in happens in the Microsoft cloud portals.

## Permissions for the Registry, Defender and Purview connectors

The Advisor reads three Microsoft Graph APIs through three custom connectors.
Each connector signs in through its **own** Entra app registration, which holds
exactly one **delegated**, read-only permission. Delegated means the connector
reads *as the person who signed in to the connection*, so that person also
needs an admin role that can see the data. The agent never gets more access
than that person has.

| Connector | What it reads (Microsoft Graph) | Permission on its app registration (delegated) | The signed-in person also needs |
| --- | --- | --- | --- |
| **Agent Registry Read** | Agent 365 catalog: [`GET /v1.0/copilot/admin/catalog/packages`](https://learn.microsoft.com/microsoft-365/copilot/extensibility/api/admin-settings/package/copilotpackages-list) | `CopilotPackages.Read.All` | An admin role that can view agents in the Microsoft 365 admin center, and an Agent 365 licence in the tenant |
| **Agent Defender Read** | Defender advanced hunting: [`POST /v1.0/security/runHuntingQuery`](https://learn.microsoft.com/graph/api/security-security-runhuntingquery) ([`AgentsInfo`](https://learn.microsoft.com/defender-xdr/advanced-hunting-agentsinfo-table) table) | `ThreatHunting.Read.All` | Access to advanced hunting in Microsoft Defender, for example the Security Reader role |
| **Agent Purview Read** | Purview audit search: [`/v1.0/security/auditLog/queries`](https://learn.microsoft.com/graph/api/security-auditcoreroot-post-auditlogqueries) | `AuditLogsQuery.Read.All` | Permission to search the audit log in Microsoft Purview, for example the Audit Reader role |

Global Administrator covers all three, but for real use give the connection
owner only the roles in the last column.

**Who can set this up:** creating app registrations needs Application
Administrator (or Cloud Application Administrator). Granting admin consent for
these Graph permissions needs Privileged Role Administrator or Global
Administrator.

**Steps for each connector** (do the app registration before you build; finish
the connector after import):

1. In the [Entra admin center](https://entra.microsoft.com) go to **App
   registrations > New registration**. Name it after the connector (for example
   *Agent Registry Read*). Choose **Accounts in this organizational
   directory only**.
2. Open **API permissions > Add a permission > Microsoft Graph > Delegated
   permissions**, and add the one permission from the table. Remove any others.
3. Select **Grant admin consent** for your tenant.
4. Copy the **Application (client) ID** into `config\environment.json`
   (`REGISTRY_CONNECTOR_APP_CLIENT_ID`, `DEFENDER_CONNECTOR_APP_CLIENT_ID` or
   `PURVIEW_CONNECTOR_APP_CLIENT_ID`).
5. Under **Certificates & secrets**, create a client secret. Paste it straight
   into the connector (step 6) and do not save it anywhere else. The kit never
   stores secrets.
6. *After import:* in Power Apps open **Custom connectors >** the connector >
   **Security**. Check the client ID, paste the secret and select **Update
   connector**.
7. Copy the **Redirect URL** shown on that page. Back in the app registration,
   add it under **Authentication > Add a platform > Web > Redirect URIs**.
8. Create the connection by signing in as the person who will own it (the
   person with the roles above). Then pick that connection for the matching
   connection reference in the solution.

## Deploy it

**At a glance:** register three apps (above), fill in your values, build the
zips, import them, then finish the [manual steps](#after-import-manual-steps).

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

4. **Import, in this order:** the **Agent Governance Workbench** solution
   (`CapstoneDiscoveryReviewProof`) first, then the **Agent Governance
   Advisor** solution (`CapstoneCatalogCurator`). Either:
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
2. **Custom connectors.** Finish steps 6 to 8 of
   [Permissions](#permissions-for-the-registry-defender-and-purview-connectors)
   for each connector, and check its host is `graph.microsoft.com`.
3. **Standing policy row.** The Workbench needs one active row in the
   *Standing Policy Revision* table. Create it in the table, then put its row ID
   in the `cap_KitStandingPolicyRevisionId` environment variable.
4. **Turn on the flows.** Turn on the *Native Review* and *Registry Lookup*
   flows.
5. **Security roles.** Give the reviewer the Workbench roles. See
   [roles and responsibilities](pattern/roles-and-responsibilities.md) for
   how to split them between people.
6. **Publish the Advisor.** In Copilot Studio, open *Agent Governance
   Advisor*, check authentication, select **Publish**, and add it to Teams if
   you want.
7. **Share the Workbench** app with reviewers, or add it as a Teams tab.
8. **Purview (optional).** Run the pilot-site script in [`purview/`](purview/),
   then create the sensitivity label and label policy in the Microsoft Purview
   portal.
9. **Lifecycle.** Set
   [Microsoft Entra lifecycle policies](https://learn.microsoft.com/entra/id-governance/agent-lifecycle-policies)
   and use the
   [Agent 365 admin actions](https://learn.microsoft.com/microsoft-agent-365/admin/manage-copilot-agents-integrated-apps)
   for block, reassign and delete.

## Defender setup (Security for AI)

The Advisor reads Defender's AI agent inventory (the `AgentsInfo` advanced
hunting table, in preview). In the
[Defender portal](https://security.microsoft.com), under **Settings >
Security for AI**, check that agent discovery is on and the Microsoft 365 app
connector is connected. Real-time protection is recommended for production,
in audit mode first. The kit doesn't need it: Defender protects agents while
they run; the kit governs whether an agent should exist and who is
accountable for it.

Step-by-step settings, and an **optional** detection rule that alerts the
board's Teams channel about new or risky agents, are in
[docs/defender-setup.md](docs/defender-setup.md).

## Known limits

- Built and tested end to end in a working Microsoft 365 tenant. The
  published zips are rebuilt from that build with tenant-specific values
  removed, so import them into a sandbox environment first.
- The kit was built and tested with one account in every role. Split the
  maker, reviewer and admin roles across people before any real use.
- The Advisor was tested on a small set of cases (8 prepared, 4 live) and not
  against deliberate attempts to mislead it. Cost per decision, throughput and
  the current route's speed are unmeasured. See
  [How the Advisor was tested](#how-the-advisor-was-tested).
- Defender's `AgentsInfo` table is in preview, and its column names may
  change.
- Display names are plain, but some internal names still start with
  "Capstone" (solution unique names such as `CapstoneDiscoveryReviewProof`,
  connector IDs, and the five security roles). They are left unchanged
  because other parts depend on them. See [solution/README.md](solution/README.md).

## References

Microsoft Learn pages for the services the kit uses, and the state rules it
helps with:

- [Manage agents in the Microsoft 365 admin center](https://learn.microsoft.com/microsoft-agent-365/admin/manage-copilot-agents-integrated-apps)
- [List Copilot packages (Agent 365 catalog API)](https://learn.microsoft.com/microsoft-365/copilot/extensibility/api/admin-settings/package/copilotpackages-list)
- [Microsoft Entra Agent ID](https://learn.microsoft.com/entra/agent-id/)
  and [agent lifecycle policies](https://learn.microsoft.com/entra/id-governance/agent-lifecycle-policies)
- [AgentsInfo table in Defender advanced hunting](https://learn.microsoft.com/defender-xdr/advanced-hunting-agentsinfo-table)
- [Run a hunting query with Microsoft Graph](https://learn.microsoft.com/graph/api/security-security-runhuntingquery)
- [Enable security for AI agents in Defender](https://learn.microsoft.com/defender-xdr/security-for-ai/get-started-defender-security-for-ai)
  and [real-time protection](https://learn.microsoft.com/defender-xdr/security-for-ai/ai-agent-real-time-protection)
- [Create custom detection rules in Defender](https://learn.microsoft.com/defender-xdr/custom-detection-rules)
- [Get Defender incident notifications by email](https://learn.microsoft.com/defender-xdr/m365d-notifications-incidents)
- [Create an audit log query with Microsoft Graph](https://learn.microsoft.com/graph/api/security-auditcoreroot-post-auditlogqueries)
- [Get started with Power Automate approvals](https://learn.microsoft.com/power-automate/get-started-approvals)
- [Publish a Copilot Studio agent](https://learn.microsoft.com/microsoft-copilot-studio/publication-fundamentals-publish-channels)
- [Power Platform CLI](https://learn.microsoft.com/power-platform/developer/cli/introduction)
- [Colorado SB26-189, Automated Decision-Making Technology](https://leg.colorado.gov/bills/sb26-189)
- [California CPPA: ADMT and risk-assessment regulations approved](https://cppa.ca.gov/announcements/2025/20250923.html)
- [Colorado SB26-189 enacted text (Chapter 131)](https://leg.colorado.gov/laws/session-laws/SB26-189/131/download)
- [Colorado attorney general: adopted ADMT rules and enforcement letter](https://coag.gov/app/uploads/2026/12/2026.12.11-ADMT-Chatbot-Cover-Letter_.pdf)
- [California CCPA regulations text, sections 7150-7157 (risk assessments)](https://cppa.ca.gov/regulations/pdf/ccpa_updates_cyber_risk_admt_appr_text.pdf)
- [Manage Dataverse auditing (event log retention)](https://learn.microsoft.com/power-platform/admin/manage-dataverse-auditing)
- [Microsoft Purview audit log retention policies](https://learn.microsoft.com/purview/audit-log-retention-policies)

## Licence

[MIT](LICENSE)
