public class Script : ScriptBase
{
    public override async Task<HttpResponseMessage> ExecuteAsync()
    {
        string operation = this.Context.OperationId;
        if (operation != "ReadDefenderAgent" && operation != "UmVhZERlZmVuZGVyQWdlbnQ=")
            return Error("UnsupportedDefenderOperation");

        var request = this.Context.Request;
        if (request.Method != HttpMethod.Post || request.RequestUri == null ||
            request.RequestUri.Scheme != "https" ||
            !string.Equals(request.RequestUri.Host, "graph.microsoft.com", StringComparison.OrdinalIgnoreCase) ||
            request.RequestUri.AbsolutePath != "/capstone/defender/agent" ||
            request.RequestUri.Query.Length != 0)
            return Error("UnexpectedDefenderRequestRoute");

        if (request.Content == null || request.Content.Headers.ContentLength > 4096)
            return Error("InvalidDefenderIdentityBody");
        string text = await request.Content.ReadAsStringAsync().ConfigureAwait(false);
        if (text.Length > 4096)
            return Error("InvalidDefenderIdentityBody");

        JObject body;
        try
        {
            body = JObject.Parse(text);
        }
        catch (Newtonsoft.Json.JsonReaderException)
        {
            return Error("InvalidDefenderIdentityBody");
        }
        if (body.Properties().Count() != 1 || body["SourceAgentId"] == null ||
            body["SourceAgentId"].Type != JTokenType.String)
            return Error("InvalidDefenderIdentityBody");

        string identity = (string)body["SourceAgentId"];
        Guid environment;
        Guid bot;
        if (identity == null || identity.Length != 73 || identity[36] != '_' ||
            !Guid.TryParseExact(identity.Substring(0, 36), "D", out environment) ||
            !Guid.TryParseExact(identity.Substring(37, 36), "D", out bot) ||
            environment != new Guid("e0e0e0e0-0000-4000-8000-000000000003") || bot == Guid.Empty)
            return Error("InvalidDefenderSourceIdentity");

        identity = environment.ToString("D") + "_" + bot.ToString("D");
        // Select the latest native association before filtering; never search a capped inventory.
        // PeopleSignalText: bounded text from documented AgentsInfo columns (description, tools, data
        // sources, capabilities, MCP servers) used only to look for people warning signs. It is a flag
        // for human review, not proof. column_ifexists keeps the query working if a column is absent.
        string query = "AgentsInfo | where Timestamp > ago(7d) | summarize arg_max(Timestamp, *) by AgentId" +
            " | where SourceAgentId =~ '" + identity + "' | where LifecycleStatus != 'Deleted'" +
            " | extend PeopleSignalText = substring(strcat_delim(' '," +
            " tostring(column_ifexists('AgentDescription', ''))," +
            " tostring(column_ifexists('DeclaredTools', dynamic(null)))," +
            " tostring(column_ifexists('DeclaredDataSources', dynamic(null)))," +
            " tostring(column_ifexists('Capabilities', dynamic(null)))," +
            " tostring(column_ifexists('McpServers', dynamic(null)))), 0, 3000)" +
            " | project Timestamp, AgentId, AgentName=Name, Platform, SourceAgentId, EntraAgentId=EntraAgentID, RiskIndicators, PeopleSignalText | take 2";
        request.Content = CreateJsonContent(new JObject
        {
            ["Query"] = query,
            ["Timespan"] = "P7D"
        }.ToString(Newtonsoft.Json.Formatting.None));
        request.RequestUri = new Uri("https://graph.microsoft.com/v1.0/security/runHuntingQuery");
        return await this.Context.SendAsync(request, this.CancellationToken).ConfigureAwait(false);
    }

    private static HttpResponseMessage Error(string code)
    {
        return new HttpResponseMessage(HttpStatusCode.BadRequest)
        {
            Content = CreateJsonContent(new JObject
            {
                ["error"] = new JObject { ["code"] = code }
            }.ToString(Newtonsoft.Json.Formatting.None))
        };
    }
}
