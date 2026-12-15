using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace Capstone.NativeAuthority
{
    // Local write expectations, NOT a native head reader or a concurrency/uniqueness guarantee.
    // A future writer must resolve these under the head transaction and atomically enforce them,
    // request uniqueness, append-only creation, and the current-revision pointer update.
    internal sealed class PolicyWriteExpectation
    {
        internal Guid SourceId { get; }
        internal Guid HeadId { get; }
        internal string HeadRowVersion { get; }
        internal Guid CurrentRevisionId { get; }
        internal string CurrentRevisionRowVersion { get; }

        internal PolicyWriteExpectation(Guid sourceId, Guid headId, string headRowVersion,
            Guid currentRevisionId, string currentRevisionRowVersion)
        {
            Require.That(sourceId != Guid.Empty && headId != Guid.Empty && IsVersion(headRowVersion)
                && (currentRevisionId == Guid.Empty ? currentRevisionRowVersion == ""
                    : IsVersion(currentRevisionRowVersion)), "policy-write-expectation-required");
            SourceId = sourceId; HeadId = headId; HeadRowVersion = headRowVersion;
            CurrentRevisionId = currentRevisionId; CurrentRevisionRowVersion = currentRevisionRowVersion;
        }

        private static bool IsVersion(string value) => value != null
            && Regex.IsMatch(value, "^[1-9][0-9]{0,18}\\z");
    }

    internal sealed class StandingPolicyRevision
    {
        internal Guid Id { get; }
        internal string TenantId { get; }
        internal Guid EnvironmentId { get; }
        internal Guid SourceId => Expected.SourceId;
        internal Guid HeadId => Expected.HeadId;
        internal int Sequence { get; }
        internal string Revision { get; }
        internal Guid PreviousRevisionId => Expected.CurrentRevisionId;
        internal PolicyApprovalState State { get; }
        internal Guid OwnerUserId { get; }
        internal Guid OwnerObjectId { get; }
        internal DateTime RecordedAtUtc { get; }
        internal DateTime EffectiveAtUtc { get; }
        internal DateTime? ExpiresAtUtc { get; }
        internal string RuleDefinitionJson { get; }
        internal string RuleDefinitionHash { get; }
        internal PolicyWriteExpectation Expected { get; }
        internal Guid RecordedByUserId { get; }
        internal DateTime ApprovedAtUtc { get; }
        internal PolicyAdoptionEvidence? Adoption { get; }

        internal StandingPolicyRevision(Guid id, Guid environmentId, int sequence, string revision,
            PolicyApprovalState state, Principal owner, DateTime recorded, DateTime effective,
            DateTime? expires, PolicyWriteExpectation expected, PolicyAdoptionEvidence? adoption = null,
            Guid recorder = default)
        {
            Id = id; TenantId = AuthorityPolicy.Tenant; EnvironmentId = environmentId;
            Sequence = sequence; Revision = revision; State = state;
            OwnerUserId = owner.UserId; OwnerObjectId = owner.ObjectId;
            RecordedAtUtc = recorded; EffectiveAtUtc = effective; ExpiresAtUtc = expires;
            RuleDefinitionJson = AuthorityDecisionRules.FixedRuleDefinition;
            RuleDefinitionHash = CanonicalJson.Hash(RuleDefinitionJson);
            Expected = expected;
            Adoption = adoption;
            RecordedByUserId = adoption == null ? owner.UserId : recorder;
            ApprovedAtUtc = adoption == null ? recorded : adoption.Response.RespondedAtUtc;
        }
    }

    internal sealed class PolicyEvaluationReceipt
    {
        internal Guid RequestId { get; }
        internal string TenantId { get; }
        internal Guid EnvironmentId { get; }
        internal Guid SourceId => Expected.SourceId;
        internal Guid PolicyRevisionId { get; }
        internal string PolicyRevision { get; }
        internal Guid EvaluatorUserId { get; }
        internal Guid EvaluatorObjectId { get; }
        internal Guid EvaluatorApplicationId { get; }
        internal DateTime EvaluatedAtUtc { get; }
        internal DateTime ExpiresAtUtc { get; }
        internal string EvidenceJson { get; }
        internal string EvidenceHash { get; }
        internal PolicyWriteExpectation Expected { get; }

        internal PolicyEvaluationReceipt(Guid requestId, Guid environmentId, Principal evaluator,
            DateTime now, AuthorityDecision decision, PolicyWriteExpectation expected)
        {
            RequestId = requestId; TenantId = AuthorityPolicy.Tenant; EnvironmentId = environmentId;
            PolicyRevisionId = decision.AuthorityId; PolicyRevision = decision.PolicyRevision;
            EvaluatorUserId = decision.EvaluatorId; EvaluatorObjectId = evaluator.ObjectId;
            EvaluatorApplicationId = evaluator.ApplicationId;
            EvaluatedAtUtc = now; ExpiresAtUtc = decision.EvidenceExpiresAtUtc;
            EvidenceJson = decision.EvidenceJson!; EvidenceHash = decision.EvidenceHash; Expected = expected;
        }
    }

    // Pure preparation: observedRequestIds is a server-side history input, not a caller payload.
    // Neither it nor Expected claims native currentness. Repeating preparation against the same
    // uncommitted inputs is not persistence; the future atomic writer MUST reject duplicate IDs.
    internal sealed class PolicyRecordPreparation
    {
        private readonly AuthorityPolicy policy;
        private readonly StandingPolicyTrust trust;

        internal PolicyRecordPreparation(AuthorityPolicy policy, StandingPolicyTrust trust)
        { this.policy = policy; this.trust = trust; }

        internal StandingPolicyRevision PrepareRevision(Guid requestId, string revision,
            PolicyApprovalState state, Guid actualCaller, DateTime effectiveAtUtc, DateTime? expiresAtUtc,
            StandingPolicyRevision? previous, PolicyWriteExpectation expected,
            IReadOnlyCollection<Guid> observedRequestIds, IAuthorityStore store, DateTime now)
        {
            new AuthorityDecisionRules(policy).RequirePolicyOwner(trust.PolicyOwner, actualCaller, store);
            return PrepareRevisionCore(requestId, revision, state, effectiveAtUtc, expiresAtUtc,
                previous, expected, observedRequestIds, store, now);
        }

        internal StandingPolicyRevision PrepareReviewedRevision(Guid requestId, Guid actualRecorder,
            PolicyAdoptionEvidence adoption, StandingPolicyRevision? previous, PolicyWriteExpectation expected,
            IReadOnlyCollection<Guid> observedRequestIds, IAuthorityStore store, DateTime now)
        {
            Require.That(actualRecorder == policy.Control.UserId, "policy-recorder-not-authorized");
            var rules = new AuthorityRules(policy);
            rules.ValidatePrincipal(store.Read("systemuser", actualRecorder), policy.Control, false);
            new AuthorityDecisionRules(policy).ValidatePolicyOwner(trust.PolicyOwner, store);
            var packet = adoption.Packet;
            Require.That(packet.RequestId == requestId && packet.SourceId == expected.SourceId
                && packet.HeadId == expected.HeadId && packet.PreviousRevisionId == expected.CurrentRevisionId
                && packet.ReviewerObjectId == trust.PolicyOwner.ObjectId
                && packet.ProfileHash == CanonicalJson.Hash(PolicyReviewPacket.ProfileJson(trust))
                && adoption.Response.ReviewerObjectId == trust.PolicyOwner.ObjectId
                && adoption.Response.CompletedAtUtc <= now && now < packet.ReviewDeadlineUtc,
                "policy-reviewed-change-not-current-exact-source");
            Require.That(previous == null || (previous.Adoption != null
                && previous.RecordedByUserId == policy.Control.UserId
                && previous.RecordedAtUtc <= packet.IssuedAtUtc),
                "policy-previous-reviewed-record-required");
            return PrepareRevisionCore(requestId, packet.Revision, packet.Disposition, now,
                packet.PolicyExpiresAtUtc, previous, expected, observedRequestIds, store, now,
                adoption, actualRecorder);
        }

        private StandingPolicyRevision PrepareRevisionCore(Guid requestId, string revision,
            PolicyApprovalState state, DateTime effectiveAtUtc, DateTime? expiresAtUtc,
            StandingPolicyRevision? previous, PolicyWriteExpectation expected,
            IReadOnlyCollection<Guid> observedRequestIds, IAuthorityStore store, DateTime now,
            PolicyAdoptionEvidence? adoption = null, Guid recorder = default)
        {
            RequireNewRequest(requestId, observedRequestIds, now);
            ValidateHead(expected, store);
            Require.That(!string.IsNullOrWhiteSpace(revision) && revision.Length <= 80
                && (state == PolicyApprovalState.Approved || state == PolicyApprovalState.Withdrawn),
                "explicit-policy-revision-and-state-required");
            Require.That(effectiveAtUtc.Kind == DateTimeKind.Utc && effectiveAtUtc >= now
                && (state == PolicyApprovalState.Approved
                    ? expiresAtUtc.HasValue && expiresAtUtc.Value.Kind == DateTimeKind.Utc
                        && expiresAtUtc.Value > effectiveAtUtc
                    : effectiveAtUtc == now && !expiresAtUtc.HasValue),
                "policy-revision-utc-effective-dates-required");
            if (previous == null)
                Require.That(expected.CurrentRevisionId == Guid.Empty && state == PolicyApprovalState.Approved,
                    "initial-policy-approval-required");
            else
            {
                RequireCurrentRevision(previous, expected);
                Require.That(previous.Id != requestId && previous.Revision != revision
                    && previous.Sequence < int.MaxValue && previous.RecordedAtUtc <= now,
                    "policy-revision-not-next");
            }
            return new StandingPolicyRevision(requestId, policy.EnvironmentId, previous == null ? 1
                : previous.Sequence + 1, revision, state, trust.PolicyOwner, now, effectiveAtUtc,
                expiresAtUtc, expected, adoption, recorder);
        }

        internal PolicyEvaluationReceipt PrepareEvaluation(Guid requestId, Guid scopeId, Guid sponsorId,
            Guid actualCaller, StandingPolicyRevision current, PolicyWriteExpectation expected,
            IReadOnlyCollection<Guid> observedRequestIds, IPolicyDecisionStore store, DateTime now)
        {
            RequireNewRequest(requestId, observedRequestIds, now);
            ValidateHead(expected, store);
            RequireCurrentRevision(current, expected);
            Require.That(requestId != current.Id && current.State == PolicyApprovalState.Approved
                && current.RecordedAtUtc <= now && current.EffectiveAtUtc <= now
                && current.ExpiresAtUtc.HasValue && now < current.ExpiresAtUtc.Value,
                "current-policy-approval-required");
            var decision = new AuthorityDecisionRules(policy, trust).Evaluate(
                DecisionReference.Policy(expected.SourceId, current.Id, scopeId, sponsorId),
                actualCaller, store, now);
            var evidence = CanonicalJson.Parse(decision.EvidenceJson!);
            Require.That(decision.AuthorityId == current.Id && decision.PolicyRevision == current.Revision
                && decision.AuthorityRowVersion == expected.CurrentRevisionRowVersion
                && CanonicalJson.Text(evidence, "head_row_version") == expected.HeadRowVersion
                && CanonicalJson.Text(evidence, "approved_by") == current.OwnerUserId.ToString("D")
                && CanonicalJson.Text(evidence, "approved_at_utc") == current.ApprovedAtUtc.ToString("O")
                && CanonicalJson.Text(evidence, "effective_at_utc") == current.EffectiveAtUtc.ToString("O")
                && CanonicalJson.Text(evidence, "expires_at_utc")
                    == current.ExpiresAtUtc.GetValueOrDefault().ToString("O"),
                "policy-receipt-current-revision-or-evidence-disagrees");
            if (current.Adoption != null)
                Require.That(current.RecordedByUserId == policy.Control.UserId
                    && CanonicalJson.Text(evidence, "source_manifest") == current.Adoption.Packet.SourceManifestHash
                    && CanonicalJson.Text(evidence, "component_manifest") == current.Adoption.Packet.ComponentManifestHash
                    && CanonicalJson.Text(evidence, "profile") == current.Adoption.Packet.ProfileHash,
                    "policy-receipt-reviewed-baseline-disagrees");
            var evaluator = policy.Reuse!.Callers.Find(c =>
                c.SourceBotId == expected.SourceId && c.Principal.UserId == actualCaller)!.Principal;
            return new PolicyEvaluationReceipt(requestId, policy.EnvironmentId, evaluator, now, decision, expected);
        }

        private void ValidateHead(PolicyWriteExpectation expected, IAuthorityStore store)
        {
            var source = policy.Source(expected.SourceId.ToString("D"));
            Require.That(source.HeadId == expected.HeadId, "policy-source-head-disagrees");
            var head = store.Read(AuthorityRules.Head, source.HeadId);
            new AuthorityRules(policy).ValidateHead(head, source);
            Require.That(AuthorityRules.Version(head) == expected.HeadRowVersion, "policy-head-version-changed");
        }

        private void RequireCurrentRevision(StandingPolicyRevision current, PolicyWriteExpectation expected)
        {
            Require.That(current.Id == expected.CurrentRevisionId && current.SourceId == expected.SourceId
                && current.HeadId == expected.HeadId && current.TenantId == AuthorityPolicy.Tenant
                && current.EnvironmentId == policy.EnvironmentId
                && current.OwnerUserId == trust.PolicyOwner.UserId
                && current.OwnerObjectId == trust.PolicyOwner.ObjectId
                && current.RuleDefinitionJson == AuthorityDecisionRules.FixedRuleDefinition,
                "policy-current-revision-source-or-owner-disagrees");
        }

        private static void RequireNewRequest(Guid requestId, IReadOnlyCollection<Guid> observedRequestIds,
            DateTime now)
        {
            Require.That(requestId != Guid.Empty && now.Kind == DateTimeKind.Utc
                && observedRequestIds != null, "policy-request-history-and-utc-required");
            Require.That(!System.Linq.Enumerable.Contains(observedRequestIds!, requestId),
                "duplicate-policy-request");
        }
    }
}
