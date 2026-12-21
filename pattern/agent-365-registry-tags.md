# Agent 365 Registry tags for the Colorado and California AI laws

Each agent's Colorado/California AI-law status should be easy to see where
admins already look: the agent's record in the Agent 365 Registry. The kit
uses two tags. A person adds them by hand, and the kit tells that person
exactly what to do.

| Tag | Meaning |
|---|---|
| `CO/CA AI law: check needed` | Warning signs were found, or the maker said the agent decides about people (or wasn't sure). Legal hasn't decided yet. |
| `CO/CA AI law: covered` | Legal confirmed that the Colorado/California rules apply to this agent. |
| No tag | Not flagged, or Legal said the agent is not covered. |

This is design guidance, not legal advice. Legal decides whether an agent is
covered.

## Why a person adds the tags

As of December 2026, Microsoft Graph has no API to read or write Registry
tags. The Agent 365 packages API is read-only, and the beta
`PATCH /copilot/agentRegistrations/{id}` request has no tags field. So the
kit can't set the tag for you. It records the status in Dataverse instead and
shows the person the one action to take.

## Create the two tags (once)

An admin does this once per organization.

1. In the Microsoft 365 admin center, go to **Agents** > **Settings** >
   **Tags**.
2. Create `CO/CA AI law: check needed`.
3. Create `CO/CA AI law: covered`.

Limits: 50 tags per organization and 5 tags per agent. See
[Manage tags](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/agent-settings#manage-tags).

## Tag an agent

Go to **Agents** > **All agents** > **Registry**, select the agent, and then
select **Add tag**. See
[Tag an agent](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/agent-details#tag-an-agent).

## When to add, replace or remove a tag

| Status on the case | What the person does in Agent 365 |
|---|---|
| Check needed | Add the tag `CO/CA AI law: check needed`. |
| Covered (Legal confirmed) | Replace the tag with `CO/CA AI law: covered`. |
| Not covered (Legal confirmed) | Remove the `CO/CA AI law: check needed` tag. Legal says this agent is not covered. |
| Not flagged | Nothing. |

## How the kit tells you

- **Review flow.** When a case may be covered (the maker said yes or unsure,
  or [people warning signs](../README.md#people-warning-signs) were found), the
  flow sets the case's **Regulatory status** to *Check needed*. The approval
  message ends with one line: *Action in Agent 365: open this agent in
  Agents > Registry and add the tag "CO/CA AI law: check needed".* Other
  cases are set to *Not flagged* and get no line.
- **Workbench case screen.** The **CO/CA AI law (Agent 365 tag)** card shows
  the status and the exact tag action. When Legal answers, the reviewer
  selects **Legal: covered** or **Legal: not covered**. The card then shows
  the new tag action.
- **Board Posture.** Shows how many agents are *check needed*, *covered* and
  *not covered*, next to **ADMT ready N of M**.

## Where the status is stored

The **Regulatory status** column (`cap_regulatorystatus`) on the Dataverse
Task table holds the case status: *Not flagged*, *Check needed*, *Covered
(Legal confirmed)* or *Not covered (Legal confirmed)*. The review flow also
stores `regulatoryStatus` and `registryTagAction` in the case's policy record.
Column changes are kept in the Dataverse audit history when auditing is on
(see [Keep records for three years](board-decision-rules.md#keep-records-for-three-years)).

The Registry tag is a label for people. The Dataverse status is the record.
If they disagree, follow the Dataverse status and fix the tag.
