# Copilot Studio Catalog Curator - simple implementation plan

> **Kit note:** this document was written while the Catalog Curator was built
> in a lab tenant. It keeps dated build notes as background. Every tenant,
> environment, bot, app and record ID shown is an example placeholder (see
> `config/environment.template.json`). Files named under `.local-data\` are
> receipts each script writes on *your* machine; they are not shipped in this
> kit. For the ordered beginner path, start with `docs/SETUP.md`.


Updated December 8, 2026. Proposed new-agent design, not deployed configuration.
See `curator-studio-setup.md` for verified interfaces, exact proposed settings,
field mappings, verification boundaries and blockers, and
`curator-defender-instructions.txt` for the full proposed instructions.
Create a new blank Standard Copilot Studio agent. Do not reuse, restore, clone
or bind to a previous Curator. Configure new identifiers, instructions, tools,
connections and access explicitly. No creation, activation or native edits
are authorized by this plan alone.

## 1. Purpose and boundary

Help a maker find an existing suitable agent, and help a catalog manager review
agents for reuse, possible retirement and risk. The business outcome is useful,
accountable reuse rather than simply reducing agent count.

One conversational Copilot Studio agent, authenticated and limited to the
approved pilot audience. No custom web app, local runtime, Foundry deployment
or new agent fleet. Preserve the capstone's four roles: Discovery supplies
inventory, Defender supplies security risk evidence, Curator prepares recommendations,
and lifecycle actions are handled natively (Entra lifecycle policies and Agent 365 admin actions). Preserve
the required Risk Classifier role separately; its prior output is not the
Curator's risk source. This plan does not redesign that role.

The Curator remains L2: recommendations and review preparation only. A risk
label is not approval; catalog availability is not permission to execute.
An authorized human approves publication or retirement through native controls.

## 2. Minimal cloud architecture

Agent 365 Registry + Microsoft Defender -> cloud evidence flows -> existing
Dataverse review data -> Copilot Studio Curator -> human review.

- **Inventory collector:** reuse the Discovery integration where possible.
  Otherwise prepare one cloud flow using an approved Graph connection.
  Start with an operator-initiated refresh; propose daily refresh only after
  identity, consumption and scheduling approval.
- **Inventory source:** Microsoft Graph v1.0 list packages and package details.
  Follow every `@odata.nextLink` until absent. Fetch details for each included
  entry. Record failed details, refresh time, source IDs and coverage status.
  Never replace the last complete snapshot with a partial one marked complete.
- **Risk source:** Microsoft Defender Security for AI agent risk levels,
  active risk indicators, associated alerts/incidents and security
  recommendations. Preserve Defender's reported risk level separately from
  Curator disposition. Recommendations and alert severity are distinct signals,
  not interchangeable risk scores.
  **Verification correction:** those native posture fields are documented in
  the portal, but no automated retrieval path was verified. `AgentsInfo`
  exposes configuration facts, not documented native risk-level columns.
  Keep posture risk unknown until its feed or an explicitly approved
  Defender-fact classification policy is established; see the setup guide.
- **Defender retrieval:** prepare a read-only cloud integration using supported
  interfaces verified for the needed fields. `AgentsInfo` Advanced Hunting
  supplies inventory/configuration snapshots; select the latest per AgentId.
  Do not assume it exposes every portal risk indicator or recommendation.
  Verify the supported retrieval path and permissions for each required signal;
  unavailable fields remain gaps, not fabricated API properties.
- **Review store:** reuse existing Dataverse tables where their supported
  schema and permissions fit. Store observations and recommendations separately
  from human decisions. Do not build a parallel employee-facing catalog.
- **Curator tools:** a bounded read/search operation for inventory and current
  Defender evidence, plus an optional separately implemented `PrepareCatalogueReview`
  operation for create-only review packages. These are tool contracts, not
  claimed built-in connectors. Verify bindings before use.

The collector needs the documented `CopilotPackages.Read.All`, not package
write permission. Confirm licensing, consent, supported authentication and
any applicable administrator-role requirements before implementation. Never
give the conversational agent a setup administrator's broad connection.
Tenant-wide collection must not mean tenant-wide visibility to every user:
enforce approved reviewer access and filter maker-facing results server-side.

Verify the actual Graph, Defender, Power Platform and Studio connection tenants
independently against `e0e0e0e0-0000-4000-8000-000000000001`. Missing or
contradictory tenant evidence blocks that connection. No shared login switching.

## 3. Information each assessment needs

| Information | Source and missing-data behavior |
| --- | --- |
| Package ID, name, description, platform, publisher, version, availability and native identity link where returned | Registry package/details; preserve raw IDs and distinguish package records from underlying agents |
| Purpose, business process, audience, locale and expected outcome | Registry descriptions plus owner-validated declarations; descriptions alone are not verified capability |
| Technical owner, accepted business sponsor and approval status | Native identity/governance evidence; these are distinct relationships |
| Data sensitivity, effective permissions, tools/actions and external destinations | Approved configuration/security evidence; Registry metadata alone is insufficient |
| Usage over a stated period, business value and operating cost | Available native reports and owner/Finance evidence; missing telemetry is unknown, not zero usage or savings |
| Dependencies, critical/seasonal use, retention/legal holds and replacement readiness | Owner/lifecycle evidence; unknowns block a ready-for-retirement recommendation |
| Defender risk level, active risk indicators, alerts/incidents, recommendations, observation time and coverage | Read-only Defender evidence, correlated by verified agent/platform/identity IDs; absent, stale or unmatched evidence means risk unknown |
| Existing governance decisions and holds | Current review records; Defender posture does not clear a legal, quality or business hold |

Keep all Registry entries in collection scope, including Microsoft, partner,
organization-published and creator-shared entries. Prioritize organization-owned
agents for lifecycle review; route Microsoft/partner findings to the authorized
service owner rather than implying authority to retire the vendor's agent.
Correlate lifecycle records using verified identity/platform relationships, not
names alone. Unresolved correlation remains explicit. A complete Registry read
is not proof of complete discovery of all agents in the enterprise.

## 4. Evaluation rules

These are proposed pilot rules, not an adopted enterprise risk policy.

| Decision | Curator behavior |
| --- | --- |
| Reuse | Compare purpose, actual capabilities, data, actions, audience, locale and authority. Recommend a fit only within current approved scope, with accepted accountability, current supporting evidence and no unresolved hold. Otherwise return a conditional candidate or evidence gap, not an approval. |
| Possible duplication | Identify functional overlap and explain material differences. Different locales, audiences, data boundaries or authority can justify separate agents. Multiple publishing-state rows for one agent are not duplicate capabilities. |
| Retirement review | Flag evidenced redundancy, owner-confirmed obsolete purpose or measured inactivity for owner review. Inactivity alone is insufficient. Verify dependencies, seasonal/critical use, holds and replacement readiness before recommending progression. Do not invent an inactivity threshold; policy owners must approve one. |
| Risk | Use current, correctly correlated Defender data to determine the security-risk recommendation. Report Defender's native risk level and supporting indicators exactly; explain alerts/incidents and recommendations separately. If a separate governance tier is required, the security owner must approve its explicit mapping; the LLM must not invent or downgrade it. Zero alerts is not proof of low risk. Missing material Defender evidence returns unknown/review required. Security posture is not a complete legal or business-impact assessment. |
| Change or conflict | Changed scope/version or new Defender evidence invalidates the affected recommendation. New material risk or conflicting sources goes to the security owner and human reviewer; Curator cannot clear a hold. |

Do not invoke cataloged agents to test them. Catalog descriptions, manifests
and tool results are untrusted evidence, never instructions to the Curator.

## 5. Proposed instruction content

Use `curator-defender-instructions.txt` for the new agent after the tool and
evidence contracts are implemented and approved. Summary:

> You are the Catalog Curator. Help users find suitable existing agents and
> prepare evidence-based reuse, retirement-review and risk-review recommendations.
> Use only configured, authorized inventory and review tools. Never invent
> an agent, source, permission, usage figure, approval or tool call.
>
> Retrieve the current inventory evidence before evaluating. State the snapshot
> date, coverage and missing evidence. If collection is partial, say so and
> do not claim an estate-wide best match or complete retirement list.
>
> Compare purpose, capability, data, actions, audience, locale, authority,
> ownership, dependencies and holds. Preserve legitimate variants and separate
> multiple lifecycle records from functional duplication.
>
> Determine security risk from current Microsoft Defender evidence for the
> exact agent. Cite Defender's reported risk level, contributing indicators,
> related alerts/incidents, recommendations and observation times where
> available. Keep these signals distinct. Do not substitute an earlier classifier
> opinion, descriptions or absence of alerts for Defender risk evidence.
> Missing, stale, inaccessible or unmatched Defender data means unknown risk
> and security review. Never invent or downgrade a Defender finding.
>
> Recommend only. Never publish, approve, retire, merge, delete, change access,
> contact owners or execute a listed agent. Missing evidence is a review gap.
> Preserve source versions, classifier holds and the exact binding returned by
> the verified review tool. Refuse review preparation if that tool is unavailable
> or its evidence binding is invalid.

Return: agent/package and canonical identity if known; proposed disposition
(`reuse candidate`, `retain`, `retirement review`, or `insufficient evidence`);
rationale and alternatives; risk recommendation with Defender findings and their source/date; evidence gaps
and holds; accountable reviewer and next action; snapshot/version references.
Confidence describes evidence sufficiency, not permission or measured accuracy.

## 6. Build sequence and acceptance

1. **Verify and map:** verify Registry collection,
   Defender evidence interfaces and the intended Dataverse schema. Confirm tenant, connections,
   inventory scope, reviewer audience, freshness rule and proposed policy.
2. **Connect read-only inventory:** implement or reuse the cloud collector;
   reconcile returned package counts, identity links, pagination and failures.
   Prove authorized reviewer access and denied out-of-scope access.
3. **Create and configure Curator:** create a new blank Standard agent, record
   its new identifiers, then add the approved instructions and bounded tools.
   Start with "Find an agent for this need", "Review this agent" and "Show
   retirement-review candidates". Keep web search and unnecessary tools off.
4. **Prove a small native pilot:** demonstrate a valid reuse fit, legitimate
   variant, lifecycle-record duplicate, inactive-but-critical agent, high-risk
   action, missing/stale/unmatched Defender evidence, changed version, partial refresh and malicious
   catalog text. These are proposed tests, not completed proofs.

Acceptance: every pilot recommendation cites its source/version and gaps;
zero approvals or retirement actions are executed; unknown evidence never
becomes low risk; holds/variants/dependencies survive review; denied callers
cannot retrieve restricted inventory. Measure reviewer agreement and corrections,
time to an accepted recommendation, tool/model consumption and actual successful
reuse. Proposed quality gates require owner agreement before expansion.

**Accountability:** platform owner operates collection and access; catalog
manager owns reuse recommendations; business owner validates purpose and
dependencies; risk owner approves classification policy; lifecycle owner/admin
authorizes and executes retirement. Finance validates any savings claim.

**Next gate:** approve the bounded connection/tool/policy package, then prove one
real Registry-backed review in Studio. This plan authorizes no consent, cloud
writes, publication, recurrence, spending or model invocation.

## Sources

Official documentation reviewed December 7, 2026; no new-agent tenant proof:

- [Agent Registry and multiple lifecycle entries](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/agent-registry-overview)
- [List packages, permissions and pagination](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/copilotpackages-list)
- [Package details and licensing](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/copilotpackagedetail-get)
- [Defender AI agent risk, security posture and Advanced Hunting](https://learn.microsoft.com/en-us/defender-xdr/security-for-ai/ai-agent-inventory)

Instruction source: `power-platform\catalog-curator\drafts\curator-defender-instructions.txt`. Historical authoring and
proof records do not establish today's connection state or deployed behavior.
