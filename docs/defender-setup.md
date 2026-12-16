# Defender setup and optional alerts

Back to the [main README](../README.md).

## Defender setup (Security for AI)

The Advisor and the optional alerts below read Defender's AI agent inventory.
Check these settings in the
[Defender portal](https://security.microsoft.com) under **Settings >
Security for AI > Get started**. You need the Security Administrator role.
See
[Enable security for AI agents](https://learn.microsoft.com/defender-xdr/security-for-ai/get-started-defender-security-for-ai).

1. **Agent discovery.** This turns on by itself once the tenant is onboarded
   to Agent 365, and the **Agent 365** step shows **Done**. It fills the
   `AgentsInfo` table. If the **Enable** toggle is off, the Advisor gets no
   Defender data.
2. **Microsoft 365 app connector.** This is a Defender for Cloud Apps
   connector. Select the **Microsoft 365 connector** step and turn on at
   least *Microsoft Entra ID Management events* and *Microsoft 365
   activities*, then select **Connect Microsoft 365**. Without it, alerts
   and incidents about Copilot Studio agents don't appear in Defender.
3. **Real-time protection (recommended for production).** Defender can check
   each tool, topic and knowledge step a Copilot Studio agent takes before it
   runs. Microsoft is turning this on automatically in **audit** mode
   (alerts only); this started as a preview in November 2026. Keep audit
   mode first. Add blocking rules only after you've reviewed the alerts,
   because a false positive stops the agent mid-conversation. It covers
   Copilot Studio agents built on the standard agent setup that have an
   Entra agent ID. See
   [Protect AI agents in real time](https://learn.microsoft.com/defender-xdr/security-for-ai/ai-agent-real-time-protection).

The kit doesn't need real-time protection. Defender protects agents while
they run; the kit governs whether an agent should exist and who is
accountable for it.

## Optional: Defender alerts in the board's Teams channel

Microsoft Defender already keeps an inventory of AI agents. You can let it
**detect** new or risky agents and tell the board in Teams. The board still
**decides** through the Workbench, the Advisor and the approval. These steps
are done in the portals; nothing is in the solution zips.

1. **Detection rule.** In the Defender portal, open **Advanced hunting**, run
   this query, then select
   [**Create detection rule**](https://learn.microsoft.com/defender-xdr/custom-detection-rules). Suggested
   settings: every 24 hours, severity *Medium*, no automatic actions.

   ```kusto
   AgentsInfo
   | where Timestamp > ago(1d)
   | summarize arg_max(Timestamp, *) by AgentId
   | where LifecycleStatus != "Deleted"
   | extend RiskLevel = tostring(AgentRisk.riskLevel)
   | where CreatedDateTime > ago(1d) or RiskLevel in ("high", "medium")
   | project Timestamp, AgentId, Name, Platform, PublishedStatus, CreatedDateTime, RiskLevel
   ```

   Alert title: `AI agent needs governance review: {{Name}}`. There is no
   "AI agent" entity type, so leave entity mapping empty. The alert
   description can use at most three `{{column}}` values.
2. **Channel email.** In Teams, open the board channel, select
   **More channel options > Get email address** and copy it.
3. **Email notification.** In the Defender portal, open **Settings >
   Microsoft Defender XDR > Email notifications > Cases**, and add a
   [notification rule](https://learn.microsoft.com/defender-xdr/m365d-notifications-incidents).
   Sources: *Custom detection* (under Microsoft Defender XDR, and under
   Defender for Endpoint). Severity: *Medium* and *High*. Recipient: the
   channel email. Use **Send test email** to check it arrives.
4. **Inventory tab.** In the channel, select **+ > Link** and add
   `https://security.microsoft.com/ai-inventory?viewid=agentsView&tid=<your-tenant-id>`.
   Defender cannot be shown inside Teams, so the tab opens it in the browser.
   Add the tab in Teams itself: a tab created through Microsoft Graph did not
   appear in the new Teams client.

The `AgentsInfo` table is in preview, and its column names may change.
