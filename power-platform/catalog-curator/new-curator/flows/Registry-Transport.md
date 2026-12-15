# Registry transport authoring draft

From the repository root:

```powershell
python -B power-platform\catalog-curator\new-curator\flows\prepare_flows.py --registry-transport-draft
python -B -m unittest discover -s power-platform\catalog-curator\new-curator\flows -v
```

The draft provides the same empty `Request/Skills` and synchronous
`Response/Skills` boundary as the Discovery authoring pattern, plus a fixture-tested
transport state machine in `registry_transport.py`. It is **not importable**:
`Finalize_transport` is an undefined authoring seam, not a deployed action.
The default readiness report remains blocked. No workflow, connection-reference
record, API binding, or bot attachment is emitted.

- **Scope:** Fixed Registry connection and Graph package-list/detail operations.
  No model-selected URLs, paths, IDs, queries or credentials. The initial list
  has no parameters. A subsequent list sends only the exact preceding
  `@odata.nextLink` via `X-Capstone-Registry-Continuation`, after target and
  repeated-link checks. The companion connector script remains the final guard.
  Detail IDs must come from the validated list and fit one safe URL segment.
- **Budget:** At most two list calls and four serialized detail calls, no retries,
  12 seconds per call (72 seconds of worst-case source work), no new call unless
  its full timeout fits before the 85-second collector cutoff, and a 95-second
  response target, below the agent's 100-second limit. The draft also rejects
  bodies larger than 256 KiB of compact fixture JSON and list pages with over
  200 rows. These are review limits, not measured native behavior.
- **Completion:** Require a terminal list page (no `@odata.nextLink`), unique
  package IDs, agreement with any reported count, and enough detail budget
  before issuing detail calls. Stop on the first source, validation, identity
  conflict, or budget error. A matching detail with null identity fields does
  not erase the raw list facts. A nonempty continuation after the last allowed
  list call or more than four listed packages is incomplete, not a smaller
  successful inventory. The observed reported count of 532 is not a count of
  deployed agents. This budget is for transport proof, not tenant-wide inventory.
- **Response:** The draft's only field is the string `transportJson`; it includes
  bounded raw page/detail captures, list/detail exhaustion flags and a scoped
  error code on failure. `finished` means the scripted transport exhausted its
  inputs, not that it produced a complete native snapshot; coverage stays
  `unknown`. Stops with captured list data are `incomplete`/`partial`, and stops
  without it are `failed`/`unknown`. Freshness is always unset. This is not the
  agent's `evidenceJson` contract and must not be exposed to the agent.

## Handoff gates

1. **Connector owner:** Verify the tenant, authorization and the exact existing
   connection. Reconcile the deployed list header and list-only script scope
   across readbacks. Prove unmodified continuation reaches a different page,
   an invalid target is rejected, and package detail still works. Obtain the
   supported runtime API binding, parameter keys and solution reference; do not
   infer them from connector IDs.
2. **Flow author:** Translate and validate the transport controls in supported
   native actions, then implement the adjacent Registry `evidenceJson` schema and
   `local_contract.py` normalization, including list/detail provenance and safe
   conflict handling. If the required scope cannot fit the synchronous budget,
   review an approved snapshot-reader design rather than lowering coverage
   silently. Freshness needs an approved policy.
3. **Solution owner:** With separate authorization, save and inspect an OFF
   solution workflow; prove native timeout, payload and retry controls, response
   under 100 seconds, and error/limit behavior. Publication and binding to the new
   agent require separate approval and allowed/denied reviewer acceptance tests.
