using System;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;

namespace Capstone.NativeAuthority
{
    // Correlation only: the future trusted provider must establish native provenance,
    // business applicability, complete concern coverage and race-safe revalidation.
    internal sealed class ApprovalResponseEvidence
    {
        internal Guid ApprovalId { get; }
        internal Guid ReviewerObjectId { get; }
        internal string DetailsHash { get; }
        internal DateTime RespondedAtUtc { get; }
        internal DateTime CompletedAtUtc { get; }

        private ApprovalResponseEvidence(Guid approvalId, Guid reviewer, string detailsHash,
            DateTime responded, DateTime completed)
        {
            ApprovalId = approvalId; ReviewerObjectId = reviewer; DetailsHash = detailsHash;
            RespondedAtUtc = responded; CompletedAtUtc = completed;
        }

        internal static ApprovalResponseEvidence Correlate(string actualBody, Guid expectedApprovalId,
            Guid expectedReviewerObjectId, string expectedTitle, string expectedDetailsHash,
            DateTime notBeforeUtc, DateTime expiresAtUtc, DateTime now)
        {
            ValidateExpectation(expectedApprovalId, expectedReviewerObjectId, expectedTitle,
                expectedDetailsHash, notBeforeUtc, expiresAtUtc, now);
            var body = CanonicalJson.Parse(actualBody);
            Require.That(CanonicalJson.Kind(body) == "object", "approval-body-object-required");
            Require.That(CanonicalJson.Text(body, "name") == expectedApprovalId.ToString("D")
                && CanonicalJson.Text(body, "title") == expectedTitle
                && CanonicalJson.Hash(CanonicalJson.Text(body, "details")) == expectedDetailsHash,
                "approval-packet-disagrees");
            Require.That(CanonicalJson.Text(body, "outcome") == "Approve",
                "approval-explicit-approve-required");
            var responses = body.Element("responses");
            Require.That(responses != null && CanonicalJson.Kind(responses) == "array"
                && responses.Elements().Count() == 1, "approval-single-response-required");
            var response = responses!.Elements().Single();
            Require.That(CanonicalJson.Kind(response) == "object"
                && CanonicalJson.Text(response, "approverResponse") == "Approve",
                "approval-response-disagrees");
            var responder = response.Element("responder");
            Require.That(responder != null && CanonicalJson.Kind(responder) == "object"
                && CanonicalJson.Text(responder, "id") == expectedReviewerObjectId.ToString("D")
                && CanonicalJson.Text(responder, "tenantId") == AuthorityPolicy.Tenant,
                "approval-reviewer-or-tenant-disagrees");
            var requested = Utc(CanonicalJson.Text(body, "requestDate"));
            var assigned = Utc(CanonicalJson.Text(response, "requestDate"));
            var responded = Utc(CanonicalJson.Text(response, "responseDate"));
            var completed = Utc(CanonicalJson.Text(body, "completionDate"));
            ValidateTimes(requested, assigned, responded, completed, notBeforeUtc, now);
            return new ApprovalResponseEvidence(expectedApprovalId, expectedReviewerObjectId,
                expectedDetailsHash!, responded, completed);
        }

        internal static ApprovalResponseEvidence FromNative(NativeApprovalEvidence evidence)
            => new ApprovalResponseEvidence(evidence.ApprovalId, evidence.ReviewerObjectId,
                evidence.DetailsHash, evidence.RespondedAtUtc, evidence.CompletedAtUtc);

        internal static void ValidateExpectation(Guid approvalId, Guid reviewerObjectId, string title,
            string detailsHash, DateTime notBeforeUtc, DateTime expiresAtUtc, DateTime now)
        {
            Require.That(approvalId != Guid.Empty && reviewerObjectId != Guid.Empty
                && !string.IsNullOrWhiteSpace(title) && title.Length <= 200
                && detailsHash != null && Regex.IsMatch(detailsHash, "^[0-9a-f]{64}\\z")
                && notBeforeUtc.Kind == DateTimeKind.Utc && expiresAtUtc.Kind == DateTimeKind.Utc
                && now.Kind == DateTimeKind.Utc && notBeforeUtc <= now && now < expiresAtUtc,
                "approval-correlation-expectation-required");
        }

        internal static void ValidateTimes(DateTime requested, DateTime assigned, DateTime responded,
            DateTime completed, DateTime notBeforeUtc, DateTime now)
        {
            Require.That(requested.Kind == DateTimeKind.Utc && assigned.Kind == DateTimeKind.Utc
                && responded.Kind == DateTimeKind.Utc && completed.Kind == DateTimeKind.Utc
                && notBeforeUtc <= requested && requested <= assigned && assigned <= responded
                && responded <= completed && completed <= now, "approval-response-time-disagrees");
        }

        private static DateTime Utc(string text)
        {
            var instant = default(DateTimeOffset);
            Require.That((text.EndsWith("Z", StringComparison.Ordinal)
                    || text.EndsWith("+00:00", StringComparison.Ordinal))
                && DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out instant)
                && instant.Offset == TimeSpan.Zero, "approval-explicit-utc-required");
            return instant.UtcDateTime;
        }
    }
}
