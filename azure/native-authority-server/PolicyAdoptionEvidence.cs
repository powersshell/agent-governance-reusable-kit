using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;
using Microsoft.Xrm.Sdk;

namespace Capstone.NativeAuthority
{
    // Local packet construction. Native inputs/current pointers/complete manifests must
    // come from the future authenticated provider, not an action caller's snapshot.
    internal sealed class PolicyReviewPacket
    {
        internal Guid RequestId { get; }
        internal Guid SourceId { get; }
        internal Guid HeadId { get; }
        internal Guid PreviousRevisionId { get; }
        internal Guid ReviewerObjectId { get; }
        internal string Revision { get; }
        internal PolicyApprovalState Disposition { get; }
        internal string SourceManifestHash { get; }
        internal string ComponentManifestHash { get; }
        internal string ProfileHash { get; }
        internal DateTime IssuedAtUtc { get; }
        internal DateTime ReviewDeadlineUtc { get; }
        internal DateTime? PolicyExpiresAtUtc { get; }
        internal string Title { get; }
        internal string Details { get; }

        internal PolicyReviewPacket(AuthorityPolicy policy, StandingPolicyTrust trust,
            PolicyWriteExpectation expected, Guid requestId, string revision,
            PolicyApprovalState disposition, string sourceManifestHash, string componentManifestHash,
            DateTime issuedAtUtc, DateTime reviewDeadlineUtc, DateTime? policyExpiresAtUtc)
        {
            var source = policy.Source(expected.SourceId.ToString("D"));
            Require.That(source.HeadId == expected.HeadId && requestId != Guid.Empty
                && revision != null && Regex.IsMatch(revision, "^[a-z][a-z0-9._-]{0,79}\\z")
                && (disposition == PolicyApprovalState.Approved || disposition == PolicyApprovalState.Withdrawn)
                && trust.PolicyOwner.UserId != Guid.Empty && trust.PolicyOwner.ObjectId != Guid.Empty
                && trust.PolicyOwner.ApplicationId == Guid.Empty
                && trust.RuntimeIdentity.UserId != Guid.Empty && trust.RuntimeIdentity.ObjectId != Guid.Empty
                && trust.RuntimeIdentity.ApplicationId != Guid.Empty
                && !string.IsNullOrWhiteSpace(trust.Destination) && trust.Destination.Length <= 200,
                "policy-review-packet-binding-required");
            Require.That(sourceManifestHash != null && componentManifestHash != null
                && Regex.IsMatch(sourceManifestHash, "^[0-9a-f]{64}\\z")
                && Regex.IsMatch(componentManifestHash, "^[0-9a-f]{64}\\z"),
                "policy-review-complete-manifest-digests-required");
            Require.That(issuedAtUtc.Kind == DateTimeKind.Utc && reviewDeadlineUtc.Kind == DateTimeKind.Utc
                && issuedAtUtc < reviewDeadlineUtc && (disposition == PolicyApprovalState.Approved
                    ? policyExpiresAtUtc.HasValue && policyExpiresAtUtc.Value.Kind == DateTimeKind.Utc
                        && issuedAtUtc < policyExpiresAtUtc.Value : !policyExpiresAtUtc.HasValue),
                "policy-review-utc-validity-required");
            var profileJson = ProfileJson(trust);
            RequestId = requestId; SourceId = source.BotId; HeadId = source.HeadId;
            PreviousRevisionId = expected.CurrentRevisionId;
            ReviewerObjectId = trust.PolicyOwner.ObjectId;
            Revision = revision!; Disposition = disposition;
            SourceManifestHash = sourceManifestHash!; ComponentManifestHash = componentManifestHash!;
            ProfileHash = CanonicalJson.Hash(profileJson);
            IssuedAtUtc = issuedAtUtc; ReviewDeadlineUtc = reviewDeadlineUtc;
            PolicyExpiresAtUtc = policyExpiresAtUtc;
            var operation = disposition == PolicyApprovalState.Approved ? "approve" : "withdraw";
            Title = "Capstone standing policy - " + operation + " - " + revision;
            Details = "Decision: " + operation + " this source-specific standing rule upon recording.\n"
                + "Only internal retrieval/citation of approved public or synthetic product facts is permitted.\n"
                + "No order changes, external messages or people decisions. Existing holds are not cleared.\n"
                + "Approve accepts only this exact policy packet; Reject does not change policy.\n"
                + CanonicalJson.Object(new Dictionary<string, string>
                {
                    ["kind"] = "policy-adoption-v1", ["tenant"] = AuthorityPolicy.Tenant,
                    ["environment"] = policy.EnvironmentId.ToString("D"), ["source"] = SourceId.ToString("D"),
                    ["head"] = HeadId.ToString("D"), ["request"] = requestId.ToString("D"),
                    ["previous_revision"] = PreviousRevisionId.ToString("D"), ["revision"] = revision!,
                    ["disposition"] = operation, ["reviewer"] = ReviewerObjectId.ToString("D"),
                    ["issued_at_utc"] = issuedAtUtc.ToString("O", CultureInfo.InvariantCulture),
                    ["review_deadline_utc"] = reviewDeadlineUtc.ToString("O", CultureInfo.InvariantCulture),
                    ["policy_expires_at_utc"] = policyExpiresAtUtc?.ToString("O", CultureInfo.InvariantCulture) ?? "",
                    ["source_manifest"] = SourceManifestHash, ["component_manifest"] = ComponentManifestHash,
                    ["profile"] = profileJson
                });
        }

        internal static string ProfileJson(StandingPolicyTrust trust)
        {
            Require.That(trust.RuntimeIdentity.UserId != Guid.Empty && trust.RuntimeIdentity.ObjectId != Guid.Empty
                && trust.RuntimeIdentity.ApplicationId != Guid.Empty
                && !string.IsNullOrWhiteSpace(trust.Destination) && trust.Destination.Length <= 200,
                "policy-review-runtime-binding-required");
            var profile = CanonicalJson.Parse(AuthorityDecisionRules.FixedRuleDefinition).Elements()
                .ToDictionary(p => p.Name.LocalName, p => p.Value);
            profile["runtime_user"] = trust.RuntimeIdentity.UserId.ToString("D");
            profile["runtime_object"] = trust.RuntimeIdentity.ObjectId.ToString("D");
            profile["runtime_application"] = trust.RuntimeIdentity.ApplicationId.ToString("D");
            profile["destination"] = trust.Destination;
            return CanonicalJson.Object(profile);
        }
    }

    // Correlation does not authenticate a connector body. The native writer must obtain
    // it and its expected packet through the reviewed protected workflow/provider.
    internal sealed class PolicyAdoptionEvidence
    {
        internal PolicyReviewPacket Packet { get; }
        internal ApprovalResponseEvidence Response { get; }
        internal NativeApprovalEvidence? NativeEvidence { get; }

        private PolicyAdoptionEvidence(PolicyReviewPacket packet, ApprovalResponseEvidence response,
            NativeApprovalEvidence? nativeEvidence = null)
        { Packet = packet; Response = response; NativeEvidence = nativeEvidence; }

        internal static PolicyAdoptionEvidence ReadNative(IOrganizationService service,
            AuthorityPolicy policy, StandingPolicyTrust trust, PolicyReviewPacket packet,
            Principal producer, Guid approvalId, DateTime now)
        {
            Require.That(packet.ReviewerObjectId == trust.PolicyOwner.ObjectId,
                "policy-native-reviewer-disagrees");
            var native = NativeApprovalEvidence.Read(service, policy, trust.PolicyOwner, producer,
                approvalId, packet.Title, CanonicalJson.Hash(packet.Details),
                packet.IssuedAtUtc, packet.ReviewDeadlineUtc, now);
            return new PolicyAdoptionEvidence(packet, ApprovalResponseEvidence.FromNative(native), native);
        }

        internal static PolicyAdoptionEvidence Correlate(PolicyReviewPacket packet,
            Guid approvalId, string authenticatedBody, DateTime now)
            => new PolicyAdoptionEvidence(packet, ApprovalResponseEvidence.Correlate(authenticatedBody,
                approvalId, packet.ReviewerObjectId, packet.Title, CanonicalJson.Hash(packet.Details),
                packet.IssuedAtUtc, packet.ReviewDeadlineUtc, now));
    }
}
