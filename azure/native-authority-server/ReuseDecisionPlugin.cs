using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Microsoft.Xrm.Sdk;

namespace Capstone.NativeAuthority
{
    internal sealed class ReuseRequest
    {
        internal SourcePolicy Source { get; set; } = new SourcePolicy();
        internal Principal Caller { get; set; } = new Principal();
        internal Guid BoardId { get; set; }
        internal Guid RequestId { get; set; }
    }

    public sealed class ReuseDecisionPlugin : IPlugin
    {
        private readonly AuthorityPolicy policy;

        public ReuseDecisionPlugin(string unsecureConfiguration, string secureConfiguration)
        {
            Require.That(string.IsNullOrWhiteSpace(unsecureConfiguration), "unsecure-policy-not-supported");
            policy = AuthorityPolicy.Parse(secureConfiguration);
            Require.That(policy.Reuse != null, "reuse-configuration-required");
        }

        public void Execute(IServiceProvider provider)
        {
            IPluginExecutionContext? context = null;
            try
            {
                context = (IPluginExecutionContext)provider.GetService(typeof(IPluginExecutionContext))!;
                context.OutputParameters.Clear();
                ExecuteCore(provider, context);
            }
            catch (Exception error)
            {
                context?.OutputParameters.Clear();
                throw new InvalidPluginExecutionException(error is HoldException
                    ? error.Message : "HOLD: sdk-or-configuration-failure");
            }
        }

        internal static ReuseRequest ReadRequest(IPluginExecutionContext context, AuthorityPolicy policy)
        {
            Require.That(policy.Reuse != null && context.OrganizationId == policy.OrganizationId
                && context.MessageName == ReusePolicy.MessageName && context.Mode == 0
                && context.Stage == 40 && context.IsInTransaction && context.Depth == 1
                && context.ParentContext == null && context.UserId == context.InitiatingUserId
                && context.PrimaryEntityId == Guid.Empty
                && (string.IsNullOrEmpty(context.PrimaryEntityName) || context.PrimaryEntityName == "none")
                && context.OwningExtension != null
                && context.OwningExtension.LogicalName == "sdkmessageprocessingstep"
                && context.OwningExtension.Id == policy.Reuse.StepId,
                "unsupported-reuse-registration-caller-or-transaction");
            var names = new[] { "SourceBotId", "BoardDecisionId", "RequestId" };
            Require.That(context.InputParameters.Count == names.Length
                && context.InputParameters.All(p => names.Contains(p.Key) && p.Value is string),
                "reuse-identifiers-only");
            var source = policy.Source((string)context.InputParameters["SourceBotId"]);
            var caller = policy.Reuse!.Callers.SingleOrDefault(c =>
                c.SourceBotId == source.BotId && c.Principal.UserId == context.UserId);
            Require.That(caller != null, "reuse-caller-not-nominated-for-source");
            return new ReuseRequest
            {
                Source = source, Caller = caller!.Principal,
                BoardId = Require.Id((string)context.InputParameters["BoardDecisionId"]),
                RequestId = Require.Id((string)context.InputParameters["RequestId"])
            };
        }

        private void ExecuteCore(IServiceProvider provider, IPluginExecutionContext context)
        {
            var request = ReadRequest(context, policy);
            var factory = (IOrganizationServiceFactory)provider.GetService(typeof(IOrganizationServiceFactory))!;
            var control = factory.CreateOrganizationService(policy.Control.UserId);
            var store = new DataverseStore(control, control);
            var rules = new AuthorityRules(policy);
            AuthorityPlugin.ValidateControl(policy, control, store, rules);
            rules.ValidatePrincipal(store.Read("systemuser", context.UserId), request.Caller, false);
            AuthorityPlugin.AcquireHead(context, request.Source, control, store, rules);
            var board = store.Read(AuthorityRules.Board, request.BoardId);
            Require.That(board.LogicalName == AuthorityRules.Board && board.Id == request.BoardId
                && AuthorityRules.Text(board, "cap_sourcebotid") == request.Source.BotId.ToString("D"),
                "reuse-board-source-disagrees");
            var authority = new AuthorityDecisionRules(policy).Evaluate(
                DecisionReference.Board(request.Source.BotId, request.BoardId),
                context.UserId, store, DateTime.UtcNow);
            var scope = store.Read(AuthorityRules.Scope,
                AuthorityRules.Reference(board, "cap_scopeversionid", AuthorityRules.Scope).Id);
            var sponsor = store.Read(AuthorityRules.Sponsor,
                AuthorityRules.Reference(board, "cap_sponsorattestationid", AuthorityRules.Sponsor).Id);
            var head = store.Read(AuthorityRules.Head, request.Source.HeadId);
            var observation = store.Read(AuthorityRules.Observation, request.Source.ObservationId);
            var now = DateTime.UtcNow;
            rules.RequireCurrent(head, observation, request.Source, now);
            Require.That(AuthorityRules.Version(head)
                == (string)context.SharedVariables[AuthorityPlugin.Prefix + "headversion"],
                "reuse-head-changed-after-lock");
            var observed = DateTime.SpecifyKind((DateTime)observation["cap_observedat"], DateTimeKind.Utc);
            var result = new Dictionary<string, string>
            {
                ["schema_version"] = "1",
                ["decision"] = "eligible_observed_scope",
                ["decision_basis"] = authority.Basis,
                ["authority_record_id"] = authority.AuthorityId.ToString("D"),
                ["authority_row_version"] = authority.AuthorityRowVersion,
                ["authority_policy_revision"] = authority.PolicyRevision,
                ["authority_evidence_hash"] = authority.EvidenceHash,
                ["evaluator_user_id"] = authority.EvaluatorId.ToString("D"),
                ["request_id"] = request.RequestId.ToString("D"),
                ["caller_user_id"] = context.UserId.ToString("D"),
                ["caller_object_id"] = request.Caller.ObjectId.ToString("D"),
                ["caller_application_id"] = request.Caller.ApplicationId.ToString("D"),
                ["tenant_id"] = AuthorityPolicy.Tenant,
                ["organization_id"] = policy.OrganizationId.ToString("D"),
                ["environment_id"] = policy.EnvironmentId.ToString("D"),
                ["source_bot_id"] = request.Source.BotId.ToString("D"),
                ["board_decision_id"] = board.Id.ToString("D"),
                ["board_row_version"] = AuthorityRules.Version(board),
                ["scope_id"] = scope.Id.ToString("D"),
                ["scope_row_version"] = AuthorityRules.Version(scope),
                ["scope_version"] = AuthorityRules.Number(scope, "cap_scopeversion").ToString(CultureInfo.InvariantCulture),
                ["sponsor_attestation_id"] = sponsor.Id.ToString("D"),
                ["sponsor_row_version"] = AuthorityRules.Version(sponsor),
                ["head_id"] = head.Id.ToString("D"),
                ["head_row_version"] = AuthorityRules.Version(head),
                ["observation_id"] = observation.Id.ToString("D"),
                ["observation_row_version"] = AuthorityRules.Version(observation),
                ["source_etag"] = AuthorityRules.Text(head, "cap_sourceetag"),
                ["source_hash"] = AuthorityRules.Text(head, "cap_sourcehash"),
                ["canonical_revision"] = AuthorityRules.Number(head, "cap_canonicalrevision").ToString(CultureInfo.InvariantCulture),
                ["policy_revision"] = policy.Revision,
                ["evidence_hash"] = AuthorityRules.Text(scope, "cap_evidencehash"),
                ["evaluated_at_utc"] = now.ToString("O", CultureInfo.InvariantCulture),
                ["observed_at_utc"] = observed.ToString("O", CultureInfo.InvariantCulture),
                ["evidence_expires_at_utc"] = observed.AddMinutes(15).ToString("O", CultureInfo.InvariantCulture),
                ["usage_boundary"] = AuthorityRules.Text(scope, "cap_usageboundary", 8000),
                ["sponsor_conditions"] = AuthorityRules.Text(sponsor, "cap_sponsorconditions", 4000),
                ["approval_conditions"] = AuthorityRules.Text(board, "cap_approvalconditions", 8000),
                ["decision_rationale"] = AuthorityRules.Text(board, "cap_decisionrationale", 4000)
            };
            context.OutputParameters["Result"] = CanonicalJson.Object(result);
        }
    }
}
