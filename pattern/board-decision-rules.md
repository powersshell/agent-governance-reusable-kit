# Board decision rules

Rules handle the clear cases, so the board spends its time on agents that
need judgement.

## The low-risk rule

An agent is approved by rule **only if every check passes**. This is the rule
the Microsoft build runs, called `board-lowrisk-v1`.

| # | Check | Passes when |
|---|---|---|
| 1 | Rule is in force | The board has approved this version of the rule and it is active |
| 2 | Not about people | The intake form says "no" to decisions about people ("unsure" fails) |
| 3 | Owner named | A business owner is named |
| 4 | Low-sensitivity data | The data is public or internal ("unknown" fails) |
| 5 | Classified low risk | The risk classification is low |
| 6 | No duplicate | The duplicate check found no likely duplicate |

**If any check fails or can't be answered, a person decides.** The record
lists every check that failed, so the board can see why the agent was sent
to it.

## Board review

For agents the rule doesn't approve:

- A named reviewer gets the intake form, the classification and the reasons
  it was sent for review.
- The reviewer approves or rejects, and **must give a reason**.
- They can approve with conditions, for example "add a human-review route" or
  "limit to the HR team".
- Agents that affect decisions about people also go to Legal, to confirm
  which laws apply and what notices are needed.
- Requests should expire if unanswered (the build uses 30 minutes in the
  demo), then be sent again. That way a decision is never based on stale
  evidence.

## What approval means

- **Approval records a decision; it doesn't publish.** The owner publishes
  using the platform's normal process, and the admin's publishing approval
  still applies.
- **The board approves the agent, not each decision the agent supports.**
  The business owner stays responsible for reviewing those individual
  decisions.
- **Blocking, reassigning and removing** use the platform's built-in admin
  and lifecycle controls.

## Decision record

Keep one record per decision, whether a rule or a person made it.

| Field | Example |
|---|---|
| Case ID | REV-0042 |
| Agent and ID | Product Facts, catalog ID |
| Version or snapshot reviewed | The agent's details when the decision was made |
| Outcome | Auto-approved (board policy) / Approved / Approved with conditions / Rejected |
| Decided by | The rule name and version, or the reviewer's name |
| Reason | The reviewer's reason, or the list of passed checks |
| Checks and evidence | The six checks, the classification and the duplicate result |
| Conditions | Any conditions the owner must meet |
| Business owner | Named person, and whether they accepted the role |
| Date and time | When the decision was made |

Keep records long enough for your rules. Colorado's automated-decision law,
for example, asks for at least three years. If the agent changes, review it
again: a decision applies only to the version that was reviewed.
