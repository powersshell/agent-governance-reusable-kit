using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using Microsoft.Xrm.Sdk;

namespace Capstone.NativeAuthority
{
    internal enum DecisionBasis { HumanBoard, StandingPolicy }
    internal enum PolicyApprovalState { Unknown, Approved, Withdrawn }
    internal enum ReviewState { Unknown, Clear, Hold, Conflict, BoardRequired }

    internal sealed class DecisionReference
    {
        internal DecisionBasis Basis { get; private set; }
        internal Guid SourceId { get; private set; }
        internal Guid AuthorityId { get; private set; }
        internal Guid ScopeId { get; private set; }
        internal Guid SponsorId { get; private set; }

        private DecisionReference() { }
        internal static DecisionReference Board(Guid source, Guid board)
            => new DecisionReference { Basis = DecisionBasis.HumanBoard, SourceId = source, AuthorityId = board };
        internal static DecisionReference Policy(Guid source, Guid authorization, Guid scope, Guid sponsor)
            => new DecisionReference { Basis = DecisionBasis.StandingPolicy, SourceId = source,
                AuthorityId = authorization, ScopeId = scope, SponsorId = sponsor };
    }

    internal sealed class AuthorityDecision
    {
        internal string Basis { get; }
        internal string PolicyRevision { get; }
        internal Guid AuthorityId { get; }
        internal string AuthorityRowVersion { get; }
        internal Guid EvaluatorId { get; }
        internal string EvidenceHash { get; }
        internal DateTime EvidenceExpiresAtUtc { get; }
        internal string? EvidenceJson { get; }

        internal AuthorityDecision(string basis, string revision, Guid id, string version,
            Guid evaluator, string evidence, DateTime expires, string? evidenceJson = null)
        {
            Basis = basis; PolicyRevision = revision; AuthorityId = id;
            AuthorityRowVersion = version; EvaluatorId = evaluator; EvidenceHash = evidence;
            EvidenceExpiresAtUtc = expires;
            EvidenceJson = evidenceJson;
        }
    }

    // Local contract only. No native adapter, secure-policy parser or action exposes this trust.
    internal sealed class StandingPolicyTrust
    {
        internal Guid AuthorizationId { get; set; }
        internal string Revision { get; set; } = "";
        internal Principal PolicyOwner { get; set; } = new Principal();
        internal Principal RuntimeIdentity { get; set; } = new Principal();
        internal string Destination { get; set; } = "";
    }

    internal sealed class PolicySnapshot
    {
        internal Guid AuthorizationId { get; set; }
        internal string AuthorizationRowVersion { get; set; } = "";
        internal string Revision { get; set; } = "";
        internal PolicyApprovalState Approval { get; set; }
        internal Guid ApprovedBy { get; set; }
        internal DateTime ApprovedAtUtc { get; set; }
        internal DateTime EffectiveAtUtc { get; set; }
        internal DateTime ExpiresAtUtc { get; set; }
        internal Guid ScopeId { get; set; }
        internal string ScopeRowVersion { get; set; } = "";
        internal Guid SponsorId { get; set; }
        internal string SponsorRowVersion { get; set; } = "";
        internal string ScopeEvidenceHash { get; set; } = "";
        internal string HeadRowVersion { get; set; } = "";
        internal string ObservationRowVersion { get; set; } = "";
        internal DateTime ObservedAtUtc { get; set; }
        internal string SourceManifestHash { get; set; } = "";
        internal string ComponentManifestHash { get; set; } = "";
        internal string ProfileJson { get; set; } = "";
        internal string ProfileHash { get; set; } = "";
        internal ReviewState Review { get; set; }
    }

    // Implementations must read authenticated current approval, full source/component coverage,
    // and all holds/conflicts in the same serialized authority evaluation; never accept caller JSON.
    internal interface IPolicyDecisionStore : IAuthorityStore
    {
        PolicySnapshot ReadPolicySnapshot(Guid authorizationId, Guid scopeId);
    }

    internal sealed class AuthorityDecisionRules
    {
        private readonly AuthorityPolicy policy;
        private readonly StandingPolicyTrust? trust;
        internal AuthorityDecisionRules(AuthorityPolicy policy, StandingPolicyTrust? trust = null)
        { this.policy = policy; this.trust = trust; }

        internal AuthorityDecision Evaluate(DecisionReference reference, Guid actualCaller,
            IAuthorityStore store, DateTime now)
        {
            Require.That(now.Kind == DateTimeKind.Utc && reference.AuthorityId != Guid.Empty,
                "decision-identifier-and-utc-required");
            var source = policy.Source(reference.SourceId.ToString("D"));
            var caller = policy.Reuse?.Callers.SingleOrDefault(c =>
                c.SourceBotId == source.BotId && c.Principal.UserId == actualCaller);
            Require.That(caller != null, "decision-evaluator-not-authorized");
            var rules = new AuthorityRules(policy);
            rules.ValidatePrincipal(store.Read("systemuser", actualCaller), caller!.Principal, false);
            if (reference.Basis == DecisionBasis.HumanBoard)
            {
                var board = store.Read(AuthorityRules.Board, reference.AuthorityId);
                Require.That(AuthorityRules.Text(board, "cap_sourcebotid") == source.BotId.ToString("D"),
                    "decision-source-disagrees");
                rules.RequireEligible(board, store, now);
                var observed = store.Read(AuthorityRules.Observation, source.ObservationId);
                return new AuthorityDecision("human_board", policy.Revision, board.Id,
                    AuthorityRules.Version(board), actualCaller, AuthorityRules.Text(board, "cap_evidencehash"),
                    DateTime.SpecifyKind((DateTime)observed["cap_observedat"], DateTimeKind.Utc).AddMinutes(15));
            }
            Require.That(reference.Basis == DecisionBasis.StandingPolicy && trust != null
                && store is IPolicyDecisionStore, "standing-policy-not-configured");
            var scope = store.Read(AuthorityRules.Scope, reference.ScopeId);
            var sponsor = store.Read(AuthorityRules.Sponsor, reference.SponsorId);
            Require.That(AuthorityRules.Text(scope, "cap_sourcebotid") == source.BotId.ToString("D"),
                "decision-source-disagrees");
            rules.RequireAcceptedScope(scope, sponsor, store, now);
            var snapshot = ((IPolicyDecisionStore)store).ReadPolicySnapshot(reference.AuthorityId, scope.Id);
            Require.That(snapshot != null, "policy-snapshot-unresolved");
            var t = trust!;
            var s = snapshot!;
            Require.That(t.AuthorizationId != Guid.Empty && t.AuthorizationId == reference.AuthorityId
                && s.AuthorizationId == t.AuthorizationId && !string.IsNullOrWhiteSpace(t.Revision)
                && t.Revision.Length <= 80 && s.Revision == t.Revision
                && s.Approval == PolicyApprovalState.Approved
                && IsVersion(s.AuthorizationRowVersion), "current-authorized-policy-required");
            Require.That(s.ApprovedBy == t.PolicyOwner.UserId, "independent-policy-owner-required");
            RequirePolicyOwner(t.PolicyOwner, s.ApprovedBy, store);
            Require.That(s.ApprovedAtUtc.Kind == DateTimeKind.Utc
                && s.EffectiveAtUtc.Kind == DateTimeKind.Utc && s.ExpiresAtUtc.Kind == DateTimeKind.Utc
                && s.ApprovedAtUtc <= s.EffectiveAtUtc && s.EffectiveAtUtc <= now && now < s.ExpiresAtUtc
                && s.ObservedAtUtc.Kind == DateTimeKind.Utc && s.ObservedAtUtc <= now
                && now - s.ObservedAtUtc <= TimeSpan.FromMinutes(15), "policy-or-component-evidence-expired");
            var head = store.Read(AuthorityRules.Head, source.HeadId);
            var observation = store.Read(AuthorityRules.Observation, source.ObservationId);
            rules.RequireCurrent(head, observation, source, now);
            rules.RequireAcceptedScope(scope, sponsor, store, now);
            Require.That(s.ScopeId == scope.Id && s.ScopeRowVersion == AuthorityRules.Version(scope)
                && s.SponsorId == sponsor.Id && s.SponsorRowVersion == AuthorityRules.Version(sponsor)
                && s.ScopeRowVersion == AuthorityRules.Version(store.Read(AuthorityRules.Scope, scope.Id))
                && s.SponsorRowVersion == AuthorityRules.Version(store.Read(AuthorityRules.Sponsor, sponsor.Id))
                && s.ScopeEvidenceHash == AuthorityRules.Text(scope, "cap_evidencehash")
                && s.HeadRowVersion == AuthorityRules.Version(head)
                && s.ObservationRowVersion == AuthorityRules.Version(observation),
                "policy-evidence-not-current-exact-scope");
            Require.That(s.Review == ReviewState.Clear, "hold-conflict-or-board-review-required");
            Require.That(IsHash(s.SourceManifestHash) && IsHash(s.ComponentManifestHash)
                && IsHash(s.ProfileHash), "complete-source-component-evidence-required");
            var profile = CanonicalJson.Parse(s.ProfileJson);
            CanonicalJson.Properties(profile, "rule", "purpose", "audience", "data", "actions", "claims",
                "people_decisions", "runtime_user", "runtime_object", "runtime_application", "destination");
            Require.That(CanonicalJson.Hash(CanonicalJson.Canonical(profile)) == s.ProfileHash,
                "policy-profile-hash-disagrees");
            var required = CanonicalJson.Parse(FixedRuleDefinition);
            Require.That(required.Elements().All(p => CanonicalJson.Text(profile, p.Name.LocalName) == p.Value),
                "outside-standing-policy-board-required");
            Require.That(t.RuntimeIdentity.UserId != Guid.Empty && t.RuntimeIdentity.ObjectId != Guid.Empty
                && t.RuntimeIdentity.ApplicationId != Guid.Empty
                && !string.IsNullOrWhiteSpace(t.Destination) && t.Destination.Length <= 200
                && CanonicalJson.Text(profile, "runtime_user") == t.RuntimeIdentity.UserId.ToString("D")
                && CanonicalJson.Text(profile, "runtime_object") == t.RuntimeIdentity.ObjectId.ToString("D")
                && CanonicalJson.Text(profile, "runtime_application") == t.RuntimeIdentity.ApplicationId.ToString("D")
                && CanonicalJson.Text(profile, "destination") == t.Destination,
                "policy-identity-or-destination-not-permitted");
            rules.ValidatePrincipal(store.Read("systemuser", t.RuntimeIdentity.UserId), t.RuntimeIdentity, false);
            var evidence = CanonicalJson.Object(new Dictionary<string, string>
            {
                ["scope"] = s.ScopeEvidenceHash, ["source_manifest"] = s.SourceManifestHash,
                ["component_manifest"] = s.ComponentManifestHash, ["profile"] = s.ProfileHash,
                ["authorization"] = s.AuthorizationId.ToString("D"),
                ["authorization_row_version"] = s.AuthorizationRowVersion, ["revision"] = s.Revision,
                ["approved_by"] = s.ApprovedBy.ToString("D"),
                ["approved_at_utc"] = s.ApprovedAtUtc.ToString("O"),
                ["effective_at_utc"] = s.EffectiveAtUtc.ToString("O"),
                ["expires_at_utc"] = s.ExpiresAtUtc.ToString("O"),
                ["observed_at_utc"] = s.ObservedAtUtc.ToString("O"),
                ["source_bot_id"] = source.BotId.ToString("D"),
                ["scope_id"] = scope.Id.ToString("D"), ["sponsor_id"] = sponsor.Id.ToString("D"),
                ["scope_row_version"] = s.ScopeRowVersion, ["sponsor_row_version"] = s.SponsorRowVersion,
                ["head_row_version"] = s.HeadRowVersion, ["observation_row_version"] = s.ObservationRowVersion,
                ["head_id"] = source.HeadId.ToString("D"),
                ["observation_id"] = source.ObservationId.ToString("D"),
                ["source_hash"] = AuthorityRules.Text(observation, "cap_sourcehash"),
                ["source_etag"] = AuthorityRules.Text(observation, "cap_sourceetag"),
                ["source_observed_at_utc"] = DateTime.SpecifyKind(
                    (DateTime)observation["cap_observedat"], DateTimeKind.Utc).ToString("O"),
                ["canonical_revision"] = AuthorityRules.Number(head, "cap_canonicalrevision")
                    .ToString(System.Globalization.CultureInfo.InvariantCulture),
                ["review"] = s.Review.ToString()
            });
            var expires = new[] { s.ExpiresAtUtc, s.ObservedAtUtc.AddMinutes(15),
                DateTime.SpecifyKind((DateTime)observation["cap_observedat"], DateTimeKind.Utc).AddMinutes(15) }.Min();
            Require.That(now < expires, "policy-evidence-expired");
            return new AuthorityDecision("standing_policy", s.Revision, s.AuthorizationId,
                s.AuthorizationRowVersion, actualCaller, CanonicalJson.Hash(evidence), expires, evidence);
        }

        internal static string FixedRuleDefinition => CanonicalJson.Object(new Dictionary<string, string>
        {
            ["rule"] = "internal-approved-product-facts-v1", ["purpose"] = "product-facts-retrieval",
            ["audience"] = "internal", ["data"] = "approved-public-or-synthetic-nonpersonal",
            ["actions"] = "retrieve-and-cite", ["claims"] = "approved-wording-only",
            ["people_decisions"] = "none"
        });

        internal void RequirePolicyOwner(Principal owner, Guid actualCaller, IAuthorityStore store)
        {
            Require.That(actualCaller == owner.UserId, "independent-policy-owner-required");
            ValidatePolicyOwner(owner, store);
        }

        internal void ValidatePolicyOwner(Principal owner, IAuthorityStore store)
        {
            Require.That(owner.UserId != Guid.Empty && owner.ObjectId != Guid.Empty
                && owner.ApplicationId == Guid.Empty
                && policy.Sources.SelectMany(p => p.Makers.Concat(new[] { p.Sponsor }))
                    .Concat(new[] { policy.Control, policy.Collector })
                    .Concat(policy.Reuse?.Callers.Select(p => p.Principal) ?? Enumerable.Empty<Principal>())
                    .All(p => p.UserId != owner.UserId && p.ObjectId != owner.ObjectId),
                "independent-policy-owner-required");
            new AuthorityRules(policy).ValidatePrincipal(store.Read("systemuser", owner.UserId), owner, true);
        }

        private static bool IsVersion(string value) => value != null
            && Regex.IsMatch(value, "^[1-9][0-9]{0,18}\\z");
        private static bool IsHash(string value) => value != null
            && Regex.IsMatch(value, "^[a-f0-9]{64}\\z");
    }
}
