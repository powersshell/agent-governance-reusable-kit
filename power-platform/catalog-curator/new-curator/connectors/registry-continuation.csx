public class Script : ScriptBase
{
    private const string GraphRoot = "https://graph.microsoft.com";
    private const string PackagePath = "/v1.0/copilot/admin/catalog/packages";
    private const string ContinuationHeader = "X-Capstone-Registry-Continuation";

    public override Task<HttpResponseMessage> ExecuteAsync()
    {
        var request = Context.Request;
        if (!request.Headers.TryGetValues(ContinuationHeader, out var values))
            return Context.SendAsync(request, CancellationToken);

        var links = values.ToArray();
        request.Headers.Remove(ContinuationHeader);
        if (request.Method != HttpMethod.Get ||
            request.RequestUri.AbsolutePath != PackagePath ||
            links.Length != 1 || !TryGetContinuation(links[0], out var target))
        {
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.BadRequest)
            {
                Content = CreateJsonContent("{\"error\":{\"code\":\"InvalidRegistryContinuation\"}}")
            });
        }

        request.RequestUri = target;
        return Context.SendAsync(request, CancellationToken);
    }

    private static bool TryGetContinuation(string link, out Uri target)
    {
        target = null;
        if (!link.StartsWith(GraphRoot + PackagePath + "?", StringComparison.Ordinal) ||
            link.Any(c => char.IsWhiteSpace(c) || char.IsControl(c) || c == '\\' || c == '#') ||
            !Uri.TryCreate(link, UriKind.Absolute, out var parsed) ||
            parsed.Query.Length <= 1 ||
            !string.Equals(parsed.PathAndQuery, link.Substring(GraphRoot.Length), StringComparison.Ordinal))
            return false;

        target = parsed;
        return true;
    }
}
