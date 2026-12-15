using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;
using Microsoft.Xrm.Sdk;

namespace Capstone.NativeAuthority
{
    public interface IAuthorityStore
    {
        Entity Read(string table, Guid id);
    }

    public sealed class PreparedAuthority
    {
        public Guid RecordId { get; set; }
        public Guid CallerId { get; set; }
        public Guid HeadId { get; set; }
        public string Table { get; set; } = "";
    }

    public sealed class AuthorityRules
    {
        public const string Scope = "cap_businessscopeversion";
        public const string Sponsor = "cap_sponsorattestation";
        public const string Board = "cap_boarddecision";
        public const string Head = "cap_authorityhead";
        public const string Observation = "cap_governanceobservation";
        public static readonly string[] AuthorityTables = { Scope, Sponsor, Board };
        private readonly AuthorityPolicy policy;

        public AuthorityRules(AuthorityPolicy policy) { this.policy = policy; }

        public static string Text(Entity row, string name, int maximum = 32000)
        {
            var value = row.Contains(name) ? row[name] as string : null;
            Require.That(!string.IsNullOrWhiteSpace(value) && value!.Length <= maximum,
                "missing-or-invalid-" + name);
            return value!;
        }

        public static int Number(Entity row, string name)
        {
            Require.That(row.Contains(name) && row[name] is int && (int)row[name] > 0,
                "missing-or-invalid-" + name);
            return (int)row[name];
        }

        public static EntityReference Reference(Entity row, string name, string table)
        {
            var value = row.GetAttributeValue<EntityReference>(name);
            Require.That(value != null && value.Id != Guid.Empty && value.LogicalName == table,
                "missing-or-invalid-" + name);
            return value!;
        }

        public static string Version(Entity row)
        {
            Require.That(row.RowVersion != null && Regex.IsMatch(row.RowVersion, "^[1-9][0-9]{0,18}$"),
                "rowversion-unresolved");
            return row.RowVersion!;
        }

        public void ValidatePrincipal(Entity user, Principal expected, bool human)
        {
            Require.That(user.Id == expected.UserId && user.Id != policy.SetupAdminId
                && user.GetAttributeValue<Guid>("azureactivedirectoryobjectid") == expected.ObjectId
                && user.Contains("isdisabled") && user["isdisabled"] is bool
                && !(bool)user["isdisabled"]
                && Reference(user, "businessunitid", "businessunit").Id == policy.BusinessUnitId,
                "principal-identity-or-business-unit");
            var application = user.GetAttributeValue<Guid>("applicationid");
            Require.That(application == expected.ApplicationId
                && (!human || application == Guid.Empty), "application-cannot-attest");
            Require.That(user.GetAttributeValue<OptionSetValue>("accessmode")?.Value
                == (human ? 0 : 4), "unsupported-principal-access-mode");
        }

        public void ValidateHead(Entity head, SourcePolicy source)
        {
            Require.That(head.Id == source.HeadId
                && Text(head, "cap_sourcebotid") == source.BotId.ToString("D")
                && Text(head, "cap_tenantid") == AuthorityPolicy.Tenant
                && Text(head, "cap_environmentid") == policy.EnvironmentId.ToString("D")
                && Text(head, "cap_observationid") == source.ObservationId.ToString("D")
                && Reference(head, "ownerid", "systemuser").Id == policy.Control.UserId,
                "head-binding-or-control-owner");
            Require.That(head.Contains("cap_currentscopeversion")
                && head["cap_currentscopeversion"] is int && (int)head["cap_currentscopeversion"] >= 0
                && head.Contains("cap_canonicalrevision")
                && head["cap_canonicalrevision"] is int && (int)head["cap_canonicalrevision"] >= 0,
                "head-counters-uninitialized");
            Version(head);
        }

        public void ValidateObservation(Entity observation, SourcePolicy source, DateTime now)
        {
            Require.That(observation.Id == source.ObservationId
                && Text(observation, "cap_tenantid") == AuthorityPolicy.Tenant
                && Text(observation, "cap_environmentid") == policy.EnvironmentId.ToString("D")
                && Text(observation, "cap_sourcebotid") == source.BotId.ToString("D"),
                "canonical-observation-binding");
            Require.That(observation.Contains("cap_observedat")
                && observation["cap_observedat"] is DateTime, "observation-time-required");
            var observed = DateTime.SpecifyKind((DateTime)observation["cap_observedat"], DateTimeKind.Utc);
            Require.That(((DateTime)observation["cap_observedat"]).Kind != DateTimeKind.Local
                && now.Kind == DateTimeKind.Utc && observed <= now
                && now - observed <= TimeSpan.FromMinutes(15), "canonical-evidence-stale-or-future");
            var metadata = CanonicalJson.Parse(Text(observation, "cap_metadatajson", 16000));
            CanonicalJson.Properties(metadata, "botid", "name", "schemaname", "_ownerid_value",
                "authenticationmode", "authenticationtrigger", "accesscontrolpolicy",
                "authorizedsecuritygroupids", "publishedon");
            Require.That(CanonicalJson.Text(metadata, "botid") == source.BotId.ToString("D")
                && CanonicalJson.Text(metadata, "schemaname") == Text(observation, "cap_sourceschema")
                && !string.IsNullOrWhiteSpace(CanonicalJson.Text(metadata, "name"))
                && CanonicalJson.Text(metadata, "name").Length <= 160
                && CanonicalJson.Text(metadata, "schemaname").Length <= 160,
                "canonical-metadata-identity");
            Require.Id(CanonicalJson.Text(metadata, "_ownerid_value"));
            foreach (var field in new[] { "authenticationmode", "authenticationtrigger", "accesscontrolpolicy" })
                Require.That(CanonicalJson.Kind(metadata.Element(field)!) == "number"
                    && int.TryParse(metadata.Element(field)!.Value, out var mode) && mode >= 0,
                    "canonical-authentication-shape");
            foreach (var field in new[] { "authorizedsecuritygroupids", "publishedon" })
                Require.That(CanonicalJson.Kind(metadata.Element(field)!) == "string"
                    || CanonicalJson.Kind(metadata.Element(field)!) == "null", "canonical-optional-string-shape");
            Require.That(Text(observation, "cap_sourcehash", 64)
                == CanonicalJson.Hash(CanonicalJson.Canonical(metadata)), "tampered-metadata-hash");
            Require.That(Regex.IsMatch(Text(observation, "cap_sourceetag", 80),
                "^W/\"[1-9][0-9]{0,18}\"$"), "source-etag-provenance-unresolved");
        }

        public void RequireCurrent(Entity head, Entity observation, SourcePolicy source, DateTime now)
        {
            ValidateHead(head, source);
            ValidateObservation(observation, source, now);
            Require.That(Number(head, "cap_canonicalrevision") > 0
                && Text(head, "cap_sourcehash") == Text(observation, "cap_sourcehash")
                && Text(head, "cap_sourceetag") == Text(observation, "cap_sourceetag")
                && Text(head, "cap_observationrowversion") == Version(observation),
                "head-and-canonical-observation-disagree");
        }

        public PreparedAuthority Prepare(Entity target, Guid caller, IAuthorityStore store, DateTime now)
        {
            Require.That(AuthorityTables.Contains(target.LogicalName), "unsupported-authority-table");
            ValidateInputColumns(target);
            var source = policy.Source(Text(target, "cap_sourcebotid", 36));
            var expectedCaller = target.LogicalName == Scope
                ? source.Makers.SingleOrDefault(p => p.UserId == caller)
                : target.LogicalName == Sponsor ? source.Sponsor : source.Board;
            Require.That(expectedCaller != null && expectedCaller.UserId == caller, "caller-not-nominated");
            ValidatePrincipal(store.Read("systemuser", caller), expectedCaller!, true);
            var head = store.Read(Head, source.HeadId);
            var observation = store.Read(Observation, source.ObservationId);
            RequireCurrent(head, observation, source, now);
            var request = Require.Id(Text(target, "cap_requestid", 36));
            Require.That(target.Id == Guid.Empty || target.Id == request, "request-record-id-disagrees");
            target.Id = request;
            Text(target, "cap_name", 160);
            Require.That(Text(target, "cap_sourceetag") == Text(head, "cap_sourceetag"),
                "expected-source-etag-mismatch");
            Number(target, "cap_scopeversion");
            target["cap_policyrevision"] = policy.Revision;
            target["cap_canonicalrevision"] = Number(head, "cap_canonicalrevision");
            if (target.LogicalName == Scope)
            {
                var previous = head.GetAttributeValue<int>("cap_currentscopeversion");
                Require.That(previous >= 0 && previous < int.MaxValue
                    && Number(target, "cap_scopeversion") == previous + 1, "scope-version-not-next");
                Text(target, "cap_businesspurpose", 4000);
                Text(target, "cap_businessoutcome", 4000);
                Text(target, "cap_successmeasure", 2000);
                Text(target, "cap_usageboundary", 8000);
                ValidateEvidence(target, source, observation, true);
                target["cap_nominatedsponsor"] = source.Sponsor.UserId.ToString("D");
                target["cap_designatedreviewer"] = source.Board.UserId.ToString("D");
                target["cap_evidencehash"] = ScopeHash(target);
            }
            else
            {
                var scopeId = Reference(target, "cap_scopeversionid", Scope).Id;
                var scope = store.Read(Scope, scopeId);
                ValidateScope(scope, head, observation, source);
                Require.That(Text(target, "cap_scoperowversion", 20) == Version(scope)
                    && Number(target, "cap_scopeversion") == Number(scope, "cap_scopeversion"),
                    "expected-scope-rowversion-or-version-mismatch");
                target["cap_evidencehash"] = Text(scope, "cap_evidencehash");
                if (target.LogicalName == Sponsor)
                {
                    Choice(target, "cap_attestation");
                    Text(target, "cap_sponsorconditions", 4000);
                }
                else
                {
                    var sponsor = store.Read(Sponsor,
                        Reference(target, "cap_sponsorattestationid", Sponsor).Id);
                    ValidateSponsor(sponsor, scope, source);
                    Require.That(Text(target, "cap_sponsorrowversion", 20) == Version(sponsor),
                        "expected-sponsor-rowversion-mismatch");
                    Require.That(caller != Reference(scope, "createdby", "systemuser").Id
                        && caller != Reference(sponsor, "createdby", "systemuser").Id,
                        "board-must-be-independent");
                    Choice(target, "cap_decision");
                    Text(target, "cap_approvalconditions", 8000);
                    Text(target, "cap_decisionrationale", 4000);
                }
            }
            return new PreparedAuthority { RecordId = target.Id, CallerId = caller,
                Table = target.LogicalName, HeadId = source.HeadId };
        }

        private static void Choice(Entity row, string field)
        {
            var value = row.GetAttributeValue<OptionSetValue>(field)?.Value;
            Require.That(value == 100000000 || value == 100000001, "explicit-decision-required");
        }

        private void ValidateScope(Entity scope, Entity head, Entity observation, SourcePolicy source)
        {
            Require.That(Require.Id(Text(head, "cap_currentscopeid", 36)) == scope.Id
                && head.GetAttributeValue<int>("cap_currentscopeversion") == Number(scope, "cap_scopeversion"),
                "not-current-scope");
            Bindings(scope, head, source);
            ValidateEvidence(scope, source, observation, false);
            Require.That(Text(scope, "cap_evidencehash") == ScopeHash(scope)
                && Text(scope, "cap_nominatedsponsor") == source.Sponsor.UserId.ToString("D")
                && Text(scope, "cap_designatedreviewer") == source.Board.UserId.ToString("D")
                && source.Makers.Any(p => p.UserId == Reference(scope, "createdby", "systemuser").Id),
                "scope-content-or-nomination-tampered");
            Version(scope);
            RequireNoDelegation(scope);
        }

        private void Bindings(Entity record, Entity canonical, SourcePolicy source)
        {
            Require.That(Text(record, "cap_sourcebotid") == source.BotId.ToString("D")
                && Text(record, "cap_sourceetag") == Text(canonical, "cap_sourceetag")
                && Number(record, "cap_canonicalrevision") == Number(canonical, "cap_canonicalrevision")
                && Text(record, "cap_policyrevision") == policy.Revision, "source-or-policy-binding-changed");
        }

        private void ValidateSponsor(Entity sponsor, Entity scope, SourcePolicy source)
        {
            Bindings(sponsor, scope, source);
            Require.That(Reference(sponsor, "cap_scopeversionid", Scope).Id == scope.Id
                && Text(sponsor, "cap_scoperowversion") == Version(scope)
                && Number(sponsor, "cap_scopeversion") == Number(scope, "cap_scopeversion")
                && Text(sponsor, "cap_evidencehash") == Text(scope, "cap_evidencehash")
                && Reference(sponsor, "createdby", "systemuser").Id == source.Sponsor.UserId
                && sponsor.GetAttributeValue<OptionSetValue>("cap_attestation")?.Value == 100000000,
                "sponsor-not-accepted-or-cross-record");
            Text(sponsor, "cap_sponsorconditions", 4000);
            Version(sponsor);
            RequireNoDelegation(sponsor);
        }

        public void RequireEligible(Entity board, IAuthorityStore store, DateTime now)
        {
            if (board == null) throw new HoldException("board-identifier-required");
            Require.That(board.LogicalName == Board && board.Id != Guid.Empty,
                "board-identifier-required");
            board = store.Read(Board, board.Id);
            var source = policy.Source(Text(board, "cap_sourcebotid"));
            var head = store.Read(Head, source.HeadId);
            var observation = store.Read(Observation, source.ObservationId);
            RequireCurrent(head, observation, source, now);
            var scope = store.Read(Scope, Reference(board, "cap_scopeversionid", Scope).Id);
            ValidateScope(scope, head, observation, source);
            var sponsor = store.Read(Sponsor, Reference(board, "cap_sponsorattestationid", Sponsor).Id);
            ValidateSponsor(sponsor, scope, source);
            Bindings(board, scope, source);
            Require.That(Text(board, "cap_scoperowversion") == Version(scope)
                && Text(board, "cap_sponsorrowversion") == Version(sponsor)
                && Number(board, "cap_scopeversion") == Number(scope, "cap_scopeversion")
                && Text(board, "cap_evidencehash") == Text(scope, "cap_evidencehash")
                && board.GetAttributeValue<OptionSetValue>("cap_decision")?.Value == 100000000
                && Reference(board, "createdby", "systemuser").Id == source.Board.UserId,
                "board-not-approved-or-cross-record");
            RequireNoDelegation(board);
            Text(board, "cap_approvalconditions", 8000);
            Text(board, "cap_decisionrationale", 4000);
            Version(board);
            ValidatePrincipal(store.Read("systemuser", source.Sponsor.UserId), source.Sponsor, true);
            ValidatePrincipal(store.Read("systemuser", source.Board.UserId), source.Board, true);
        }

        internal void RequireAcceptedScope(Entity scope, Entity sponsor, IAuthorityStore store, DateTime now)
        {
            var source = policy.Source(Text(scope, "cap_sourcebotid"));
            var head = store.Read(Head, source.HeadId);
            var observation = store.Read(Observation, source.ObservationId);
            RequireCurrent(head, observation, source, now);
            ValidateScope(scope, head, observation, source);
            ValidateSponsor(sponsor, scope, source);
            ValidatePrincipal(store.Read("systemuser", source.Sponsor.UserId), source.Sponsor, true);
            var maker = source.Makers.Single(p =>
                p.UserId == Reference(scope, "createdby", "systemuser").Id);
            ValidatePrincipal(store.Read("systemuser", maker.UserId), maker, true);
        }

        public static void RequireNoDelegation(Entity row)
        {
            Require.That(row.GetAttributeValue<EntityReference>("createdonbehalfby") == null
                && Reference(row, "ownerid", "systemuser").Id
                    == Reference(row, "createdby", "systemuser").Id, "delegated-or-transferred-record");
        }

        public static string ScopeHash(Entity scope)
        {
            var names = new[] { "cap_sourcebotid", "cap_sourceetag", "cap_businesspurpose",
                "cap_businessoutcome", "cap_successmeasure", "cap_usageboundary",
                "cap_policyrevision", "cap_nominatedsponsor", "cap_designatedreviewer" };
            var fields = names.ToDictionary(n => n, n => Text(scope, n));
            fields["scope_id"] = scope.Id.ToString("D");
            fields["cap_scopeversion"] = Number(scope, "cap_scopeversion").ToString(CultureInfo.InvariantCulture);
            fields["cap_canonicalrevision"] = Number(scope, "cap_canonicalrevision").ToString(CultureInfo.InvariantCulture);
            fields["cap_evidencejson"] = CanonicalJson.Canonical(CanonicalJson.Parse(Text(scope, "cap_evidencejson")));
            return CanonicalJson.Hash(CanonicalJson.Object(fields));
        }

        private static void ValidateEvidence(Entity scope, SourcePolicy source, Entity observation, bool exactCurrentRow)
        {
            var json = CanonicalJson.Parse(Text(scope, "cap_evidencejson"));
            CanonicalJson.Properties(json, "schema_version", "items");
            Require.That(CanonicalJson.Kind(json.Element("schema_version")!) == "number"
                && json.Element("schema_version")!.Value == "1"
                && CanonicalJson.Kind(json.Element("items")!) == "array"
                && json.Element("items")!.Elements().Count() == 1, "one-canonical-evidence-reference-required");
            var item = json.Element("items")!.Elements().Single();
            CanonicalJson.Properties(item, "kind", "record_id", "row_version", "sha256");
            var rowVersion = CanonicalJson.Text(item, "row_version");
            Require.That(CanonicalJson.Text(item, "kind") == "governance_observation"
                && CanonicalJson.Text(item, "record_id") == source.ObservationId.ToString("D")
                && CanonicalJson.Text(item, "sha256") == Text(observation, "cap_sourcehash")
                && Regex.IsMatch(rowVersion, "^[1-9][0-9]{0,18}$")
                && (!exactCurrentRow || rowVersion == Version(observation)), "evidence-reference-mismatch");
        }

        public static void ValidateInputColumns(Entity target)
        {
            var allowed = new HashSet<string> { "cap_name", "cap_requestid", "cap_sourcebotid",
                "cap_sourceetag", "cap_scopeversion", target.LogicalName + "id" };
            if (target.LogicalName == Scope)
                allowed.UnionWith(new[] { "cap_businesspurpose", "cap_businessoutcome",
                    "cap_successmeasure", "cap_usageboundary", "cap_evidencejson" });
            else
            {
                allowed.UnionWith(new[] { "cap_scopeversionid", "cap_scoperowversion" });
                if (target.LogicalName == Sponsor)
                    allowed.UnionWith(new[] { "cap_attestation", "cap_sponsorconditions" });
                else allowed.UnionWith(new[] { "cap_sponsorattestationid", "cap_sponsorrowversion",
                    "cap_decision", "cap_approvalconditions", "cap_decisionrationale" });
            }
            Require.That(target.Attributes.Keys.All(allowed.Contains), "client-protected-or-unknown-column");
            if (target.Contains(target.LogicalName + "id"))
                Require.That(target[target.LogicalName + "id"] is Guid
                    && (Guid)target[target.LogicalName + "id"] == target.Id, "primary-id-disagrees");
        }
    }
}
