using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Microsoft.Crm.Sdk.Messages;
using Microsoft.Xrm.Sdk;
using Microsoft.Xrm.Sdk.Messages;
using Microsoft.Xrm.Sdk.Query;

namespace Capstone.NativeAuthority
{
    internal sealed class DataverseStore : IAuthorityStore
    {
        private readonly IOrganizationService caller;
        private readonly IOrganizationService control;
        public DataverseStore(IOrganizationService caller, IOrganizationService control)
        { this.caller = caller; this.control = control; }

        public Entity Read(string table, Guid id)
            => (AuthorityRules.AuthorityTables.Contains(table) ? caller : control)
                .Retrieve(table, id, new ColumnSet(true));
    }

    public sealed class AuthorityPlugin : IPlugin
    {
        private readonly AuthorityPolicy policy;
        internal const string Prefix = "cap.authority.";

        public AuthorityPlugin(string unsecureConfiguration, string secureConfiguration)
        {
            Require.That(string.IsNullOrWhiteSpace(unsecureConfiguration), "unsecure-policy-not-supported");
            policy = AuthorityPolicy.Parse(secureConfiguration);
        }

        public void Execute(IServiceProvider serviceProvider)
        {
            try { ExecuteCore(serviceProvider); }
            catch (Exception error)
            {
                var code = error is HoldException ? error.Message : "HOLD: sdk-or-configuration-failure";
                throw new InvalidPluginExecutionException(code);
            }
        }

        private void ExecuteCore(IServiceProvider provider)
        {
            var context = (IPluginExecutionContext)provider.GetService(typeof(IPluginExecutionContext))!;
            Require.That(context.OrganizationId == policy.OrganizationId && context.Mode == 0
                && context.IsInTransaction && (context.Stage == 20 || context.Stage == 40)
                && context.UserId == context.InitiatingUserId && context.Depth == 1
                && context.ParentContext == null
                && context.OwningExtension != null
                && policy.ParticipantStepIds.Contains(context.OwningExtension.Id),
                "unsupported-registration-caller-or-transaction");
            var authority = AuthorityRules.AuthorityTables.Contains(context.PrimaryEntityName)
                && context.MessageName == "Create";
            var observation = context.PrimaryEntityName == AuthorityRules.Observation
                && context.MessageName == "Update";
            Require.That(authority || observation, "unsupported-message");
            Require.That(context.InputParameters.Contains("Target")
                && context.InputParameters["Target"] is Entity, "entity-target-required");
            var target = (Entity)context.InputParameters["Target"];
            Require.That(target.LogicalName == context.PrimaryEntityName, "target-table-disagrees");
            Require.That(!context.InputParameters.Contains("BypassCustomPluginExecution")
                && !context.InputParameters.Contains("BypassBusinessLogicExecution")
                && !context.InputParameters.Contains("BypassBusinessLogicExecutionStepIds"),
                "bypass-request-not-supported");
            var factory = (IOrganizationServiceFactory)provider.GetService(typeof(IOrganizationServiceFactory))!;
            var callerService = factory.CreateOrganizationService(context.UserId);
            var controlService = factory.CreateOrganizationService(policy.Control.UserId);
            var store = new DataverseStore(callerService, controlService);
            var rules = new AuthorityRules(policy);
            ValidateControl(policy, controlService, store, rules);
            if (context.Stage == 20)
            {
                if (authority) HumanPre(context, target, controlService, store, rules);
                else ObservationPre(context, target, controlService, store, rules);
            }
            else
            {
                if (authority) HumanPost(context, target, controlService, store);
                else ObservationPost(context, target, controlService, store, rules);
            }
        }

        internal static void ValidateControl(AuthorityPolicy policy, IOrganizationService control,
            IAuthorityStore store, AuthorityRules rules)
        {
            rules.ValidatePrincipal(store.Read("systemuser", policy.Control.UserId), policy.Control, false);
            var response = (RetrieveUserPrivilegesResponse)control.Execute(
                new RetrieveUserPrivilegesRequest { UserId = policy.Control.UserId });
            Require.That(response.RolePrivileges != null
                && response.RolePrivileges.Length == policy.ControlPrivileges.Count
                && response.RolePrivileges.Select(p => p.PrivilegeId).Distinct().Count()
                    == policy.ControlPrivileges.Count
                && response.RolePrivileges.All(actual => policy.ControlPrivileges.Any(expected =>
                    actual.PrivilegeId == expected.Id
                    && actual.BusinessUnitId == policy.BusinessUnitId)),
                "control-effective-privileges-not-exact");
            foreach (var expected in policy.ControlPrivileges)
            {
                Require.That(AuthorityRules.Text(store.Read("privilege", expected.Id), "name")
                    == expected.Name, "control-privilege-definition-disagrees");
                // Aggregate retrieval reports team-inherited rights as Basic, not their effective depth.
                var effective = (RetrieveUserPrivilegeByPrivilegeIdResponse)control.Execute(
                    new RetrieveUserPrivilegeByPrivilegeIdRequest
                    { UserId = policy.Control.UserId, PrivilegeId = expected.Id });
                Require.That(effective.RolePrivileges != null && effective.RolePrivileges.Length > 0
                    && effective.RolePrivileges.All(actual => actual.PrivilegeId == expected.Id
                        && actual.BusinessUnitId == policy.BusinessUnitId
                        && (actual.Depth.ToString() == expected.Depth
                            || (expected.Depth == "Local" && actual.Depth == PrivilegeDepth.Basic)))
                    && effective.RolePrivileges.Any(actual => actual.Depth.ToString() == expected.Depth),
                    "control-effective-privilege-depth-not-exact");
            }
        }

        private void HumanPre(IPluginExecutionContext context, Entity target,
            IOrganizationService control, IAuthorityStore store, AuthorityRules rules)
        {
            AuthorityRules.ValidateInputColumns(target);
            var source = policy.Source(AuthorityRules.Text(target, "cap_sourcebotid"));
            var principal = target.LogicalName == AuthorityRules.Scope
                ? source.Makers.SingleOrDefault(p => p.UserId == context.UserId)
                : target.LogicalName == AuthorityRules.Sponsor ? source.Sponsor : source.Board;
            Require.That(principal != null && principal.UserId == context.UserId, "caller-not-nominated");
            rules.ValidatePrincipal(store.Read("systemuser", context.UserId), principal!, true);
            AcquireHead(context, source, control, store, rules);
            var prepared = rules.Prepare(target, context.UserId, store, DateTime.UtcNow);
            context.SharedVariables[Prefix + "record"] = prepared.RecordId.ToString("D");
            context.SharedVariables[Prefix + "fields"] = string.Join(",", target.Attributes.Keys
                .OrderBy(k => k, StringComparer.Ordinal));
            context.SharedVariables[Prefix + "fingerprint"] = Fingerprint(target, target.Attributes.Keys);
        }

        private void HumanPost(IPluginExecutionContext context, Entity target,
            IOrganizationService control, IAuthorityStore store)
        {
            Require.That(context.SharedVariables.Contains(Prefix + "record")
                && context.SharedVariables.Contains(Prefix + "fields")
                && context.SharedVariables.Contains(Prefix + "fingerprint"), "preoperation-proof-missing");
            var id = Require.Id((string)context.SharedVariables[Prefix + "record"]);
            Require.That(target.Id == id && context.PrimaryEntityId == id, "created-record-disagrees");
            var actual = store.Read(target.LogicalName, id);
            var fields = ((string)context.SharedVariables[Prefix + "fields"]).Split(',');
            Require.That(Fingerprint(actual, fields) == (string)context.SharedVariables[Prefix + "fingerprint"]
                && AuthorityRules.Reference(actual, "createdby", "systemuser").Id == context.UserId,
                "created-content-or-actual-caller-disagrees");
            AuthorityRules.RequireNoDelegation(actual);
            Require.That(actual.Contains("createdon") && actual["createdon"] is DateTime,
                "native-creation-time-required");
            var created = DateTime.SpecifyKind((DateTime)actual["createdon"], DateTimeKind.Utc);
            Require.That(created <= DateTime.UtcNow && DateTime.UtcNow - created <= TimeSpan.FromMinutes(15),
                "native-creation-time-unexpected");
            if (target.LogicalName == AuthorityRules.Scope)
            {
                var source = policy.Source(AuthorityRules.Text(actual, "cap_sourcebotid"));
                Require.That(Require.Id((string)context.SharedVariables[Prefix + "head"]) == source.HeadId,
                    "preoperation-head-disagrees");
                var patch = new Entity(AuthorityRules.Head, source.HeadId)
                {
                    RowVersion = (string)context.SharedVariables[Prefix + "headversion"]
                };
                patch["cap_currentscopeid"] = actual.Id.ToString("D");
                patch["cap_currentscopeversion"] = AuthorityRules.Number(actual, "cap_scopeversion");
                HeadUpdate(context, control, patch);
            }
        }

        internal static void AcquireHead(IPluginExecutionContext context, SourcePolicy source,
            IOrganizationService control, IAuthorityStore store, AuthorityRules rules)
        {
            var head = store.Read(AuthorityRules.Head, source.HeadId);
            rules.ValidateHead(head, source);
            var patch = new Entity(AuthorityRules.Head, source.HeadId)
            { RowVersion = AuthorityRules.Version(head) };
            patch["cap_locktoken"] = Guid.NewGuid().ToString("D");
            HeadUpdate(context, control, patch);
            var locked = store.Read(AuthorityRules.Head, source.HeadId);
            rules.ValidateHead(locked, source);
            Require.That(AuthorityRules.Text(locked, "cap_locktoken") == (string)patch["cap_locktoken"],
                "head-lock-readback-disagrees");
            context.SharedVariables[Prefix + "head"] = source.HeadId.ToString("D");
            context.SharedVariables[Prefix + "headversion"] = AuthorityRules.Version(locked);
        }

        private static void HeadUpdate(IPluginExecutionContext context, IOrganizationService control, Entity patch)
        {
            Require.That(context.IsInTransaction, "ambient-transaction-required");
            context.SharedVariables[Prefix + "internalhead"] = patch.Id.ToString("D");
            context.SharedVariables[Prefix + "internalfields"] = string.Join(",",
                patch.Attributes.Keys.OrderBy(k => k, StringComparer.Ordinal));
            // No ExecuteTransaction, HTTP call, retry or catch-and-continue: this joins the existing pipeline.
            control.Execute(new UpdateRequest
            { Target = patch, ConcurrencyBehavior = ConcurrencyBehavior.IfRowVersionMatches });
            context.SharedVariables.Remove(Prefix + "internalhead");
            context.SharedVariables.Remove(Prefix + "internalfields");
        }

        private void ObservationPre(IPluginExecutionContext context, Entity target,
            IOrganizationService control, IAuthorityStore store, AuthorityRules rules)
        {
            Require.That(context.UserId == policy.Collector.UserId, "only-configured-collector");
            rules.ValidatePrincipal(store.Read("systemuser", context.UserId), policy.Collector,
                policy.Collector.ApplicationId == Guid.Empty);
            var source = policy.Sources.SingleOrDefault(s => s.ObservationId == target.Id);
            Require.That(source != null, "only-canonical-observation-update");
            var allowed = new HashSet<string> { "cap_name", "cap_tenantid", "cap_environmentid",
                "cap_sourcebotid", "cap_sourceschema", "cap_sourcehash", "cap_metadatajson",
                "cap_observedat", "cap_reviewstate", "cap_sourceetag" };
            Require.That(target.Attributes.Keys.All(allowed.Contains), "collector-protected-or-unknown-column");
            AcquireHead(context, source!, control, store, rules);
            var previous = store.Read(AuthorityRules.Observation, target.Id);
            var merged = new Entity(previous.LogicalName, previous.Id);
            foreach (var entry in previous.Attributes) merged[entry.Key] = entry.Value;
            foreach (var entry in target.Attributes) merged[entry.Key] = entry.Value;
            rules.ValidateObservation(merged, source!, DateTime.UtcNow);
            var head = store.Read(AuthorityRules.Head, source!.HeadId);
            if (head.Contains("cap_sourceetag"))
            {
                var prior = AuthorityRules.Text(head, "cap_sourceetag");
                var next = AuthorityRules.Text(merged, "cap_sourceetag");
                Require.That(ETagNumber(next) >= ETagNumber(prior), "source-etag-regression");
                Require.That(next != prior || AuthorityRules.Text(head, "cap_sourcehash")
                    == AuthorityRules.Text(merged, "cap_sourcehash"), "same-etag-changed-metadata");
            }
            if (previous.Contains("cap_observedat"))
                Require.That((DateTime)merged["cap_observedat"] >= (DateTime)previous["cap_observedat"],
                    "observation-time-regression");
            context.SharedVariables[Prefix + "observationfingerprint"] =
                Fingerprint(merged, allowed.Where(merged.Contains));
            context.SharedVariables[Prefix + "observationfields"] =
                string.Join(",", allowed.Where(merged.Contains).OrderBy(k => k, StringComparer.Ordinal));
        }

        private void ObservationPost(IPluginExecutionContext context, Entity target,
            IOrganizationService control, IAuthorityStore store, AuthorityRules rules)
        {
            Require.That(context.UserId == policy.Collector.UserId
                && context.SharedVariables.Contains(Prefix + "observationfingerprint")
                && context.SharedVariables.Contains(Prefix + "observationfields")
                && context.SharedVariables.Contains(Prefix + "headversion"),
                "collector-preoperation-proof-missing");
            var source = policy.Sources.Single(s => s.ObservationId == target.Id);
            var actual = store.Read(AuthorityRules.Observation, target.Id);
            rules.ValidateObservation(actual, source, DateTime.UtcNow);
            Require.That(Fingerprint(actual,
                ((string)context.SharedVariables[Prefix + "observationfields"]).Split(','))
                == (string)context.SharedVariables[Prefix + "observationfingerprint"],
                "canonical-source-changed-after-validation");
            var head = store.Read(AuthorityRules.Head, source.HeadId);
            var changed = head.GetAttributeValue<string>("cap_sourcehash") != AuthorityRules.Text(actual, "cap_sourcehash")
                || head.GetAttributeValue<string>("cap_sourceetag") != AuthorityRules.Text(actual, "cap_sourceetag");
            var revision = head.GetAttributeValue<int>("cap_canonicalrevision");
            Require.That(revision >= 0 && revision < int.MaxValue, "canonical-revision-exhausted");
            var patch = new Entity(AuthorityRules.Head, source.HeadId)
            { RowVersion = (string)context.SharedVariables[Prefix + "headversion"] };
            patch["cap_sourcehash"] = AuthorityRules.Text(actual, "cap_sourcehash");
            patch["cap_sourceetag"] = AuthorityRules.Text(actual, "cap_sourceetag");
            patch["cap_observationrowversion"] = AuthorityRules.Version(actual);
            patch["cap_canonicalrevision"] = changed ? revision + 1 : revision;
            Require.That((int)patch["cap_canonicalrevision"] > 0, "canonical-revision-uninitialized");
            if (changed) patch["cap_currentscopeid"] = null;
            HeadUpdate(context, control, patch);
        }

        private static ulong ETagNumber(string value)
        {
            Require.That(System.Text.RegularExpressions.Regex.IsMatch(value, "^W/\"[1-9][0-9]{0,18}\"$"),
                "invalid-source-etag");
            return ulong.Parse(value.Substring(3, value.Length - 4), CultureInfo.InvariantCulture);
        }

        internal static string Fingerprint(Entity record, IEnumerable<string> fields)
        {
            var values = new Dictionary<string, string> { ["$id"] = record.Id.ToString("D") };
            foreach (var field in fields)
            {
                Require.That(record.Contains(field), "postoperation-field-missing");
                var value = record[field];
                if (value is EntityReference reference)
                    values[field] = reference.LogicalName + ":" + reference.Id.ToString("D");
                else if (value is OptionSetValue choice)
                    values[field] = choice.Value.ToString(CultureInfo.InvariantCulture);
                else if (value is DateTime time)
                    values[field] = DateTime.SpecifyKind(time, DateTimeKind.Utc).ToString("O", CultureInfo.InvariantCulture);
                else if (value is string || value is int || value is Guid)
                    values[field] = Convert.ToString(value, CultureInfo.InvariantCulture)!;
                else throw new HoldException("unsupported-postoperation-value");
            }
            return CanonicalJson.Hash(CanonicalJson.Object(values));
        }
    }

    public sealed class AuthorityMutationGuard : IPlugin
    {
        private readonly AuthorityPolicy policy;
        public AuthorityMutationGuard(string unsecureConfiguration, string secureConfiguration)
        {
            Require.That(string.IsNullOrWhiteSpace(unsecureConfiguration), "unsecure-policy-not-supported");
            policy = AuthorityPolicy.Parse(secureConfiguration);
        }

        internal AuthorityMutationGuard(AuthorityPolicy policy) { this.policy = policy; }

        public void Execute(IServiceProvider provider)
        {
            try
            {
                var context = (IPluginExecutionContext)provider.GetService(typeof(IPluginExecutionContext))!;
                var parent = context.ParentContext;
                Require.That(context.OrganizationId == policy.OrganizationId && context.Mode == 0
                    && context.IsInTransaction && context.Stage == 20
                    && context.PrimaryEntityName == AuthorityRules.Head && context.MessageName == "Update"
                    && context.UserId == policy.Control.UserId && context.Depth == 2
                    && parent != null && parent.IsInTransaction && parent.Mode == 0
                    && parent.UserId == parent.InitiatingUserId
                    && context.InitiatingUserId == parent.InitiatingUserId
                    && parent.OwningExtension != null
                    && parent.SharedVariables.Contains(AuthorityPlugin.Prefix + "internalhead")
                    && parent.SharedVariables.Contains(AuthorityPlugin.Prefix + "internalfields"),
                    "immutable-history-or-unsupported-write-path");
                var participant = policy.ParticipantStepIds.Contains(parent!.OwningExtension!.Id)
                    && ((parent.MessageName == "Create"
                        && AuthorityRules.AuthorityTables.Contains(parent.PrimaryEntityName))
                        || (parent.MessageName == "Update"
                            && parent.PrimaryEntityName == AuthorityRules.Observation));
                var reuse = parent.MessageName == ReusePolicy.MessageName
                    ? ReuseDecisionPlugin.ReadRequest(parent, policy) : null;
                Require.That(participant || reuse != null, "immutable-history-or-unsupported-write-path");
                var target = context.InputParameters["Target"] as Entity;
                Require.That(target != null && target.LogicalName == AuthorityRules.Head
                    && target.Id.ToString("D") == (string)parent!.SharedVariables[AuthorityPlugin.Prefix + "internalhead"]
                    && policy.Sources.Any(s => s.HeadId == target.Id)
                    && (reuse == null || reuse.Source.HeadId == target.Id)
                    && string.Join(",", target.Attributes.Keys.OrderBy(k => k, StringComparer.Ordinal))
                        == (string)parent.SharedVariables[AuthorityPlugin.Prefix + "internalfields"],
                    "internal-control-update-binding");
                var permitted = new HashSet<string> { "cap_locktoken" };
                if (parent!.Stage == 40 && parent.PrimaryEntityName == AuthorityRules.Scope)
                    permitted = new HashSet<string> { "cap_currentscopeid", "cap_currentscopeversion" };
                if (parent.Stage == 40 && parent.PrimaryEntityName == AuthorityRules.Observation)
                    permitted = new HashSet<string> { "cap_sourcehash", "cap_sourceetag",
                        "cap_observationrowversion", "cap_canonicalrevision", "cap_currentscopeid" };
                Require.That(target!.Attributes.Count > 0
                    && target.Attributes.Keys.All(permitted.Contains), "control-update-columns");
                if (reuse != null)
                    Require.That(target.Attributes.Count == 1 && target.Contains("cap_locktoken")
                        && target["cap_locktoken"] is string
                        && Require.Id((string)target["cap_locktoken"]) != Guid.Empty,
                        "reuse-locktoken-only");
                AuthorityRules.Version(target);
            }
            catch (Exception error)
            {
                throw new InvalidPluginExecutionException(error is HoldException
                    ? error.Message : "HOLD: unsupported-write-path");
            }
        }
    }
}
