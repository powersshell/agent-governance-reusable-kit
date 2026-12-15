public class Script : ScriptBase
{
    private const string EnvironmentId = "e0e0e0e0-0000-4000-8000-000000000003";
    private const string TenantId = "e0e0e0e0-0000-4000-8000-000000000001";
    private const string Graph = "https://graph.microsoft.com";
    private const string Queries = "/v1.0/security/auditLog/queries";
    private static readonly string[] Operations = { "CopilotInteraction", "ConnectedAIAppInteraction" };

    public override async Task<HttpResponseMessage> ExecuteAsync()
    {
        try { return await ExecuteBoundedAsync().ConfigureAwait(false); }
        catch (System.OperationCanceledException) { return Error("PurviewRequestTimedOut", HttpStatusCode.GatewayTimeout); }
        catch (Newtonsoft.Json.JsonException) { return Error("PurviewResponseSchemaUnsupported", HttpStatusCode.BadGateway); }
        catch (System.Exception) { return Error("PurviewRequestFailed", HttpStatusCode.BadGateway); }
    }

    private async Task<HttpResponseMessage> ExecuteBoundedAsync()
    {
        bool start = this.Context.OperationId == "StartAgentAuditQuery" ||
            this.Context.OperationId == "U3RhcnRBZ2VudEF1ZGl0UXVlcnk=";
        bool latest = this.Context.OperationId == "ReadLatestAgentAuditQuery" ||
            this.Context.OperationId == "UmVhZExhdGVzdEFnZW50QXVkaXRRdWVyeQ==";
        if (!start && !latest && this.Context.OperationId != "ReadAgentAuditQuery" &&
            this.Context.OperationId != "UmVhZEFnZW50QXVkaXRRdWVyeQ==")
            return Error("UnsupportedPurviewOperation");
        var request = this.Context.Request;
        var uri = request.RequestUri;
        string route = start ? "/capstone/purview/start" : latest ? "/capstone/purview/latest" : "/capstone/purview/read";
        if (request.Method != HttpMethod.Post || uri == null || uri.Scheme != "https" ||
            !string.Equals(uri.Host, "graph.microsoft.com", StringComparison.OrdinalIgnoreCase) ||
            !uri.IsDefaultPort || uri.UserInfo.Length != 0 || uri.Fragment.Length != 0 ||
            uri.AbsolutePath != route || uri.Query.Length != 0)
            return Error("UnexpectedPurviewRequestRoute");
        if (request.Content == null || request.Content.Headers.ContentLength > 4096)
            return Error("InvalidPurviewRequestBody");
        string text = await request.Content.ReadAsStringAsync().ConfigureAwait(false);
        if (System.Text.Encoding.UTF8.GetByteCount(text) > 4096)
            return Error("InvalidPurviewRequestBody");
        JObject body;
        try
        {
            body = ParseObject(text);
        }
        catch (Newtonsoft.Json.JsonException) { return Error("InvalidPurviewRequestBody"); }
        string[] fields = start || latest ? new[] { "environmentId", "botId" } : new[] { "environmentId", "botId", "queryId" };
        if (body.Properties().Count() != fields.Length ||
            body.Properties().Any(p => !fields.Contains(p.Name) || p.Value.Type != JTokenType.String))
            return Error("InvalidPurviewRequestBody");
        string environment, bot, queryId = null;
        if (!CanonicalGuid(body["environmentId"], out environment) || environment != EnvironmentId ||
            !CanonicalGuid(body["botId"], out bot) ||
            (!start && !latest && !CanonicalGuid(body["queryId"], out queryId)))
            return Error("InvalidPurviewIdentity");
        string name = "CapstonePurview-v1_" + environment + "_" + bot;
        if (start)
        {
            var end = System.DateTimeOffset.UtcNow;
            var begin = end.AddDays(-7);
            var payload = new JObject {
                ["displayName"] = name,
                ["filterStartDateTime"] = begin.ToString("o", System.Globalization.CultureInfo.InvariantCulture),
                ["filterEndDateTime"] = end.ToString("o", System.Globalization.CultureInfo.InvariantCulture),
                ["keywordFilter"] = bot,
                ["operationFilters"] = new JArray(Operations)
            };
            using (var response = await SendAsync(HttpMethod.Post, Queries, payload).ConfigureAwait(false))
            {
                if (!response.IsSuccessStatusCode) return BackendError(response.StatusCode);
                var job = await ReadObjectAsync(response).ConfigureAwait(false);
                string id;
                string status = StringValue(job["status"], 32);
                if (!CanonicalGuid(job["id"], out id) || !KnownStatus(status))
                    return Error("PurviewResponseSchemaUnsupported", HttpStatusCode.BadGateway);
                return Json(new JObject {
                    ["queryId"] = id, ["status"] = status,
                    ["window"] = new JObject { ["start"] = payload["filterStartDateTime"], ["end"] = payload["filterEndDateTime"] }
                });
            }
        }

        JObject metadata;
        if (latest)
        {
            string path = Queries + "?$filter=" + Uri.EscapeDataString("displayName eq '" + name + "'") +
                "&$orderby=" + Uri.EscapeDataString("filterEndDateTime desc") + "&$top=1";
            JObject discovery;
            using (var response = await SendAsync(HttpMethod.Get, path, null).ConfigureAwait(false))
            {
                if (response.StatusCode == HttpStatusCode.BadRequest || response.StatusCode == HttpStatusCode.NotImplemented)
                    return Error("PurviewLatestQueryOptionsRejected", response.StatusCode);
                if (!response.IsSuccessStatusCode) return BackendError(response.StatusCode);
                discovery = await ReadObjectAsync(response).ConfigureAwait(false);
            }
            var jobs = discovery["value"] as JArray;
            if (jobs == null || jobs.Count > 1 || jobs.Any(j => !(j is JObject)) ||
                (jobs.Count == 0 && discovery["@odata.nextLink"] != null && discovery["@odata.nextLink"].Type != JTokenType.Null))
                return Error("PurviewLatestQueryResponseInvalid", HttpStatusCode.BadGateway);
            if (jobs.Count == 0)
                return Json(new JObject {
                    ["status"] = "not_collected",
                    ["error"] = new JObject { ["code"] = "PurviewSavedQueryNotFound" },
                    ["source"] = new JObject {
                        ["system"] = "Microsoft Purview Audit", ["apiVersion"] = "v1.0", ["tenantId"] = TenantId,
                        ["environmentId"] = environment, ["botId"] = bot, ["window"] = null,
                        ["selection"] = "exact_name_server_filter_orderby_top_unverified",
                        ["snapshotBasis"] = "Saved historical audit-query window; not current protection."
                    },
                    ["schemaStatus"] = "not_observed", ["projectionStatus"] = "not_collected",
                    ["bindingStatus"] = "not_observed", ["truncated"] = false, ["records"] = new JArray()
                });
            metadata = (JObject)jobs[0];
            if (!CanonicalGuid(metadata["id"], out queryId))
                return Error("PurviewLatestQueryResponseInvalid", HttpStatusCode.BadGateway);
        }
        else
        {
            using (var response = await SendAsync(HttpMethod.Get, Queries + "/" + queryId, null).ConfigureAwait(false))
            {
                if (!response.IsSuccessStatusCode) return BackendError(response.StatusCode);
                metadata = await ReadObjectAsync(response).ConfigureAwait(false);
            }
        }
        System.DateTimeOffset windowStart, windowEnd;
        string metadataId;
        var operations = metadata["operationFilters"] as JArray;
        if (!CanonicalGuid(metadata["id"], out metadataId) || metadataId != queryId ||
            (string)metadata["displayName"] != name || (string)metadata["keywordFilter"] != bot ||
            operations == null || operations.Count != 2 || operations.Any(t => t.Type != JTokenType.String) ||
            !operations.Select(t => (string)t).OrderBy(t => t, StringComparer.Ordinal).SequenceEqual(Operations.OrderBy(t => t, StringComparer.Ordinal)) ||
            !UtcDate(metadata["filterStartDateTime"], out windowStart) ||
            !UtcDate(metadata["filterEndDateTime"], out windowEnd) ||
            windowStart >= windowEnd || windowEnd - windowStart > System.TimeSpan.FromDays(7) ||
            windowEnd > System.DateTimeOffset.UtcNow)
            return Error("PurviewQueryBindingRejected", HttpStatusCode.BadRequest);

        string state = StringValue(metadata["status"], 32);
        if (!KnownStatus(state)) return Error("PurviewResponseSchemaUnsupported", HttpStatusCode.BadGateway);
        var queryLimit = metadata["isRecordCountLimitExceeded"];
        if (queryLimit != null && queryLimit.Type != JTokenType.Null && queryLimit.Type != JTokenType.Boolean)
            return Error("PurviewResponseSchemaUnsupported", HttpStatusCode.BadGateway);
        bool queryTruncated = queryLimit != null && queryLimit.Type == JTokenType.Boolean && (bool)queryLimit;
        var output = new JObject {
            ["status"] = state == "succeeded" ? "available" : state == "failed" || state == "cancelled" ? "failed" : "pending",
            ["queryId"] = queryId,
            ["queryStatus"] = state,
            ["source"] = new JObject {
                ["system"] = "Microsoft Purview Audit", ["apiVersion"] = "v1.0",
                ["tenantId"] = TenantId,
                ["environmentId"] = environment, ["botId"] = bot,
                ["window"] = new JObject { ["start"] = windowStart.ToString("o"), ["end"] = windowEnd.ToString("o") },
                ["selection"] = latest ? "exact_name_server_filter_orderby_top_unverified" : "explicit_query_id",
                ["snapshotBasis"] = "Saved historical audit-query window; not current protection.",
                ["isRecordCountLimitExceeded"] = queryLimit,
                ["recordLimit"] = 50, ["identitySemantics"] = "candidate_not_native_verified"
            },
            ["schemaStatus"] = "not_observed", ["projectionStatus"] = "not_collected",
            ["bindingStatus"] = "not_observed", ["truncated"] = queryTruncated,
            ["records"] = new JArray()
        };
        if (state != "succeeded")
        {
            if (state == "failed" || state == "cancelled")
                output["error"] = new JObject { ["code"] = state == "failed" ? "PurviewQueryFailed" : "PurviewQueryCancelled" };
            return Json(output);
        }
        JObject envelope;
        using (var response = await SendAsync(HttpMethod.Get, Queries + "/" + queryId + "/records?$top=51", null).ConfigureAwait(false))
        {
            if (!response.IsSuccessStatusCode) return BackendError(response.StatusCode);
            envelope = await ReadObjectAsync(response).ConfigureAwait(false);
        }
        var rows = envelope["value"] as JArray;
        if (rows == null || rows.Count > 51 || rows.Any(r => !(r is JObject)))
            return Error("PurviewResponseSchemaUnsupported", HttpStatusCode.BadGateway);
        foreach (JObject row in rows)
        {
            string organization;
            if (!CanonicalGuid(row["organizationId"], out organization) || organization != TenantId)
                return Error("PurviewRecordTenantRejected", HttpStatusCode.BadGateway);
            System.DateTimeOffset observed;
            if (!UtcDate(row["createdDateTime"], out observed) || observed < windowStart || observed > windowEnd)
                return Error("PurviewRecordWindowRejected", HttpStatusCode.BadGateway);
        }
        bool truncated = queryTruncated || rows.Count > 50 || envelope["@odata.nextLink"] != null;
        var projected = (JArray)output["records"];
        int unbound = 0, unsupported = 0;
        foreach (JObject row in rows.Take(50))
        {
            var audit = row["auditData"] as JObject;
            if (audit == null && row["auditData"] != null && row["auditData"].Type == JTokenType.String)
            {
                try { audit = ParseObject((string)row["auditData"]); }
                catch (Newtonsoft.Json.JsonException) { unsupported++; unbound++; continue; }
            }
            var copilot = audit == null ? null : audit["CopilotEventData"] as JObject;
            var ids = new[] { audit == null ? null : audit["AgentId"], copilot == null ? null : copilot["AgentId"] }
                .Where(t => t != null).ToArray();
            string expected = "CopilotStudio.CustomEngine." + bot;
            // Only these two explicit paths may bind; any other AgentId occurrence rejects the record.
            bool foreignPath = audit != null && row.Descendants().OfType<JProperty>().Concat(audit.Descendants().OfType<JProperty>())
                .Any(p => string.Equals(p.Name, "AgentId", StringComparison.OrdinalIgnoreCase) &&
                    !object.ReferenceEquals(p, audit.Property("AgentId")) &&
                    !(copilot != null && object.ReferenceEquals(p, copilot.Property("AgentId"))));
            if (audit == null || ids.Length == 0 || foreignPath ||
                ids.Any(t => t.Type != JTokenType.String || !string.Equals((string)t, expected, StringComparison.OrdinalIgnoreCase)))
            { unbound++; continue; }
            string operation = StringValue(row["operation"], 64);
            System.DateTimeOffset observed;
            if (!Operations.Contains(operation) || !UtcDate(row["createdDateTime"], out observed) ||
                observed < windowStart || observed > windowEnd)
            { unsupported++; continue; }
            var item = new JObject {
                ["operation"] = operation, ["createdDateTime"] = observed.ToString("o"),
                ["agentId"] = expected, ["bindingStatus"] = "candidate_exact_match",
                ["resources"] = new JArray(), ["policyIds"] = new JArray()
            };
            bool incomplete = false;
            ProjectResources(Field(audit, "AccessedResources", ref incomplete), (JArray)item["resources"], ref incomplete);
            if (copilot != null) ProjectResources(Field(copilot, "AccessedResources", ref incomplete), (JArray)item["resources"], ref incomplete);
            ProjectPolicies(Field(audit, "PolicyDetails", ref incomplete), (JArray)item["policyIds"], ref incomplete);
            if (copilot != null) ProjectPolicies(Field(copilot, "PolicyDetails", ref incomplete), (JArray)item["policyIds"], ref incomplete);
            item["projectionStatus"] = incomplete ? "partial" : "metadata_only";
            if (incomplete) unsupported++;
            projected.Add(item);
        }
        output["status"] = queryTruncated ? "truncated" : rows.Count == 0 ? "no_events" : projected.Count == 0 ? "unbound" :
            truncated ? "truncated" : unbound > 0 || unsupported > 0 ? "partial" : "available";
        output["schemaStatus"] = unsupported > 0 ? "partial_or_unsupported" : rows.Count == 0 ? "not_observed" : "supported_projection_only";
        output["projectionStatus"] = rows.Count == 0 ? (queryTruncated ? "empty_page_incomplete" : "empty_window") :
            projected.Count == 0 ? "no_bound_records" : "metadata_only";
        output["bindingStatus"] = projected.Count == 0 ? "unbound" : "candidate_exact_match";
        output["unboundCount"] = unbound;
        output["unsupportedCount"] = unsupported;
        output["processedCount"] = System.Math.Min(rows.Count, 50);
        output["truncated"] = truncated;
        return Json(output);
    }

    private async Task<HttpResponseMessage> SendAsync(HttpMethod method, string path, JObject payload)
    {
        using (var request = new HttpRequestMessage(method, new Uri(Graph + path)))
        {
            request.Headers.Authorization = this.Context.Request.Headers.Authorization;
            request.Content = payload == null ? null : CreateJsonContent(payload.ToString(Newtonsoft.Json.Formatting.None));
            return await this.Context.SendAsync(request, this.CancellationToken).ConfigureAwait(false);
        }
    }

    private static async Task<JObject> ReadObjectAsync(HttpResponseMessage response)
    {
        if (response.Content == null || response.Content.Headers.ContentLength > 2097152)
            throw new Newtonsoft.Json.JsonException();
        string text = await response.Content.ReadAsStringAsync().ConfigureAwait(false);
        if (System.Text.Encoding.UTF8.GetByteCount(text) > 2097152) throw new Newtonsoft.Json.JsonException();
        return ParseObject(text);
    }

    private static JObject ParseObject(string text)
    {
        using (var input = new System.IO.StringReader(text))
        using (var reader = new Newtonsoft.Json.JsonTextReader(input) {
            DateParseHandling = Newtonsoft.Json.DateParseHandling.None, MaxDepth = 32
        })
        {
            var value = JObject.Load(reader, new JsonLoadSettings { DuplicatePropertyNameHandling = DuplicatePropertyNameHandling.Error });
            if (reader.Read()) throw new Newtonsoft.Json.JsonException();
            return value;
        }
    }

    private static bool CanonicalGuid(JToken token, out string value)
    {
        value = null;
        Guid guid;
        if (token == null || token.Type != JTokenType.String || ((string)token).Length != 36 ||
            !Guid.TryParseExact((string)token, "D", out guid) || guid == Guid.Empty) return false;
        value = guid.ToString("D");
        return true;
    }

    private static string StringValue(JToken token, int limit)
    {
        return token != null && token.Type == JTokenType.String && ((string)token).Length <= limit ? (string)token : null;
    }

    private static bool UtcDate(JToken token, out System.DateTimeOffset value)
    {
        value = default(System.DateTimeOffset);
        if (token == null || token.Type != JTokenType.String) return false;
        string text = (string)token;
        return text.Length <= 40 && (text.EndsWith("Z", StringComparison.Ordinal) || text.EndsWith("+00:00", StringComparison.Ordinal)) &&
            System.DateTimeOffset.TryParse(text, System.Globalization.CultureInfo.InvariantCulture,
                System.Globalization.DateTimeStyles.None, out value) && value.Offset == System.TimeSpan.Zero;
    }

    private static bool KnownStatus(string status)
    {
        return new[] { "notStarted", "running", "succeeded", "failed", "cancelled" }.Contains(status);
    }

    private static void ProjectResources(JToken token, JArray output, ref bool incomplete)
    {
        if (token == null) return;
        var array = token as JArray;
        if (array == null) { incomplete = true; return; }
        if (array.Count > 10 || output.Count + array.Count > 10) incomplete = true;
        foreach (var value in array.Take(10))
        {
            if (output.Count >= 10) break;
            var resource = value as JObject;
            if (resource == null) { incomplete = true; continue; }
            var item = new JObject();
            string label;
            var labelValue = Field(resource, "SensitivityLabelId", ref incomplete);
            if (labelValue != null)
            {
                if (CanonicalGuid(labelValue, out label)) item["sensitivityLabelId"] = label;
                else incomplete = true;
            }
            // Enum-only action/status projection prevents free-text content escaping as metadata.
            foreach (string field in new[] { "action", "status" })
            {
                var allowed = field == "action"
                    ? new[] { "read", "write", "access", "blocked", "allowed", "Read", "Write", "Access", "Blocked", "Allowed" }
                    : new[] { "success", "failure", "blocked", "allowed", "Success", "Failure", "Blocked", "Allowed" };
                var fieldValue = Field(resource, field, ref incomplete);
                string text = StringValue(fieldValue, 32);
                if (text != null && allowed.Contains(text)) item[field] = text;
                else if (fieldValue != null) incomplete = true;
            }
            var policyIds = new JArray();
            ProjectPolicies(Field(resource, "PolicyDetails", ref incomplete), policyIds, ref incomplete);
            if (policyIds.Count > 0) item["policyIds"] = policyIds;
            if (item.Count > 0) output.Add(item);
        }
    }

    private static void ProjectPolicies(JToken token, JArray output, ref bool incomplete)
    {
        if (token == null) return;
        var policies = token as JArray;
        if (policies == null) { incomplete = true; return; }
        if (policies.Count > 10 || output.Count + policies.Count > 10) incomplete = true;
        foreach (var policy in policies.Take(10))
        {
            if (output.Count >= 10) break;
            string id;
            if (policy is JObject && CanonicalGuid(Field((JObject)policy, "PolicyId", ref incomplete), out id)) output.Add(id);
            else incomplete = true;
        }
    }

    private static JToken Field(JObject value, string name, ref bool incomplete)
    {
        var matches = value.Properties().Where(p => string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase)).Take(2).ToArray();
        if (matches.Length > 1) { incomplete = true; return null; }
        return matches.Length == 1 ? matches[0].Value : null;
    }

    private static HttpResponseMessage BackendError(HttpStatusCode status)
    {
        string code = status == HttpStatusCode.Forbidden || status == HttpStatusCode.Unauthorized ? "PurviewAccessDenied" :
            status == HttpStatusCode.NotFound ? "PurviewSourceAbsent" :
            (int)status == 429 ? "PurviewThrottled" : "PurviewBackendFailed";
        return Error(code, status);
    }

    private static HttpResponseMessage Error(string code, HttpStatusCode status = HttpStatusCode.BadRequest)
    {
        string state = code == "PurviewAccessDenied" ? "denied" : code == "PurviewSourceAbsent" ? "absent" : "failed";
        return Json(new JObject { ["status"] = state, ["error"] = new JObject { ["code"] = code } }, status);
    }

    private static HttpResponseMessage Json(JObject value, HttpStatusCode status = HttpStatusCode.OK)
    {
        return new HttpResponseMessage(status) { Content = CreateJsonContent(value.ToString(Newtonsoft.Json.Formatting.None)) };
    }
}
