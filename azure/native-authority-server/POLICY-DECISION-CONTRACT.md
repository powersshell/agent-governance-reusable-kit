# Local risk-tiered authority decision groundwork

> **Kit note:** this contract was written while the pattern was being built
> and tested in a lab tenant, so it keeps dated design decisions and
> observations as background. All tenant, environment and record IDs in it are
> example placeholders (see `config/environment.template.json`). Treat dated
> results as history, not as proof for your tenant.


November 17, 2026. Implements the unambiguous local portion of RD-05/06 and
executive story SC-03/04, SB-03. **The two-record model was adopted November
18 for local code preparation only. No standing rule, native implementation
or approval to enable a route is implied.**

**November 18 owner nomination:** the user explicitly nominated the existing
independent human governance-board persona as the demo's standing-policy
owner, separately from the scope submitter and sponsor. Private nomination
and existing identity-binding evidence are in session
(private evidence file, not included). This resolves the
persona choice only. It is not approval of the standing rule, the nominee's
native acceptance, a policy-role grant, authoritative-record adoption,
secure trust configuration or activation. The existing Board Recorder role
does not acquire policy privileges by nomination.

## November 23 existing runtime identity inspection, not selection

The separately approved read-only pass completed at 14:03:37Z, using fresh
Dataverse context, actual by-privilege Global user visibility and an
independently checked Graph token. The historical producer's application/
object IDs match the enabled Microsoft Flow CDS Integration Service
principal. Its Dataverse account has 1,749 distinct privileges, including
Global Create/Read/Write/Delete on all three approval tables, but no selected
Read/Create/Write privileges on the five authority tables. This mapping is
not publisher attestation, authenticated app execution or row-integrity proof.

The one governance-labelled Dataverse application candidate has 12 distinct
privileges and none of the selected Approvals/authority-table rights. Its
application ID returned no local Graph principal. It is not nominated for
reuse. Five Capstone-prefixed agent identities are visible in Graph; exact
application/object-ID matching found no enabled or disabled Dataverse user
bindings. Do not infer inability to use other connections, complete ownership
inventory, or permission to provision/repurpose these agents.

`native-application-readiness-20261123-assessment.json` binds the bounded
captures and their limitations. Neither the platform producer nor an agent
identity becomes `Control` merely because it already exists. A dedicated
backend application identity is a proposed design choice only, not a fifth
agent, new hosted service, permission grant or selected secure configuration.
No native writes, credentials, grants or deployment followed this inspection.

## November 23 bounded participant/record integrity and producer candidate

The user separately approved an existing-record/participant read-only check.
Fresh actual context at 15:19:21Z and four actual by-ID Global Read checks
preceded completion at 15:19:43Z: 33 selected GETs, no content/comments,
new request, flow invocation, grant or native write.

The existing flow maker and independent reviewer have Basic Read, but none
of the selected Create/Write/Delete/Assign/Share/Append/AppendTo privileges
on the three Approvals tables. The nominated scope maker has none of their
table privileges. None has the inspected impersonation or import creator/
timestamp-override privilege. Actual access flags for the exact three
historical rows contain only Read/None. All three creator/modifier IDs are
the mapped Flow service, CreatedOnBehalfBy is null, and selected identity/
version metadata is stable across the check. Header ownership is the existing
flow maker; request/response ownership is the nominated reviewer. Do not
mistake the human owner for the service creator.

This is a current, selected-account/record configuration result, not an
actual write denial, immutable ledger, exhaustive actor/admin inventory,
atomic capture or audit of every delegated/connector/service path. The
producer itself has broad managed-table rights. Platform administrators,
configuration control and unexamined paths remain explicit trust boundaries.
Protected original expected-packet/approval-ID provenance is still required.

The internal `ReadNative` candidate now requires an explicit producer
`Principal`, separate from control and reviewer, with nonempty user/object/
application IDs. It validates the enabled native application mapping and
business unit, then requires `createdby` and `modifiedby` on all three
records to match that producer and no `createdonbehalfby` or
`modifiedonbehalfby`, in both read
passes. Immutable evidence retains the producer IDs, not names or comments.
No actual producer GUID is hardcoded into source; only future protected,
reviewed server configuration may supply it, never action-caller JSON or a
first-match display name. No privilege is granted to the producer by pinning it.

Twenty focused fixtures cover foreign/missing/team creator, foreign
modifier, delegated creation/modification and unresolved/disabled/nonapplication/
control producer bindings. **This source passed all 331/331 cases on approved
Windows CI**, including all 20 denials and the unchanged Framework artifact
guard. completed November 23 16:38:24Z. `native-origin-ci-20261123-outcome.json`
binds exact source, TRX and runner. The earlier 311-case result belongs to
the preceding visibility source; the integrity assessment remains the
bounded native observation and earlier unverified-source snapshot. No native
recording, full-role/configuration expansion or trust-protocol adoption is
implemented by these checks.

**Source-review correction after the 17-case candidate:** the first producer
candidate checked delegated creation only. Microsoft's three table references
also expose `modifiedonbehalfby` as the delegate who modified a record.
The reader now selects and rejects that field on header, request and response,
with three corresponding denial cases. The earlier native inspection did not
capture this field; do not extend its no-delegated-creator finding to delegated
modification. The original assessment/handoff remains a historical snapshot;
the later explicitly approved publication and 331-case CI run supersede its
uncompiled/untested/unpublished status, not its native evidence limitations.

### Protected original packet and approval-ID handoff candidate

Source-only protocol preparation; **not adopted or implemented**. This keeps
the two proposed immutable record types and uses the existing per-source
authority head for one bounded pending review, rather than adding a third
review-ledger table. It needs a reviewed versioned head schema/guard
extension; no existing column or action is assumed to implement it.

| Phase | Server-owned evidence and boundary |
| --- | --- |
| Prepare | Under the existing head CAS, validate actual authorized requester, complete current scope/sponsor/source/holds, current predecessor and server UTC. Mint the review request ID server-side and construct the exact `PolicyReviewPacket` from trusted inputs. Persist its canonical representation/digest, request ID, deadline and unbound approval-ID state on that source head. An action caller cannot provide the authoritative packet, manifest or reviewer. |
| Create review | Outside the Dataverse transaction, use the existing Microsoft Approvals experience to send exactly that packet to the nominated owner. No connector call/wait inside the synchronous lock, no backend direct Create/Write of managed Approvals rows, no new review invocation authorized by this design. |
| Bind once | A separately configured, authenticated orchestration principal supplies only identifiers. Reacquire the exact head, match its live pending request, resolve the saved packet server-side, verify the newly created native approval/request and exact producer/reviewer/content/window, then bind the original approval ID once. Do not accept a caller's workflow/run ID as proof of origin, silently borrow an existing human/control/evaluator identity, or replace a prior binding. The exact orchestration principal/contract is still an unresolved design input. |
| Record decision | Load the pending packet and bound approval ID exclusively from the head, not action JSON. Read and verify the completed native evidence using the explicit producer and Global-visibility checks. Under head CAS, revalidate pending/current source, predecessor, complete evidence/holds and expiry. Append the immutable revision with separate human/service attribution, advance current policy pointer/sequence and consume the pending binding in the same ambient transaction. Any disagreement or fault aborts all writes and yields no success. |
| Cancel/expire | Invalidate only the pending review under the reviewed head protocol. This neither withdraws a standing rule, clears a hold nor cancels the Microsoft approval card. A late response cannot record a revision without its live pending binding. Managed-card cleanup and an actual policy withdrawal remain separate, attributable operations. |

Candidate new protected head storage is limited to the pending request ID,
canonical packet representation/digest, deadline and once-bound approval ID.
Pin schema types/limits and the exact serializer only after the actual
metadata/connector constraints are reviewed; use no more than the reader's
existing 32,768-character Details bound and never embed raw source/file/
personal-review content. No final field names/IDs or native write payload
are generated here. Retain the immutable revision's request/approval/digest
and native uniqueness requirements when consuming pending state; clearing a
head is not a replay-acceptance mechanism.

For the bind-before-decision variant, bind only while the approval is open
and no response is present under complete visibility. A response racing
ahead of binding fails closed; do not invent a backdated binding or silently
issue another request. Supported status/schema, actual connector timing and
the user-visible recovery must be verified before adopting that variant.
No new human request/test allowance is supplied by this preparation.

Prepare, bind, cancel and consume need distinct reviewed operation/step
bindings with exact field-limited internal head markers, not direct app
Write, caller-controlled flags or a blanket guard exemption. Do not mix the
legacy seven-right and expanded configurations across participants. The
backend remains a recorder, not the policy owner; only a new exact Approve
on an explicit withdrawal packet can withdraw a rule.

Required native cases include a substituted packet/approval, duplicate bind,
completed-before-bind/late response, requester/producer/reviewer mismatch,
head/source/hold/predecessor change, concurrent recording, duplicate request,
partial failure and rollback. This proposed handoff is not an implemented
provider or acceptance proof. Current missing source-specific head/business
prerequisites remain blocking; never seed/refresh them as setup fallback.

## November 23 dedicated backend identity preparation

The user selected **Prepare a dedicated backend identity (Recommended)**.
This authorizes local design/preparation, not application creation, credentials,
permissions, schema adoption or deployment. Proposed display label:
**Capstone Authority Backend**. This is a technical recording/execution
identity in the existing Entra/Dataverse services, not another governance
agent, autonomous reviewer, new Azure resource or hosted service.

### Identity and execution boundary

Prepare one single-tenant Entra application (`AzureADMyOrg`), its tenant
service principal and one application user in this existing sandbox,
business unit `e0e0e0e0-0000-4000-8000-000000000007`. All new object,
application, systemuser and role IDs remain unassigned until a separately
approved native operation and read-back. Bind actual enabled status, app ID,
directory object ID, organization and business unit, not the display name.
Platform owner is accountable for technical configuration and revocation;
Jamie remains the independent policy decision owner.

The candidate uses the existing in-platform plug-in execution model with an
explicit nonempty `CreateOrganizationService(controlUserId)`. Never pass
null/SYSTEM, use the setup user as fallback or impersonate Jamie to record a
service write. No external login, client secret, certificate, redirect URI,
public-client flow, Graph permission, directory role, Azure RBAC assignment
or new compute resource is proposed. Actual application-user eligibility,
licensing/platform prerequisites and SDK execution must still be proved;
the public support for plug-in impersonation is not native execution proof.
If another credential or privilege becomes necessary, stop for review.

Microsoft documents unlicensed application users and one application user
per registered application per environment. It also says application users
do not need membership of the environment security group; do not add this
identity to the human participant group as an assumed prerequisite.
This does not bypass application-user provisioning, data permissions,
commercial service entitlements or the project's tenant checks.

### Explicit candidate rights, not a deployment-ready minimum

The known-surface combined candidate is **14 distinct privilege definitions**:
the existing seven control rights, four rights for the two proposed immutable
record types, and three approval-evidence reads. This is not a claim that the
complete runtime can operate with 14 rights. Complete source/dependency/file/
hold provider access and privilege-introspection prerequisites remain
unresolved; do not guess them or add administrator/template roles.

| Surface | Proposed operations and depth | Bound justification |
| --- | --- | --- |
| `systemuser` | Read, Local | Validate the configured backend and nominated human in the configured business unit; existing `prvReadUser` contract |
| `cap_governanceobservation` | Read, Local | Read configured current observation; not permission to refresh it |
| `cap_businessscopeversion` | Read, Local | Verify recorded source-specific business scope |
| `cap_sponsorattestation` | Read, Local | Verify accepted source-specific sponsorship |
| `cap_boarddecision` | Read, Local | Preserve/inspect independent board authority |
| `cap_authorityhead` | Read and Write, Basic | Own pre-seeded head, guarded field-limited CAS; no Create |
| `cap_standingpolicyrevision` | Create and Read, Basic | Own immutable revision, guarded backend creation only; table/privilege IDs do not yet exist |
| `cap_policyevaluationreceipt` | Create and Read, Basic | Own immutable receipt, guarded backend creation only; table/privilege IDs do not yet exist |
| `msdyn_flow_approval` | Read, Global | Complete visibility for the original approval, including records owned by other users |
| `msdyn_flow_approvalrequest` | Read, Global | Detect additional linked requests without an owner-filtered or security-trimmed count |
| `msdyn_flow_approvalresponse` | Read, Global | Detect additional linked responses without hiding another owner's row |

**Separate access decision required:** Global here means all records of those
three tables in this Dataverse sandbox, not merely the nominated policy
packet and not other environments. The application code selects only its
bound approval, but that is not a platform-enforced row-access restriction.
The three Global reads are the straightforward completeness candidate,
not proof that no narrower design is possible. Basic/Local reads, ad hoc
sharing or filtered queries are not an equivalent substitute without a
proved complete-visibility and mutation protocol. Do not assign this access
before the user reviews that exposure. Another reviewed evidence-broker/
scoped-record design would require its own protocol and implementation;
do not add it silently.

No Create/Write/Delete/Assign/Share/Append/AppendTo on the managed Approvals
tables is proposed. No Write/Delete/Assign/Share/Append/AppendTo on either
immutable policy table is proposed. Do not give the app maker/sponsor/board
authority, the four agents these recording rights, or Jamie manual
policy-table Create. No unrequested human contact details are synthesized
for an application-user setup form.

### Versioned implementation and native gates

The present seven-right parser, validation and package **must continue to
reject an expanded account**. Merely assigning this candidate role would
break that contract, not enable policy adoption. Before any assignment,
prepare/review a distinct versioned full configuration and consistent
participant/recording/evaluation guards. Keep legacy seven-right behavior
intact and prohibit mixing seven-right and expanded profiles across steps
that share the same control identity. New rights must be exact per-ID
effective direct/team grants, expected depths/business unit and no extras,
not a permissive superset check.

Resolve protected expected-packet/approval-ID provenance and managed-row
mutation integrity separately: a new application and read-only Approvals
permissions do not make writable upstream records trustworthy. Resolve the
complete current source/hold provider and its rights before calling the
combined runtime minimum final. Bind real metadata IDs for all 14 known
rights, including the four unavailable future-table rights, only after
approved schema creation. No zero/random placeholder GUID is a valid ID.

The later exact native plan must identify app/SP/application-user/role
creation, intended target and setup actor, required setup-form inputs,
disabled registrations, complete guard/configuration installation, effective
rights reconciliation and cleanup/rollback. Do not assign extra grants
simply to make validation pass. A pre-created app with an unfinished
protocol is not useful native proof, so provisioning remains blocked.
Native acceptance must demonstrate intended reads/writes, denied managed-row
mutation and direct protected-record changes, correct human/service
attribution, head CAS/rollback and withdrawal while preserving other holds.
No native acceptance or case benefit follows from this preparation.

Public documentation checked November 23:
[Manage application users](https://learn.microsoft.com/en-us/power-platform/admin/manage-application-users)
and [Plug-in impersonation](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/impersonate-a-user).
These support the candidate mechanism, not this tenant's permissions or
runtime behavior. Private `backend-identity-preparation-20261123-01.json`
binds this local preparation and the existing observed-identity evidence.

### Accepted sandbox read design and locally blocked verification

The user subsequently selected **Accept sandbox-wide Approvals read in the
design (Recommended for this isolated lab)**. This resolves the design's
three-table read exposure only; the earlier preparation receipt preserves
the preceding pending-decision checkpoint. It does not authorize creation,
assignment, deployment or any use of those rights.

The internal native reader now uses published `RetrieveEntity` privilege
metadata for each exact Approvals table, requires exactly one nonempty
distinct Read privilege ID per table, and calls
`RetrieveUserPrivilegeByPrivilegeId` for the configured backend. Grants must
match that ID/business unit, have supported depths and include Global.
It repeats these checks after reading the evidence and rejects changed IDs,
missing/scoped/foreign grants and SDK failures without retry. Additional
focused fixture cases cover these denial paths.

This is a current-visibility gate, not the complete-role validator, an atomic
snapshot of concurrent permission changes, original packet/row-integrity
proof or evidence that the final runtime needs no more permissions. The
legacy seven-right parser and guards remain unchanged; no expanded account
has become valid for the deployed-candidate entry points. Native SDK metadata
and privilege-introspection support under the future exact identity remain
unproved and must fail closed if unavailable.

The Framework and test projects compile. Current test discovery is blocked
by Windows Application Control (`0x800711C7`); no current test pass is claimed.
The prior 298-case result belongs to earlier source. No code change intended
to evade that block, signing/unblock, policy change, alternate test path or
native operation was attempted. Private
`native-approval-visibility-local-20261123-01.json` binds the current sources,
compile correction and blocked result. The user subsequently clarified that
company policy prevents this execution on the current managed machine.
Do not retry compiled code locally or attempt a security workaround.
Use the existing verification wrapper only in a separately approved Windows
development/lab or CI environment after its tools, dependencies and result
capture are reconciled. None is selected or authorized; do not silently
transfer code, create hosted infrastructure/workflows or commit/push.
Source review and local document preparation do not establish execution.

**Subsequent approved CI outcome:** the user selected the existing
GitHub-hosted `windows-2025` workflow, approved the scoped native source
commit/push and then a one-file correction, each with its own explicitly
approved one-time repository-hook exception. Persistent `.githooks` and
company endpoint controls remain unchanged. No compiled tests were retried
locally. Run `45201253903` executed 311 cases: only the unchanged artifact
dependency guard failed because the array extension overload introduced
`System.Memory`. Explicit `Enumerable.SequenceEqual` avoids that reference
without changing dependencies or weakening the guard.

Commit `935f3934a8eb6ae6ce44c0322d6ac77b8e3aa153` passed all **311/311**
cases in approved run `45202521358`, completed November 23 15:13:24Z.
`native-authority-ci-20261123-outcome.json` binds both run results and source.
This supersedes the earlier current-candidate unverified status, not the
local execution restriction or native gates. CI retained TRX only; old local
build/package outputs are stale and must not be deployed. No native identity,
permissions, record, registration, flow or deployment changed.

## November 20 observed native readiness, not deployment authority

One separately approved read-only inspection completed at 18:19:00Z after
fresh actual CLI/Az/token/Dataverse/environment context checks and Global read
visibility verification for the six relevant metadata/registration privileges.
All five existing authority tables and seven Active keys are present; each
table reports auditing and optimistic concurrency enabled. These flags do not
prove audit delivery, effective evaluator rights or runtime enforcement.

No exact `Capstone.NativeAuthority` assembly or namespace types are registered.
Neither `cap_EvaluateReuse` nor `cap_EvaluatePolicyReuseV1` has a matching
SDK message, action workflow or Custom API. The proposed
`cap_standingpolicyrevision`, `cap_policyevaluationreceipt`,
`cap_currentpolicyid` and `cap_currentpolicysequence` are absent from the
returned schema under verified visibility. The existing board implementation
and additional local policy branch must not be described as deployed.

`botcomponent` metadata includes `content`, `data`, `dependencies`,
`componenttype`, parent lookups and `versionnumber`; metadata availability is
not a provider, complete current component graph, instruction digest or
all-applicable-holds proof. No source/business/audit payload, secure value,
grant, request, model invocation or native write was used.
Private `policy-integration-readiness-20261120-assessment.json` binds the
authorization, capture and inspection script. The inspection does not adopt
the native schema/protocol below, authorize deployment or clear any hold.

## November 20 delivery order and local response correlation

The user selected **Automatic approval first**. This changes implementation
order, not the fixed rule, nominated owner, required human-board path, holds,
native record/protocol adoption or deployment permissions.

`ApprovalResponseEvidence.Correlate` now prepares the Microsoft Approvals
correlation boundary locally. It requires the exact expected approval ID,
title and full Details digest; explicit Approve in both outcome and the sole
response; the expected responder object ID/fixed tenant; and ordered explicit
UTC request/response/completion times inside the supplied live validity window.
Cancelled/empty, rejected, mismatched, duplicate, stale and future evidence
fails closed. Personal name/email/comment/summary values are not retained in
the result or errors.

This helper returns correlated response evidence, not business authority,
`ReviewState.Clear`, a policy revision, a receipt or a runtime permission.
Its body and expectations must ultimately come from authenticated native reads
and authoritative packet bindings, never action-request JSON. It is not wired
to a native action or `IPolicyDecisionStore`. Synthetic receipt/readiness
packets remain non-authoritative even when their response matches perfectly.
The complete current source/component/hold provider and race-safe revalidation
are still required. No tenant operation follows from this local code.

## November 20 source-specific inspection, not qualifying evidence

The user separately approved reading the existing product agent's components
and related capstone evidence, retaining hashes/structural summaries rather
than raw content or personal review data. Fresh context and seven Global
table-read checks preceded the bounded inspection completed 18:42:08Z.
Fifteen direct-parent components were returned: type 9 count 13, type 14
count 1 and type 15 count 1. Fourteen `data` fields are populated; all
`content` and `dependencies` fields in this projection are null. A reader
that hashes only `content` would miss these actual data bytes. This does
not establish complete dependency/collection coverage or semantic profile.

The sole source observation is dated November 10, outside the existing
15-minute freshness cap, with review state `needs_business_evidence`.
There are no source-specific native scope, sponsor, board or head records
under verified visibility. This is not a no-holds finding or permission to
bootstrap as a substitute caller, refresh evidence under setup identity,
adopt policy or enable reuse. Private
`automatic-source-evidence-20261120-assessment.json` binds authorization,
capture and executed script; no native write occurred.

## November 20 business intent and attachment-aware local preparation

The user approved **Approve this narrow automatic-reuse rule (Recommended)**:
owned/sponsored reuse only for retrieving and citing already-approved public
or synthetic product facts for an internal brief; fresh complete evidence,
permitted identity/destination and no unresolved holds; no order changes,
external messages or people decisions. Private
`automatic-reuse-business-intent-20261120-01.json` preserves the intent.
This is not attributable native policy-owner acceptance, native protocol/
record adoption, permission changes, deployment or hold clearance.

The [Microsoft component reference](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/reference/entities/botcomponent)
labels observed type 14 as Bot File Attachment. The read-only projection did
not fetch `filedata` or file bytes. A null memo field therefore cannot prove
empty knowledge or complete source coverage.
Local `ComponentFileEvidence.Read` uses the documented
[SDK download messages](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/file-column-data#download-files)
to prepare attachment coverage: exact source/component/file binding, a
required future trusted-caller byte budget, binary SHA256 over exact-length
blocks, proper non-chunking storage handling and before/after component
rowversion/file-ID checks. No file names, continuation tokens or raw bytes
are retained. It performs no write or retry and is not wired into an action.
Native file metadata/downloads, supported execution under the eventual
transaction protocol, complete graph/holds and mutation prevention remain
unproved. There is no operative byte budget or production provider.
Source-bound `automatic-source-readers-local-20261120-01.json` records local
build/fixture results, not native evidence.

### November 23 provider proof procedure - prepared, not executed

Public documentation rechecked November 23 distinguishes three contracts:
[file downloads](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/file-column-data#download-files)
use initialization plus exact-length block reads; [synchronous database
transactions](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/scalable-customization-design/database-transactions)
participate according to the actual execution context; and
[batch-request guidance](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/best-practices/business-logic/avoid-batch-requests-plugin)
requires individual SDK requests, not nested `ExecuteTransaction` or batching
inside a synchronous plug-in. None of these references establishes that
this sandbox's actual file storage and all relevant source writers share the
authority-head serialization protocol. A successful external Web API download
does not close that gate.

The platform owner must approve the exact deployment, principals, synthetic
test source, budgets, mutations and recovery before this procedure runs.
It is not a new inspection allowance, deployment instruction or authorization
to modify the existing product source. Use the eventual reviewed authority
entry and versioned configuration; do not introduce a permanent diagnostic
service, widen permissions on a fault or fall back to setup/SYSTEM. Observe
the actual storage mode; do not change encryption/storage settings just to
exercise the alternate chunking fixture.

| Proof | Exact acceptance condition |
| --- | --- |
| PF-01 actual runtime | Bind the approved assembly hash/commit, registered step/action, organization, actual initiating/executing/control principals and effective rights. Verify synchronous mode and `IsInTransaction` from that execution, not just registration metadata. The legacy seven-right configuration must not accept the expanded candidate. |
| PF-02 bounded file read | Through the actual constrained SDK service, bind the exact source/component/file, observed chunking mode, before/after component versions, positive length within the reviewed byte budget and exact binary SHA256. Reject missing/extra/short blocks and faults; record total duration and lock duration against an explicitly reviewed runtime budget before enabling the route. Historical 655-byte Web API evidence is not a fresh SDK result or a budget. |
| PF-03 material invalidation | On the separately approved synthetic source, exercise each supported source/component/file mutation path, including a component change without a bot-row change. The change must serialize through the same head and invalidate the applicable evidence before another eligible result. Before/after read equality alone is insufficient; an unmediated writer leaves that source ineligible. |
| PF-04 complete holds and authority | Under verified complete query visibility, a newly applicable hold, unknown dependency, expired evidence or policy withdrawal must prevent a new eligible receipt. An empty partial query must not become `ReviewState.Clear`; no existing product-v4/classifier-quality hold is cleared for this test. |
| PF-05 atomic failure | Inject a separately approved synchronous failure after a proposed immutable-row create but before completion. After the failed request, use a fresh independent read to verify zero new revision/receipt and unchanged policy pointer, sequence and pending packet/binding values, with no success output. Do not require rollback to preserve database rowversion numbers or rely on telemetry written in the rolled-back transaction. |
| PF-06 replay and contention | For an identical request ID, verify one committed disposition at most, explicit denial for duplicates and no automatic retry after uncertain outcome. Race invalidation/withdrawal against evaluation and verify ordering at the shared head, not merely two sequential successes. These cases require their own approved write/failure scope. |

Retain only sanitized identifiers, versions, hashes, byte counts, timings,
dispositions and correlation IDs; no file bodies/names, continuation tokens,
approval comments or personal audit payloads. Any unresolved case keeps native
policy eligibility disabled. The implementation owner supplies the exact
source-bound evidence; the platform owner accepts the runtime and mutation
coverage. The independently nominated policy owner still decides the rule.
This procedure does not provide complete graph/hold semantics or implement
`IPolicyDecisionStore`; it makes their remaining acceptance gate measurable.

## November 20 selected adoption path - human decision, protected recording

The user selected **Use Microsoft Approvals for policy adoption (Recommended)**,
for design/local implementation only. This supersedes the November 19
direct-human-create candidate below; it does not approve native schema,
rights, workflow changes, another request or the standing policy itself.
Jamie remains the nominated accountable human. The existing Board Recorder
role is not expanded and manual policy-table creation is not required.

Local `PolicyReviewPacket` binds a policy-specific title/full Details packet
to the source/head, request, previous revision, new label/disposition,
complete source/component digests, exact fixed rule/runtime/destination,
reviewer and explicit UTC review/expiry dates. `PolicyAdoptionEvidence`
correlates an exact Approve response against that packet. A synthetic
readiness response cannot adopt it. The protected backend, not a requester,
must supply the authenticated response and authoritative expected packet.
Correlation alone does not authenticate either input or prove complete
source coverage.

`PrepareReviewedRevision` separates the enabled human owner/response time
from the enabled configured control application's actual recorder/time.
It rejects a human/evaluator recorder, rebound request/profile, expired
review and an unreviewed predecessor or one recorded after packet issuance.
Approval is effective at recording, not backdated to the response.
Withdrawal requires its own reviewed packet and a new append-only record;
it cannot be evaluated as an approved policy. Evaluation additionally binds
the current evidence to the reviewed source/component/profile digests and
preserves all independent hold checks. The older `PrepareRevision` helper
remains internal historical/local fixture preparation, not a native entry
or an alternative adoption route.

The Framework build and 274 complete local cases passed; these are synthetic
results, not native execution or writer/current-pointer/rollback proof.
Private `review-backed-policy-local-20261120-01.json` binds the decision,
code and full-suite result. No native store, protected completion handler,
complete graph/hold provider or policy trust configuration is implemented.
The exact native adoption entry and authenticated input-provenance contract
remain review gates before any deployment.

## November 20 actual attachment identity - bounded native evidence

The user separately approved a read-only linked-component/attachment inspection,
capped at 16 MiB in memory, retaining only hashes/structural summaries.
Fresh actual connection/tenant checks completed 19:45:13Z, with independent
Global Read visibility for bot/component/collection tables. The inspection
completed 19:45:21Z: 15 directly linked components; bounded parent/collection
traversal found no additional components and returned no collections through
the inspected relationship. Five recognized dialog references match inspected
component schemas. This is not exhaustive semantic/reference parsing.

The existing attachment's actual 655 binary bytes hash exactly to the existing
the reviewed product-information sample file (not included in this kit). Its component ETag, rowversion and
file ID remained stable across the download and agree with the captured
component version. Nine source/configuration GETs and two documented Web API
download-message POSTs made zero native writes. No raw file/content/name/
continuation token was retained. Private
`product-linked-file-evidence-20261120-assessment.json` binds authorization,
capture/script and local fixture comparison.

This closes binary identity for this one file at the observed time, not
complete knowledge/semantic/hold coverage, an atomic graph snapshot, native
SDK download inside a plug-in transaction, sponsorship or policy adoption.
The fixture explicitly limits fictional product facts and disclaims medical/
antibacterial claims; byte equality does not prove model behavior or approve
new claims. Existing holds and missing/stale business-authority prerequisites
are unchanged. Work is paused at the user's request; no additional invocation
or deployment is authorized.

## November 23 native-record reader preparation and actual stage correction

`NativeApprovalEvidence.Read` is an internal read-only SDK adapter.
It accepts a trusted expected approval ID/packet, verifies actual WhoAmI
organization/control-reader and enabled configured control/nominated human
rows, and selects only needed approval/request/response fields.
All linked assignments/responses are queried with TopCount 2, without
owner/stage filters that would mask surplus evidence. Missing, multiple or
paged results fail. It requires exact title/Details digest, Completed approval/
Committed response and explicit Approve, Basic request/type/response stage,
matching nominated request/response user ownership/indexes, no reassignment
and ordered explicit UTC instants. It reads the set twice and rejects changed
IDs/rowversions; it performs no write, retry, connector wait or personal-content
logging. `PolicyAdoptionEvidence.ReadNative` retains native record IDs/versions
separately from connector-body-only correlation.

The user separately approved one bounded check of the existing synthetic
approval. Fresh actual context and Global Read visibility for all three
tables preceded the November 23 13:55:38Z nine-GET result. Selected schema
is readable; the original single request/response, completed/committed
Approve, unchanged packet digest, nominated user mapping and no reassignment
match. **Observed correction:** the header's stage key differs from the Basic
request/response keys; only those two match. The adapter no longer assumes
cross-stage header equality or parses an invented stage-key format.
Evidence: `native-approval-reader-check-20261123-01.json`.
This Web API check used the verified setup reader, not the future constrained
control application or the SDK helper. The historical synthetic packet is
expired and explicitly cannot adopt a standing policy.

The final Framework build and 298 complete local cases passed; an intermediate
Application Control failure is retained separately, with no policy bypass.
`native-approval-reader-local-20261123-01.json` binds exact source/results.
SDK record reads and stable rowversions **do not authenticate the intent of
every writable managed row**, prove interactive human presence, exclude
administrative tampering or make the set atomic. These remain evidence
observations, not a protected recording entry. A future host must verify its
actual tenant, complete effective record visibility, authoritative
expected-packet/approval-ID binding and allowed mutation surface. Neither
caller-supplied JSON nor caller-selected expected values may establish those
facts. The current connector correlation helper remains local-only, not an
alternative native authority route.

Public Microsoft references document the selected fields, read operations,
and writable managed-row surfaces:
[Approval](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/reference/entities/msdyn_flow_approval),
[Request](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/reference/entities/msdyn_flow_approvalrequest),
[Response](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/reference/entities/msdyn_flow_approvalresponse).
The response's native CreatedBy was a service identity in the saved real
sample, not Jamie. This adapter does not mislabel it as human attribution.
No roles, metadata, native registrations, flow/request or holds changed.

## What executes locally

`AuthorityDecisionRules.Evaluate` is the shared decision interface. Its closed
identifier reference distinguishes `human_board` from `standing_policy`.
The existing `ReuseDecisionPlugin` now uses that interface for its unchanged
board path and returns explicit authority provenance. Existing schema-version-1
String JSON output adds `decision_basis`, `authority_record_id`,
`authority_row_version`, `authority_policy_revision`, `authority_evidence_hash`
and `evaluator_user_id`. These do not relabel historical board decisions.

The internal policy branch deterministically evaluates the fixed proposed
`internal-approved-product-facts-v1` rule. It requires:

- The same configured source-specific application evaluator, actual enabled
  user/object/application and business-unit checks as the board interface.
- Current immutable exact scope and real nominated-account sponsor acceptance,
  scope/evidence hashes and versions, current maker/sponsor identity, and
  agreement with the source head and observation under the existing freshness cap.
- Explicit separately supplied trust for one standing-policy authorization ID
  and revision, independently attributed human policy owner, approved current
  state and effective dates. Neither sponsor acceptance nor classifier advice
  supplies policy authority.
- A trusted current snapshot binding that approval to the exact scope/sponsor,
  head/observation versions, complete source/component manifest digests, and
  a strict hash-bound profile. It must include all outstanding holds/conflicts;
  only an explicitly clear review state qualifies.
- Exact internal retrieval/citation of approved public/synthetic non-personal
  product facts, approved wording, no people decisions, and the explicitly
  permitted current runtime identity and destination. Unknown, extra,
  duplicate, mistyped or expanded profile properties fail closed. No Boolean
  low-risk assertion, free-text classifier interpretation or policy-expression
  language exists.

The result records basis, authorization/version, revision, evaluator, combined
evidence hash and the earliest policy/source/component expiry. It is an observed
evaluation, not a persisted approval, bearer token, runtime permission or lease.
Re-evaluate after changes, including holds, rather than cache a successful result.
Same unchanged snapshot produces the same digest; evaluation writes no records
and cannot create duplicate decisions or partially persist an approval.

## Deliberate fail-closed native boundary

**There is no production `IPolicyDecisionStore` implementation and no native
standing-policy trust configuration.** Only synthetic tests supply these.
The interface is an explicit trusted adapter boundary, not a claim that a hash,
an enum, caller-submitted JSON or a bot-row ETag proves source/component coverage.
Its future implementation must obtain authenticated current approval and
complete evidence, aggregate all applicable holds/conflicts, validate provenance
and version binding, and serialize material invalidations with decision
evaluation. External source atomicity is not implied by the authority-head lock.
The existing capture explicitly declares `bot_row_metadata_only` and no
component/instruction digest. `botcomponent` has separate content, data,
`dependencies` and component-type fields; hashing the bot row cannot cover those
bytes. Nor does `ReviewState.Clear` prove that every relevant hold was read.

The existing board-action implementation accepts **only** `SourceBotId`,
`BoardDecisionId`, `RequestId`; it cannot invoke policy evaluation and is not
registered natively at the November 20 inspection above. The secure
XML parser, four required role levels, eight participant steps, additional reuse
step, exact seven control privileges, authority-table keys and native schema
proposals are unchanged. Existing caller/context checks, source head CAS,
no-retry behavior, output clearing and ambient rollback requirements remain.
No existing hold, runtime reservation, receipt or product-v4 state was changed.

## Exact unresolved native design/authorization gate

Before wiring this branch to native reuse, approve:

1. **Which exact native schema and permission protocol implements the adopted
   immutable revision/withdrawal model?** The November 18 nomination
   identifies the independent human owner; the subsequent model adoption
   authorizes local preparation, not a native record/permission protocol.
   Existing
   `cap_boarddecision` is per-case human authority, not a standing-policy record.
   The configured source reviewer was not silently made policy owner: the
   user made the separate nomination above. Coding still cannot supply that
   human's attributable acceptance or approval.
2. **Where do complete current source/component evidence and all applicable
   holds/conflicts come from, and which mutation paths invalidate them under
   the same authority protocol?** Current native observation metadata and head
   fields do not establish this. The policy snapshot contract is local
   groundwork; no provider or schema execution is invented.
3. **Which reviewed schema, caller/action contract and immutable disposition
   persistence/idempotency semantics will implement that authority?** A native
   adapter would need separately approved evidence/approval/review records or
   equivalent exact native semantics, permissions, keys, guard/registration
   coverage and a versioned identifier-only policy request. Do not overload
   `BoardDecisionId`, accept a caller snapshot or grant classifier/sponsor
   authority. Persisted policy-decision replay/concurrency/rollback proof is
   still required; read-only deterministic evaluation is not that proof.

No policy-related schema, action, registration, permission, publication or
cloud operation was performed by this groundwork or owner nomination.
The separately approved November 18 audit configuration is not policy
activation. Native allowed/denied callers, policy approval/withdrawal,
material change/hold aggregation, source coverage, transaction/rollback and
real permitted/denied runtime operations remain separate acceptance gates.

## Adopted record model, local preparation only

Keep the existing Dataverse authority solution and source-head transaction;
do not introduce another service/database, policy-expression language or
general governance platform. The user selected **"Adopt this record model;
prepare local code only (Recommended)"** on November 18. The two types are:

- **Standing-policy revision:** immutable, source-specific approval or
  withdrawal by the nominated actual human account; exact fixed-rule
  definition/hash, revision, effective dates and prior-revision binding.
  A withdrawal appends a new authoritative revision; it does not edit history
  or turn an existing per-case board decision into standing authorization.
- **Policy-decision receipt:** immutable server-written evidence of a
  successful evaluation, attributing the actual evaluator and binding exact
  policy/scope/sponsor/source/component/review versions and expiry. It is not
  a bearer permission or cached eligibility. Duplicate request IDs cannot
  create a second receipt or silently replay success after evidence changes.
  A fresh evaluation needs a fresh request ID. Rejected/rolled-back work
  must not leave a success receipt; correlated denial evidence is a separate
  runtime/audit requirement, not a fictional row inside a rolled-back transaction.

The existing source head would identify the current policy revision.
Approval/withdrawal, material invalidation and evaluation must share its
serialized authority protocol; update the current pointer and immutable
record atomically. Preserve the current exact authorization-ID/revision trust
binding unless a separately reviewed contract changes it. Withdrawal must
invalidate the old binding; a new approval does not silently rebind secure
configuration. Existing board records and the board-only action keep their
meaning. A versioned identifier-only policy request must not accept caller
snapshots, a fabricated board ID or an asserted low-risk flag.

`PolicyRecords.cs` now prepares immutable revision/withdrawal records and
successful evaluation receipts locally, reusing the existing fixed-rule
evaluation and owner checks. Receipt preparation freezes evaluator
attribution, canonical evidence, expiry and expected head/revision binding;
known duplicate request IDs are rejected, not returned as cached success.
No record is persisted. Inputs describing current revision/head and prior
request IDs must ultimately come from authoritative native reads, not a
caller's claimed history. Local preparation does not establish native
uniqueness, current-pointer resolution or atomic append/head CAS.

The model still needs exact schema/action/caller/
permission and rollback/idempotency review, and a trusted complete current
source/component/hold provider. An absent, partial, stale or conflicting
provider keeps the route disabled. Model adoption, owner nomination and the
completed November 18 audit configuration do not create native records,
prove source coverage, approve a policy, grant rights or authorize deployment.
The nomination-only receipt remains historical; the separate local adoption
receipt is (private evidence file, not included).

## Native implementation candidate - November 20 adoption revision, not deployment authority

**December 8 scoped exception:** the user explicitly approved sandbox-only
staging of the two tables, five alternate keys/audit definitions and two
authority-head fields below. The lab's native execution proof is private and not included;
see `azure\DEPLOYMENT-PLAN.md` for the deployment order. This does not accept or activate the
recording/evidence-provider protocol, authorize business records, grant
identities/permissions, adopt a policy or authorize app/agent distribution.
The protected server-metadata-v2 package and its seven-right boundary remain
unchanged. Schema auditing is not append-only enforcement or runtime audit proof.
The approved schema-only staging completed December 9 with all five keys
Active and both policy tables empty. Head business values are not initialized.

The following originally pinned down the two adopted record types and proposed
native protocol. The separate approval covers only the staged record/head
schema and keys. Permissions, registrations and runtime protocol below remain
**candidates**, not additions to the protected server-metadata-v2 package.
The unresolved evidence/recording-provenance implementation prevents treating
this as a complete executable deployment contract.

### Record and head mapping

Both staged tables are UserOwned and optimistic-concurrency-enabled.
Append-only behavior remains a required, unproved runtime invariant, not
an effect of these metadata definitions. Every row has standard native `createdby`, `createdon`, owner
and rowversion provenance. No new lookup relationships are proposed; GUID
text must be resolved and cross-checked server-side, not trusted as a relationship.
The primary row ID is the nonzero request GUID. Text GUIDs must use lowercase
canonical D format. Table and column auditing requires separate explicit
approval, supplied for these staging definitions on December 8; the prior
audit configuration alone did not adopt them.

| Candidate table | Fields and exact local meaning |
| --- | --- |
| `cap_standingpolicyrevision` | `cap_name` String(160); `cap_requestid`, `cap_tenantid`, `cap_environmentid`, `cap_sourcebotid`, `cap_headid`, `cap_previousrevisionid`, `cap_owneruserid`, `cap_ownerobjectid`, `cap_recorderuserid`, `cap_approvalid` String(36); `cap_sequence` Integer 1..2147483647; `cap_policyrevision` String(80); `cap_disposition` String(16), exactly `approved` or `withdrawn`; `cap_recordedatutc`, `cap_effectiveatutc`, `cap_expiresatutc`, `cap_approvedatutc`, `cap_approvalcompletedatutc`, `cap_packetissuedatutc`, `cap_reviewdeadlineutc` String(28); `cap_rulejson` Memo(4000), exact canonical fixed rule; `cap_rulehash`, `cap_packetdigest`, `cap_sourcemanifesthash`, `cap_componentmanifesthash`, `cap_profilehash` String(64). |
| `cap_policyevaluationreceipt` | `cap_name` String(160); `cap_requestid`, `cap_tenantid`, `cap_environmentid`, `cap_sourcebotid`, `cap_headid`, `cap_policyrevisionid`, `cap_evaluatoruserid`, `cap_evaluatorobjectid`, `cap_evaluatorappid` String(36); `cap_policyrevision` String(80); `cap_policyrowversion`, `cap_headrowversion` String(20); `cap_evaluatedatutc`, `cap_expiresatutc` String(28); `cap_evidencejson` Memo(32000); `cap_evidencehash` String(64). |
| Existing `cap_authorityhead` additions | `cap_currentpolicyid` String(36), absent until first approval; `cap_currentpolicysequence` Integer 0..2147483647, initialized explicitly before use. The stored revision ID, not a caller's `previous` object, determines the current record. |

Candidate date columns deliberately store the invariant UTC round-trip
representation `yyyy-MM-ddTHH:mm:ss.fffffffZ` rather than relying on native
DateTime rounding to preserve exact hash-bound instants. A future adapter
must validate syntax, parse UTC, verify canonical round-trip and reconcile
native `createdon` separately. No historical native column changes are implied.
An initial revision has no previous ID. Withdrawal has no expiry; selected
review-backed approval requires `response <= completion <= recorded = effective
< expiry`, with recording before the review deadline. Backdating is rejected.
Future-effective dates belong to the superseded direct-human local helper,
not the selected review-backed entry.
Withdrawal is effective at the server's recorded time, including cancellation
of a future-effective approval.

Required candidate keys: revision `cap_requestid`, revision
(`cap_sourcebotid`, `cap_sequence`), revision
(`cap_sourcebotid`, `cap_policyrevision`), revision `cap_approvalid`, and
receipt `cap_requestid`.
All must be verified Active before writes. Request uniqueness is per operation
table across all sources; it is not an invented cross-table global ledger.
Reusing a source's earlier revision label is rejected by the source/revision
key, even if it is not the immediately previous revision. A prior receipt
is evidence of a past evaluation, never a successful response to a retry.

### Caller and action boundary

The selected candidate uses Microsoft Approvals for the nominated human's
exact policy decision, followed by protected backend recording. Human
`cap_owneruserid`/`cap_ownerobjectid` and `cap_approvedatutc` describe the
verified responder, not the row creator. Native `createdby`, standard owner
and `cap_recorderuserid` must match the configured control application;
recorded time, sequence, rule/hash, head and environment are server-derived.
Neither manual Create by the human nor an application impersonating the
human is an accepted adoption route.

The exact completion entry/registration and authenticated native-response/
expected-packet provider remain unimplemented and require review. Do not
accept caller-supplied response JSON, packet digests, owner/time claims,
profile assertions or a successful action status as provenance. The writer
must verify the original native approval/request/response linkage and
uniqueness, exact packet/current source binding, sole enabled nominated
responder and actual recorder context. A requester label or correlated body
alone is insufficient. No additional review ledger is proposed.

The separate proposed global action is **`cap_EvaluatePolicyReuseV1`**,
with exactly five required String GUID inputs: `SourceBotId`,
`PolicyRevisionId`, `ScopeVersionId`, `SponsorAttestationId`, `RequestId`.
It accepts no profile, digest, snapshot, evaluator, review flag or caller
timestamp. Only a configured source-specific application evaluator qualifies;
source makers, sponsor, owner, collector, control and setup administrator do
not become evaluators. Return a String `Result` containing the receipt ID,
standing-policy provenance, exact evidence digest and UTC expiry only after
the native post-write verification succeeds. A missing/malformed result is
failure, not implicit eligibility.

For this candidate, retain the existing action/secure-step pattern: a
rollback-enabled synchronous Custom Process Action plus one separately
bound Stage 40 step, direct depth 1, no parent, actual/effective user equality
and `IsInTransaction=true`. This avoids silently rewriting the board route
or inventing main-operation secure configuration. Microsoft recommends
considering Custom APIs for code-first messages; that alternative needs
its own reviewed configuration and registration mapping, not a name swap.
Create a process action through the supported designer or import an
authentically designer-produced solution; manually generating/editing workflow
XAML is not a supported creation route. The existing v2 package is unchanged.

Minimum proposed incremental rights for these **two record types only**:
no policy-table Create privilege for the human by default; control Basic
Create/Read on its own revisions and receipts, with guarded backend creation
only. Any human policy-record read requirement needs its own justification;
existing Approvals access is not a custom policy-table grant.
Do not grant Write/Delete/Assign/
Share or Append/AppendTo for either type. Exact privilege names/IDs/depths
require native metadata and effective direct/team-right reconciliation.
The present seven-right control allowlist cannot accept these additions;
a separately reviewed versioned configuration must declare them. Evidence
provider rights are not included or guessed here. No role is changed by
this candidate.

### Serialized write, invalidation and replay protocol

1. Validate direct context, registration, actual caller and complete exact
   effective rights before any write. Read the configured existing head;
   never create a missing head or substitute an operator/setup identity.
2. Acquire its lock by existing rowversion-matched SDK update in the ambient
   transaction. Read back the lock and use the post-lock rowversion. Resolve
   the current policy pointer, current scope/sponsor and request history
   from authoritative native storage after locking.
3. For a reviewed revision, validate the actual enabled control recorder and
   independent human owner separately. Use the protected, authenticated
   policy packet/response, not action payloads. Validate exact current
   predecessor, reviewed baseline/profile, next sequence and live dates.
   The predecessor must itself have reviewed service-recorded provenance
   and exist before packet issuance. Append the immutable row, verify
   stored human/recorder attribution, approval ID/digest/baseline and native
   creation time, and update the current pointer/sequence in that transaction.
   Keep exact pinned authorization-ID/revision trust: a later approval does
   not reconfigure trust or reactivate an old receipt.
   The Microsoft Approvals request/wait is outside this transaction; do
   not hold a source lock while waiting for a human or invoke a connector
   from the synchronous handler. Native support for the required SDK file
   reads and complete source-mutation coverage remains unproved.
4. For evaluation, obtain the complete authenticated current source,
   components, permitted profile and all applicable reviews. Require exact
   current policy ID/rowversion, accepted scope/sponsor and head/observation
   binding. Run the existing rules, including effective time and **strictly
   positive remaining lifetime**. Derive and create the receipt through the
   constrained control service; verify stored content, control creator/owner,
   actual evaluator attribution and native creation time before emitting output.
5. A repeated request ID is a denial, not an upsert, overwrite or cached
   success. Enforce uniqueness natively as well as by an authoritative
   existence read; concurrent same-ID requests for different sources must
   not produce two receipts. No automatic retry after uncertain outcome.
   Reconcile the original ID; deliberate fresh evaluation uses a new ID.
6. Every material governed scope, source/component, approval/withdrawal and
   hold/review mutation must invalidate under the same head protocol. A
   component change with an unchanged bot-row ETag is still material.
   Existing metadata-only observation validation must not be relabeled as
   a complete manifest or silently relaxed. Partial/unsupported coverage
   withholds policy eligibility; external-source atomicity is not promised.
7. Any CAS, guard, uniqueness, read-back or downstream synchronous fault
   aborts the ambient transaction and clears output. No HTTP, model call,
   `ExecuteTransaction`, catch-and-continue or retry inside it. A denial must
   not leave a successful receipt; denial telemetry needs a separately
   reviewed non-rolled-back evidence path.

Native guards must reject direct receipt creation, revision/receipt mutation,
deletion and every supported bulk/upsert/assign/share/restore/state/retention
route unless its exact intended context is covered and proved. Do not infer
coverage from missing step filters or from a generic guessed registration list.
Native failure injection must verify no partial receipt or head-pointer update;
passing local fixtures cannot prove this.

### November 19 decision: reuse Microsoft review and approval features

The two adopted record types record policy authority and evaluation; neither
is a complete review/hold ledger. Current `cap_reviewstate`, a caller's
`Clear` enum, an empty partial query, a successful classifier response or
an absent Agent 365/Purview alert cannot prove that all applicable holds are
resolved. Existing product-v4 and quality holds must be preserved and explicitly
represented before any corresponding native eligibility can be claimed.

**Decision:** the user selected "Reuse existing microsoft features".
The earlier third, custom append-only review-event type is not selected and
will not be implemented. This does not deploy or expand the separately adopted
two-record local policy model. Reuse existing Microsoft review/history; limit
our integration to evidence correlation and eligibility checks that the
bounded demo actually needs.

Fresh independently verified configuration-only discovery on November 19 found
managed `msdyn_FlowApprovalsCore` and `msdyn_FlowApprovals`, both `2.2.17.0`,
already installed. Under verified Global solution-read visibility there was
no `CopilotStudioAccelerator` solution; its case/detail/threshold tables were
also absent. The initial review path therefore uses **standard Microsoft
Approvals**, not an import of the whole Copilot Studio Kit.

A subsequent fresh metadata-only read confirmed existing approval details,
item-link and native approval-to-request/response relationships. All three
table definitions report auditing enabled; this is not evidence that a
particular event was captured, retained or attributed correctly. No approval,
response, business or audit-event rows were read, and no configuration changed.
Private receipts: session (private evidence file, not included)
and `review-approval-schema-20261119-01.json`.

#### Smallest supported configuration slice; disabled draft saved

The user separately approved **"Approve disabled draft only (Recommended)"**.
After fresh independent context, actual author, Global configuration visibility,
exact unmanaged solution and duplicate checks, one HTTP 204 created
**Capstone - Version-bound human review** in existing
`CapstoneDiscoveryReviewProof`, verified sandbox
`e0e0e0e0-0000-4000-8000-000000000003`.
At `2026-11-19T18:13:25.9136716Z`, readback verified flow
`f1f1f1f1-0000-4000-8000-000000000001`: category 5, definition type 1,
**Draft/Off** (`statecode=0`, `statuscode=1`), exact definition and expected
setup-author ownership, plus membership in the intended solution. Existing
connection-reference rows were unchanged.

The draft has one manual trigger, an empty/unbound Approvals connection
descriptor and a standard `StartAndWaitForAnApproval` action behind a
**constant-false guard**. Its dynamic approval input is intentionally empty:
no invented schema, recipient or evidence link. The other branch explicitly
fails with `CAPSTONE_REVIEW_DRAFT_ONLY`. This is saved configuration, not a
configured or executable review process. The setup identity owns only this
off draft; it has not been selected as the runtime sender/evaluator.
No connection was bound, flow activated/run, approval sent, notification issued,
role/share request made or authority/business row changed.

Private evidence: session
(private evidence file, not included),
`disabled-review-flow-create-reservation-20261119-01.json` and
`disabled-review-flow-create-20261119-02.json`.
An earlier excluded client pass stopped before any write; its separate `-01`
create receipt is preserved. Do not replay the one-shot authoring script.
Selecting the permitted sender identity, configuring its independently verified
connection and actual dynamic inputs, changing the guard, activation and sending
remain separate gates. Draft-only approval does not authorize them.

Use the supported Approvals connector/designer to create and await a response,
not direct writes to the managed `msdyn_flow_*` tables. Put environment/source
identifiers, exact scope/evidence version and digest, concern identifier,
purpose, expiry and nominated reviewer identifier into Approval Details and
an existing evidence link where available. Do not invent a new case workspace
or link to a record that does not exist. One request addresses one explicitly
identified concern; resolving it never clears another hold.

Before any activation/send, verify the actual connector connection's tenant
independently, choose its permitted owner and exact human reviewer, inspect
effective permissions and notification/first-use effects, and review the
actual connector output schema. Disable reassignment for this bounded path.
Only a current, exactly correlated **Approve** response from the authorized
reviewer may satisfy that concern. Missing, rejected, pending, cancelled,
expired, changed or unverifiable evidence remains blocked. Authenticated
responder identity must be proved; `createdby`, a display name or a requester-
supplied responder value is not a substitute.

First prove the supported human request/response path with explicitly synthetic,
non-authoritative input; it cannot clear product-v4 or classifier-quality holds,
adopt standing policy, publish an agent or establish eligibility. Then bind
the current evidence/hold provider and existing authority records. That adapter
must prove complete applicable-concern coverage, current source/component
freshness, authorized resolution, sufficient query visibility and race-safe
revalidation. An asynchronous flow is not part of the synchronous head/CAS
transaction; no native policy path is enabled by this configuration proposal.
Native Approval history/audit is not claimed to be an immutable custom ledger.

The concrete first synthetic request, one-invocation/request/reviewer candidate
scope, ten-minute observation limit and RV-01 to RV-08 expected cases are
prepared in private session
(private evidence file, not included);
the operator handoff was kept outside this kit. This is local preparation only,
not connector configuration, permission to run or tested adapter behavior.
No native agent/scope/policy ID or evidence link is invented. Even a valid
Approve response to this readiness packet has **no business authority effect**.
The expected cases are not eight authorized native requests. A flow-off state
does not prove cancellation of an existing pending Approval or in-flight run.

An earlier read-only connection/role inventory attempt failed HTTP 500
before complete context verification. Receipt:
(private evidence file, not included).
No inventory/role result or new write followed; cloud operations through that
connection stopped, without a shared-context change or unverified fallback.
This does not invalidate the earlier dated draft creation, nor refresh it.
Sender choice is not a prerequisite for preparing the local packet/test scope.

**Subsequent recovery, not runtime proof:** fresh independent context checks
passed. The corrected readiness receipt
(private evidence file, not included)
completed 19:08:15Z, finding zero current-caller-visible connections and 38
uniquely mapped privileges in the existing Approvals User definition. Nine
are Global-depth Dataverse privileges: five SDK/plugin metadata reads and
four SharePoint-integration privileges. These do not establish unconditional
SharePoint-site access or effective reviewer rights. The main Approval,
Request and Response tables have Basic Read in this role. No grant was made;
the separately approved custom roles remain unchanged.

A separately verified environment-scoped administrative inventory completed
19:13:25Z, finding one Dataverse connection and no Approvals connection.
Receipt: (private evidence file, not included).
Its existing-maker creator metadata and `Connected` status are not proof of
the actual connector identity, tenant or runtime capability. An actual permitted
maker sign-in and separately reviewed connection configuration are still
needed. No connection was bound or used. The excluded `-01` failure is not
the current blocker; the `-02` derived-count/projection error is superseded
by the independently checked `-03` arrays.

After the user completed maker sign-in, native Studio Session details at
19:27:21Z matched the expected maker, tenant, sandbox, organization and
Dataverse URL. Power Automate's active account and scoped native connection/
catalog UI were independently verified at 19:32:01Z: the existing Dataverse
connection and Microsoft **Standard approvals**, Standard, were visible.
Private receipts: `review-maker-browser-context-20261119-01.json` and
`review-maker-connection-surface-20261119-01.json` in the same delivery folder.
An earlier unverified-profile permission error is not evidence that the maker
lacks rights. No connector-specific create or binding was clicked. Browser
sign-in is resolved; actual Approvals connector authentication, participant
rights, separately reviewed configuration and native routing remain open.

The user then separately approved **one connection only**. The verified maker
used the supported Standard approvals form to create
**Pilot-User-Approvals**. Native readback at 19:41:37Z verified exactly one
added `shared_approvals` connection, expected creator and Connected metadata;
the original Dataverse connection remains present. The existing review flow's
definition hash, owner and Draft/Off state were unchanged. Private before/after,
reservation and operation receipts use the `review-connection-create-` prefix
in the same delivery folder. The reservation is consumed, not repeat authority.
No role/consent-grant, sharing/binding, activation, run or request action was
taken. This is connection configuration, not actual connector authentication
or review/runtime proof. Existing-draft access and any binding/input changes
must be scoped separately; no setup-admin runtime fallback is authorized.

A subsequent separate Power Apps preview authoring page exposed a cached
tenant mismatch: actual active-account metadata and the native environment
diagnostic identified tenant `f1f1f1f1-0000-4000-8000-000000000003`, not the
fixed project tenant. That connection was stopped without sign-out/context
changes or permission grants. Independent Power Automate verification still
matched the intended maker/tenant; the new connection result is not invalidated.
At that checkpoint the preview session needed user correction. Receipt:
`review-maker-draft-access-context-20261119-01.json`. Do not treat this as
evidence of missing maker roles, absent saved configuration or permission to
substitute an administrator at runtime.

The subsequent same-tab recovery supersedes that sign-in blocker. Reusing the
existing corrected demo tab reached production Power Apps; actual active
maker/tenant and exact solution context were reverified at 20:46:23Z.
No new tab or shared-login reset was used. A separately context-verified
Dataverse `RetrievePrincipalAccess` read at 20:45:18Z reported only
`AppendToAccess` for the maker on the exact setup-owned review draft, not
`ReadAccess`/`WriteAccess`. Its absence from this maker's solution grid is
caller-visible, not proof the saved draft is absent. The draft remains Off.
Evidence: private `review-maker-draft-access-context-20261119-02.json`/`-03.json`
and `review-maker-existing-flow-access-20261119-01.json`.
Microsoft supports workflow record sharing through `GrantAccess` (S73);
propose only this draft's read/write grant, not a broad role or ownership
transfer. The write capability can change and potentially enable this flow,
so it requires explicit review even when the immediate operation leaves its
definition, owner, binding and Off state unchanged. No grant has been made;
calculated access is not maker authoring, connector or business-review proof.

The user subsequently approved only that one-flow read/write grant.
One supported `GrantAccess` POST returned 204. Fresh read-only verification
at 21:07:13Z confirmed exactly one explicit `ReadAccess, WriteAccess` share
to the mapped maker; calculated access retains pre-existing AppendTo.
Other explicit shares and direct maker role assignments are unchanged,
as are the setup owner, exact definition/binding hash and Draft/Off state.
The refreshed maker solution grid now includes this flow marked Off.
The original after-validator's inherited-principal-key assumption was
corrected only in a separate read-only verifier; no write replay occurred.
Preserve original operation/reservation and readback
`review-maker-flow-share-readback-20261119-02.json` plus the UI receipt.
No Edit/Save, binding, activation, run or request was performed. Read/write
access is not a maker save or business-decision proof. A later binding/input
change still needs its own scope; no action behind the false guard is runnable
by this grant operation.

The separately approved disabled-configuration attempt did not complete.
Its scope reused the existing maker connection and allowed at most one
solution reference, explicitly no new connection. The modern designer's
Flow not found was bypassed only via Microsoft's offered classic designer,
which loaded this same flow/false guard under the same verified maker.
One native New connection reference command created one reference
`f1f1f1f1-0000-4000-8000-000000000002` but also a separate connection
`shared-approvals-e0e0e0e0-0000-4000-8000-000000000023`.
The reference points to that extra connection, not original
`f1f1f1f1000040008000000000000022`. Authoritative 21:30 inventory confirms
the two distinct Approvals resources; no alias inference is accepted.
This additional creation was outside scope. Writes stopped before Save/Test,
packet input, activation or request. Fresh 21:32 readback confirms the saved
owner, exact unbound definition, Off state and false guard unchanged; direct
maker roles were unchanged at 21:30. Preserve Before/After, reference/alias
checks and `review-disabled-configuration-stop-20261119-01.json`.
Do not repeat New connection reference, save the transient binding, delete
or rebind automatically. User review must authorize a narrowly scoped repair
or an explicit exception. No native review/authority result follows.

The user subsequently approved **Repair reuse and remove only the extra
connection (Recommended)**. One API reference PATCH returned 400 without
changing the row; it was not replayed. The verified maker's native reference
form then rebound the same reference to the original approved connection.
Actual target-solution membership, preserved reference identity/owner and
other bindings were read back. Following bounded reference/saved-flow checks
and native Details/delete-dialog reports of no dependent apps/flows, only
the unintended extra connection was deleted. 21:48 readback verifies both
original connections preserved; `review-reuse-repair-acceptance-01.json`
binds the evidence without erasing the original scope deviation.

At the subsequent November 19 checkpoint, disabled packet configuration remained
incomplete. Visible automated text
entry was absent from native Peek code; checker 0/0 did not establish valid
inputs. Notifications/reassignment No controls produced false booleans, but
title/assigned-to remained empty and details absent. No workflow Save/Test
was clicked. An input alternative failed, and browser read/evaluate/screenshot
timed out after reload. Cause is unresolved; recover the existing maker tab
instead of changing accounts/roles or creating another reference. Fresh
21:53 native readback verifies the original saved owner, Off/unbound definition
and false guard unchanged, with both original connections intact. See
`review-disabled-configuration-editor-stop-02.json`. Repair/configuration
cannot establish authenticated review, output attribution or business authority.

The user recovered tab responsiveness;21:56/21:57 actual context/saved-state
checks passed. Same-tab native Back/Edit recovered the action. An alternative
committed assigned-to to native Peek code, not title/details despite visible
paste. Manual entry of those two synthetic fields is needed before a disabled
Save; notifications/reassignment false and no workflow Save/Test remain the
boundary. See `review-disabled-configuration-editor-stop-03.json`; neither
the UI Saving marker nor browser-local recovery copy proves native persistence.

**November 20 superseding configuration proof:** manual entry now reaches
actual Peek code. Exact title/eight Details lines, mapped nominated recipient
and false notification/reassignment parameters were verified before one
native Save. Fresh 14:07:32Z readback and strict
`review-disabled-configuration-acceptance-20261120-01.json` confirm the
packet/reference persisted with unchanged owner, Off, exact numeric false
guard, manual trigger/failure else, all reference rows and both connections.
The first read while Save was settling was unchanged; no Save retry occurred.
This resolves authoring, not runtime review or policy authority.

The native designer emitted runtimeSource **invoker** and a Raw APIM-token
expression; native run-only settings confirm Provided by run-only user.
No run-only settings/shares were changed. Thus the original reference binding
does not establish the authenticated connection a future invocation supplies.
Native checker zero errors/one Off warning and empty run history do not
supersede the unapproved execution gate.

Fresh participant/role configuration checks find the maker has all 38 native
Approvals User privilege IDs present already; the reviewer has none. The
role's unchanged definition includes nine Global-depth metadata/SharePoint-
integration privileges. Any assignment to the reviewer must be separately
approved, preserving the existing board-recorder role. Privilege presence
includes inherited rights but does not establish effective inherited depth
or actual record access. See `review-participant-rights-20261120-01.json`,
`review-approvals-role-delta-20261120-01.json` and
`review-runtime-readiness-gate-20261120-01.json`. No grant, request or hold
clearance occurred; actual outputs, attribution and native authority
integration remain unproved.

**Subsequent separately approved reviewer configuration:** one association
POST 204 and fresh 14:16:28Z verification confirm only the existing
Approvals User role was added to the nominated reviewer, retaining the
board-recorder role. All 38 privileges are present, with maker roles, role
definition and accepted saved Off flow unchanged. See
`review-jamie-role-assignment-result-20261120-01.json`. Earlier missing-rights
observations are historical, not the current blocker. No actual reviewer
sign-in/response, request or authority change follows from this grant.

Original-connection native Details/admin metadata exposes owner/status and
sku, not actual authenticated principal. SSO/sharing flags are false; do
not infer identity, bypass the invoker policy or fabricate an authentication
repair path. The current connector reference still declares operation outputs
dynamic. Actual invoking connection, independent reviewer, supported outputs/
cancellation and separately authorized execution remain gates. See
`review-runtime-readiness-after-reviewer-role-20261120-01.json`.

**Later conditional authorization, not completed review:** the user approved
one synthetic invocation/request only after actual sender/reviewer, native
output and cancellation verification. One temporary activation left the
exact false guard unchanged. Native Continue reached the final Run flow
button without clicking it; checked original-connection selection and the
cancelable-action description did not establish the missing identity/schema/
operational gates. One Turn off and independent 14:45:45Z readback preserve
the accepted hash, exact false guard/owner, all reference rows/memberships,
both original connections and saved cloud-flow count. No invocation, request,
response, new grant or authority/hold change occurred. Schema inspection
was cancelled without enabling static results or Save. See
`review-conditional-test-preflight-outcome-20261120-01.json`.
The flow is currently Off, not awaiting a review response. User-assisted
independent reviewer authentication is needed; completing it would not clear
the other preflight gates. Conditional approval supersedes only the earlier
unapproved-test status, not the required proofs or business-authority boundary.

**Superseding reviewer readiness, November 20:** the newly shared independent
reviewer tab matches the exact nominated account/fixed tenant/capstone Received
route, reverified 16:00:59Z; no pending approvals. The maker remains separate
and verified. The reviewer-session gate is now passed, not review/authority.
Native Sent access plus the documented Cancel path are prepared, not exercised.
Cancelled unsaved preview inspection exposed no resolved Basic schema, and
a bounded existing-connector-resource GET returned 405 without authentication/
absence conclusions. Fresh 15:58:58Z Off capture preserves exact saved hash,
false guard, owner and resources. See
`review-preflight-reviewer-verified-20261120-01.json`.
At that checkpoint, moving unresolved sender/output evidence collection into
a synthetic run required a revised explicit decision. That later decision
is recorded below; no authority adapter, business approval or hold clearance
follows.

**Revised diagnostic / observed cancellation boundary, November 20:** the user
subsequently approved gathering missing facts during exactly one synthetic
test, with the human responding personally. Independently verified native
execution delivered one exact packet to the nominated reviewer using the
original connection, retries None and notifications/reassignment false.
No human response arrived. Native requester Sent > Cancel succeeded for only
that request; the refreshed reviewer Received view is empty.

The Approval row result is `Canceled`, but the native action and run both
report **Succeeded**. Actual action JSON has `outcome: ""`, `responses: []`
and an empty responseSummary. This reinforces the existing exact-Approve/
authorized-reviewer rule above: transport completion, cancellation, an empty
outcome or a successful run cannot satisfy a human-review concern. The
cancelled body's observed shape is not a populated responder-item schema or
successful human-response proof; credential-principal proof remains open.

The original Off/numeric false guard, exact raw definition, original retry
configuration, setup owner and resources are restored and strictly verified.
Cancellation completed 15.1 seconds beyond the reserved cutoff, 10m03s after
run start (9m55s request pending); do not claim strict deadline compliance.
Source-bound `review-revised-test-outcome-20261120-01.json` preserves this
exception and partial proof. No adapter/action/authority integration or hold
clearance occurred. Any further invocation needs a fresh bounded decision,
available human responder and cleanup headroom, not automatic retry.

**Subsequent separately authorized human response, November 20:** one fresh
synthetic request received the nominated human's personal Approve response.
Actual body `name`/title/Details digest match the exact synthetic approval/
packet; `outcome` and the sole response's `approverResponse` are Approve.
The response's `responder.id` and `responder.tenantId` independently match
the nominated Entra identity/required tenant; native linked request/response
owners also match. Native request/response times and one populated Basic
response-item shape are captured without personal name/email/comment/summary
values. Source-bound `review-diagnostic-02-outcome.json` records this proof.

This resolves a synthetic attributed-human-response/output-instance gate,
not a blanket connector contract or credential-principal proof. The packet
explicitly approves receipt/readiness only; its plain-language source/version/
concern markers are not a native current-evidence/hold-provider transaction.
No adapter may promote it into business authority, standing policy or a
product-v4/classifier-quality clearance. Exact original Off/false guard,
retry configuration, setup owner and resources are restored and independently
verified; no further invocation allowance remains. Native authority/provider,
authorization, complete source/concern coverage and transaction/concurrency
proofs below remain required.

The [Approvals connector](https://learn.microsoft.com/en-us/connectors/approvals/)
and [getting-started guidance](https://learn.microsoft.com/en-us/power-automate/get-started-approvals)
describe supported requests/responses and potential first-use provisioning,
including automatic **Approvals User** role onboarding for recipients outside
an environment. That documented path excludes security-group-controlled
environments. This sandbox is group-controlled and the nominated people were
already provisioned; the guidance does not establish an automatic grant here.
Do not send a request as a harmless readiness test: exact identities, connection,
notifications and any role effects need review first. Standard-connector status
does not prove end-to-end licensing or zero operating cost. The connector also
documents that the flow creator remains shown in Approval details: changing
the connector account does not replace creator attribution. Keep setup-author
provenance truthful; no creator-metadata rewrite or impersonation is proposed.
Microsoft documents [solution cloud-flow creation and Draft/Off state](https://learn.microsoft.com/en-us/power-automate/manage-flows-with-code);
this is distinct from unsupported hand-authored Custom Process Action XAML.

The Kit's [Compliance Hub](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/kit-compliance-hub)
remains an optional future case-workspace reuse candidate, not an installed
dependency. [Agent 365 Requests](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/agent-requests)
governs publishing/updating/activation and permits a previous version to remain
usable during update review; it is not interchangeable with scope-bound
capability eligibility. Preserve those platform controls rather than rebuild
or silently redefine them.

Other sources checked during the earlier November 19 local-only checkpoint:
[custom-message comparison and supported creation](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/custom-actions),
[Custom Process Action registration](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/workflow-custom-actions),
[SDK transaction/rollback behavior](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/scalable-customization-design/database-transactions),
and [separate agent-component content/dependencies](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/reference/entities/botcomponent).

## Local verification

Run these from the repository root. They use synthetic fixtures only and make
no cloud calls.

```powershell
pwsh -NoProfile -File power-platform\scripts\Test-NativeAuthorityServerLocal.ps1 -DotNetPath <path-to-dotnet-11-sdk\dotnet.exe>
python -B -m unittest discover -s power-platform\generators -p test_prepare_native_authority_backend.py
```

The C# tests need a stable .NET 11 SDK (they target `net11.0`); the plug-in
itself targets .NET Framework 4.8. Passing local fixtures are never proof of
native tenant behaviour.
