# The governance method, without the build

These templates are the method behind the kit, written so you can use them
with any tools: a form and a spreadsheet, a ticketing system, or the Microsoft
build in this repo. You don't need Power Platform to use them.

The method rests on one idea: **the board decides and records; the platform's
built-in controls enforce.** Your governance process decides whether an agent
should exist and who answers for it. Publishing, blocking and removing agents
stay in the admin tools your platform already has.

## The five steps

| Step | What happens | Template |
|---|---|---|
| 1. Ask | The maker describes the agent before it is shared: purpose, data, how independently it acts, whether it affects decisions about people, and who owns it. | [Agent intake form](agent-intake-form.md) |
| 2. Classify | Someone (a person, or an assistant such as our Advisor) answers three risk questions from evidence, not from the agent's name or description alone. | [Risk classification guide](risk-classification-guide.md) |
| 3. Check for duplicates | Compare the agent with the ones you already have, so teams reuse instead of rebuilding. | [Risk classification guide](risk-classification-guide.md#check-for-duplicates) |
| 4. Route and decide | A written rule approves clearly low-risk agents and records why. Everything else goes to a person. | [Board decision rules](board-decision-rules.md) |
| 5. Record and hand over | Save the decision, the reason and the evidence. The owner then publishes, or the admin blocks, using the platform's own controls. | [Board decision rules](board-decision-rules.md#decision-record) |

[Roles and responsibilities](roles-and-responsibilities.md) shows who does
each step.

## How the templates map to the build

| Template | In the Microsoft build |
|---|---|
| Agent intake form | The intake fields the Workbench saves with each review case |
| Risk classification guide | The Agent Governance Advisor's instructions |
| Board decision rules | The `board-lowrisk-v1` checks in the Native Review flow |
| Decision record | The approval receipt and decision written back to Dataverse |
| [Agent 365 Registry tags](agent-365-registry-tags.md) | The case's Regulatory status, the approval line and the Workbench card that tell a person which tag to add |

If you change a rule here and also use the build, change the flow and the
Advisor to match.

## Adapting it

- Keep the three risk questions. Change the levels and examples to suit your
  organisation.
- Start the low-risk rule strict. Loosen it only when the board's own
  decisions show which cases it approves every time.
- Treat "unknown" as "needs a person", never as "low".
- This is a design pattern, not legal advice. Have Legal confirm which laws
  apply to agents that affect decisions about people.
