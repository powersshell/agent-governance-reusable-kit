# Board decision rules

Rules handle the clear cases, so the board spends its time on agents that
need judgement.

## The low-risk rule

An agent is approved by rule **only if every check passes**. This is the rule
the Microsoft build runs, called `board-lowrisk-v1`.

| # | Check | Passes when |
|---|---|---|
| 1 | Rule is in force | The board has approved this version of the rule and it is active |
| 2 | Not about people | The intake form says "no" to decisions about people ("unsure" fails), and Defender and Purview show no [people warning signs](../README.md#people-warning-signs) |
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
  which laws apply and what notices are needed. The review flow tags these
  cases `Colorado ADMT` and `California ADMT`, and tags personal, sensitive
  or unknown data `California risk assessment`. The approver sees the tags
  as "Rules to check with Legal".
- If the maker said "no" but warning signs were found (for example the agent
  uses Workday), the approver sees: *Warning signs suggest this agent may
  make decisions about people. A person needs to check.* The same tags are
  added. A warning sign is a reason to look, not a legal finding.
- In both cases the case's **Regulatory status** is set to *Check needed*,
  and the approver sees one action: add the tag
  `CO/CA AI law: check needed` to the agent in the Agent 365 Registry. When
  Legal answers, the reviewer records *Covered* or *Not covered* on the case
  and updates the tag. See
  [Agent 365 Registry tags](agent-365-registry-tags.md).
- Requests should expire if unanswered (the build uses 30 minutes), then be
  sent again. That way a decision is never based on stale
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
| Rules to check | Tags such as `Colorado ADMT`, `California ADMT` or `California risk assessment`, for Legal to confirm |
| CO/CA AI law status | Not flagged / Check needed / Covered (Legal confirmed) / Not covered (Legal confirmed), matching the Agent 365 Registry tag |

If the agent changes, review it again: a decision applies only to the
version that was reviewed.

## Keep records for three years

Colorado's automated-decision law asks deployers to keep their compliance
records for at least three years after each decision. California's rules
also expect records of risk assessments. The kit stores the records but
doesn't set how long they're kept. Before go-live, an admin sets these:

1. **Case records (Dataverse).** Each case is a Dataverse task with the
   category `capstone.agent-review.v1`. Don't delete cases. Any cleanup or
   bulk-delete job must skip cases until three years after their decision
   date.
2. **Dataverse audit history.** In the Power Platform admin center, turn on
   auditing for the environment and the Task table. Set the event log
   retention to **Forever** or a custom period of at least 1,095 days.
   The change applies only to new logs, so set it before go-live.
3. **Purview audit log.** Without a policy, most audit records are kept for
   180 days. In the Microsoft Purview portal, under **Audit**, create an
   audit retention policy for the Power Platform and Copilot Studio record
   types with a duration of at least three years. This needs Audit (Premium)
   and the 10-year audit log retention add-on for the people whose activity
   is logged.
4. **The agent's own decisions.** The board records decisions about agents.
   The business owner keeps the records of each decision the agent shapes,
   such as a hiring screen, for the same period.

Records can need to be kept longer under other laws or your own policy.
Legal sets the final period.
