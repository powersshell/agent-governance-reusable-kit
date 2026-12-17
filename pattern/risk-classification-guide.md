# Risk classification guide

Classify every agent with three questions. A business owner can answer them,
not only a security specialist.

## The three questions

### 1. What data does it touch?

| Level | Meaning | Example |
|---|---|---|
| Public | Already published outside the company | Public product pages |
| Internal | Staff-only, but not about individuals | Internal process guide |
| Personal | Information about identifiable people | Employee records, customer contacts |
| Sensitive | Personal or business data whose exposure causes serious harm | Health, pay, unreleased results |

An agent can touch several levels. Use the highest.

### 2. How much does it act on its own?

| Level | Meaning |
|---|---|
| Advises only | It answers or drafts; a person does anything that changes something |
| Acts after approval | It prepares an action, and a person approves each one |
| Pre-agreed routine actions | It acts alone, but only within limits agreed in advance |
| Acts alone | It decides and acts without a person in the loop |

### 3. Does it affect decisions about people?

| Level | Meaning |
|---|---|
| No influence | Nothing it produces is used to decide about a person |
| Recommends or shapes | A person decides, but uses its output, for example ranking candidates |
| Makes or carries out | It decides about, or acts on, a person |

**Hiring, eligibility, pay and treatment advice shapes decisions, even when a
person approves the final step.** These agents always go to the board and to
Legal.

## Evidence rules

These rules stop the classification from looking safer than the evidence
allows.

- **Declared isn't verified.** What the maker or the agent's description says
  is a claim. Settings, connections and admin records are evidence.
- **Unknown isn't low.** If you can't find evidence, write "not verified" and
  send the agent to a person.
- **No alerts doesn't mean safe.** A security tool showing no alerts means
  nothing was found in what it checked, at that time.
- **A name proves nothing.** Two agents with similar names may do different
  things, and an agent called "read-only" may not be.
- **No overall score.** Report the three answers and their evidence. A single
  number hides the reasons.

## Check for duplicates

Before approving a new agent, compare it with the agents you already have.

1. Confirm exactly which agent you're reviewing.
2. List the other known agents. Most platforms' lists only show what they can
   see, so record what you checked and when.
3. Compare purpose, data, actions, users and owner, not names.
   For each close match, also look at its security warnings (for example
   Defender) and whether it is actually used (for example Purview audit
   activity). These are checks before reuse, not a risk score; a missing
   signal means unknown, not safe or unused.
4. Give each close match one of these outcomes:

| Outcome | When |
|---|---|
| Reuse candidate | The existing agent is approved, owned and does the same job |
| Consolidation review | They overlap, but the existing one isn't approved or owned |
| Distinct variant | They look alike but serve a different purpose, audience or region |
| Insufficient evidence | Not enough information to tell |

A duplicate finding starts a conversation with both owners. It never merges
or removes an agent by itself.
