using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization.Json;
using System.Text;
using Capstone.NativeAuthority;
using Microsoft.Crm.Sdk.Messages;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using Microsoft.Xrm.Sdk;
using Microsoft.Xrm.Sdk.Messages;
using Microsoft.Xrm.Sdk.Metadata;
using Microsoft.Xrm.Sdk.Query;

namespace Capstone.NativeAuthority.Tests;

[TestClass]
public sealed class PolicyDecisionTests
{
    private sealed class PolicyFixture : IPolicyDecisionStore
    {
        internal readonly Fixture F = new();
        internal readonly Entity Scope;
        internal readonly Entity Sponsor;
        internal readonly StandingPolicyTrust Trust;
        internal readonly PolicySnapshot Snapshot;
        internal readonly Dictionary<string, string> Profile;
        internal Guid Caller => F.Policy.Reuse!.Callers[0].Principal.UserId;
        internal Action? OnSnapshot;

        internal PolicyFixture()
        {
            F.EnableReuse();
            Scope = F.AcceptKernel(F.ScopeRequest(), F.Source.Makers[0].UserId);
            Sponsor = F.AcceptKernel(F.SponsorRequest(Scope), F.Source.Sponsor.UserId);
            var owner = new Principal { UserId = Fixture.Id(950), ObjectId = Fixture.Id(951) };
            var runtime = new Principal { UserId = Fixture.Id(960), ObjectId = Fixture.Id(961),
                ApplicationId = Fixture.Id(962) };
            foreach (var principal in new[] { owner, runtime })
            {
                var user = new Entity("systemuser", principal.UserId);
                user["azureactivedirectoryobjectid"] = principal.ObjectId;
                user["applicationid"] = principal.ApplicationId;
                user["isdisabled"] = false;
                user["businessunitid"] = new EntityReference("businessunit", F.Policy.BusinessUnitId);
                user["accessmode"] = new OptionSetValue(principal.ApplicationId == Guid.Empty ? 0 : 4);
                F.Put(user);
            }
            Trust = new StandingPolicyTrust
            {
                AuthorizationId = Fixture.Id(970), Revision = "synthetic-standing-rule-1",
                PolicyOwner = owner, RuntimeIdentity = runtime, Destination = "synthetic-approved-product-source"
            };
            Profile = new Dictionary<string, string>
            {
                ["rule"] = "internal-approved-product-facts-v1",
                ["purpose"] = "product-facts-retrieval", ["audience"] = "internal",
                ["data"] = "approved-public-or-synthetic-nonpersonal", ["actions"] = "retrieve-and-cite",
                ["claims"] = "approved-wording-only", ["people_decisions"] = "none",
                ["runtime_user"] = runtime.UserId.ToString("D"),
                ["runtime_object"] = runtime.ObjectId.ToString("D"),
                ["runtime_application"] = runtime.ApplicationId.ToString("D"),
                ["destination"] = Trust.Destination
            };
            Snapshot = new PolicySnapshot
            {
                AuthorizationId = Trust.AuthorizationId, AuthorizationRowVersion = "1",
                Revision = Trust.Revision, Approval = PolicyApprovalState.Approved, ApprovedBy = owner.UserId,
                ApprovedAtUtc = F.Now.AddDays(-1), EffectiveAtUtc = F.Now.AddDays(-1),
                ExpiresAtUtc = F.Now.AddDays(1),
                ScopeId = Scope.Id, ScopeRowVersion = Scope.RowVersion!,
                SponsorId = Sponsor.Id, SponsorRowVersion = Sponsor.RowVersion!,
                ScopeEvidenceHash = AuthorityRules.Text(Scope, "cap_evidencehash"),
                HeadRowVersion = F.Read(AuthorityRules.Head, F.Source.HeadId).RowVersion!,
                ObservationRowVersion = F.Read(AuthorityRules.Observation, F.Source.ObservationId).RowVersion!,
                ObservedAtUtc = F.Now.AddMinutes(-1),
                SourceManifestHash = CanonicalJson.Hash("synthetic complete source manifest"),
                ComponentManifestHash = CanonicalJson.Hash("synthetic complete component manifest"),
                Review = ReviewState.Clear
            };
            SetProfile();
        }

        internal void SetProfile()
        {
            Snapshot.ProfileJson = CanonicalJson.Object(Profile);
            Snapshot.ProfileHash = CanonicalJson.Hash(Snapshot.ProfileJson);
        }

        public Entity Read(string table, Guid id) => F.Read(table, id);
        public PolicySnapshot ReadPolicySnapshot(Guid authorizationId, Guid scopeId)
        {
            OnSnapshot?.Invoke();
            return Snapshot;
        }
        internal AuthorityDecision Evaluate() => new AuthorityDecisionRules(F.Policy, Trust).Evaluate(
            DecisionReference.Policy(F.Source.BotId, Trust.AuthorizationId, Scope.Id, Sponsor.Id),
            Caller, this, F.Now);

        internal PolicyWriteExpectation Expected(Guid current = default, string version = "1")
            => new(F.Source.BotId, F.Source.HeadId,
                AuthorityRules.Version(Read(AuthorityRules.Head, F.Source.HeadId)), current,
                current == Guid.Empty ? "" : version);

        internal PolicyRecordPreparation Preparation => new(F.Policy, Trust);

        internal StandingPolicyRevision InitialRevision()
        {
            var revision = Preparation.PrepareRevision(Trust.AuthorizationId, Trust.Revision,
                PolicyApprovalState.Approved, Trust.PolicyOwner.UserId, F.Now, Snapshot.ExpiresAtUtc,
                null, Expected(), Array.Empty<Guid>(), this, F.Now);
            Snapshot.ApprovedAtUtc = F.Now;
            Snapshot.EffectiveAtUtc = F.Now;
            return revision;
        }

        internal PolicyEvaluationReceipt Receipt(Guid requestId, StandingPolicyRevision current,
            PolicyWriteExpectation expected, params Guid[] observedRequests)
            => Preparation.PrepareEvaluation(requestId, Scope.Id, Sponsor.Id, Caller,
                current, expected, observedRequests, this, F.Now);
    }

    [TestMethod]
    public void SyntheticAuthorizedPolicyProducesDistinctStableDispositionWithoutBoardOrWrites()
    {
        var f = new PolicyFixture();
        var before = f.F.Rows.ToDictionary(p => p.Key, p => p.Value.RowVersion);
        var result = f.Evaluate();
        Assert.AreEqual("standing_policy", result.Basis);
        Assert.AreEqual(f.Trust.Revision, result.PolicyRevision);
        Assert.AreEqual(f.Trust.AuthorizationId, result.AuthorityId);
        Assert.AreEqual(f.Caller, result.EvaluatorId);
        Assert.AreEqual(result.EvidenceHash, f.Evaluate().EvidenceHash);
        Assert.IsFalse(f.F.Rows.Keys.Any(k => k.Item1 == AuthorityRules.Board));
        Assert.AreEqual(before.Count, f.F.Rows.Count);
        Assert.IsTrue(before.All(p => f.F.Rows[p.Key].RowVersion == p.Value));
        f.Snapshot.Review = ReviewState.Hold;
        Assert.ThrowsException<HoldException>(() => f.Evaluate(), "Previous evaluation is not cached authority.");
        Assert.IsTrue(before.All(p => f.F.Rows[p.Key].RowVersion == p.Value));
    }

    [DataTestMethod]
    [DataRow("source")]
    [DataRow("components")]
    [DataRow("policy")]
    public void PolicyDispositionExpiresAtEarliestEvidenceOrAuthorizationBoundary(string limit)
    {
        var f = new PolicyFixture();
        var expected = f.F.Now.AddMinutes(14);
        if (limit == "components")
        {
            f.Snapshot.ObservedAtUtc = f.F.Now.AddMinutes(-14);
            expected = f.F.Now.AddMinutes(1);
        }
        if (limit == "policy")
        {
            f.Snapshot.ExpiresAtUtc = f.F.Now.AddSeconds(1);
            expected = f.Snapshot.ExpiresAtUtc;
        }
        Assert.AreEqual(expected, f.Evaluate().EvidenceExpiresAtUtc);
    }

    [DataTestMethod]
    [DataRow("missing-trust")]
    [DataRow("missing-provider")]
    [DataRow("sponsor-caller")]
    [DataRow("classifier-caller")]
    public void NoPolicyRouteCanBeEnabledByCallerPayloadOrSponsorship(string defect)
    {
        var f = new PolicyFixture();
        var reference = DecisionReference.Policy(f.F.Source.BotId, f.Trust.AuthorizationId,
            f.Scope.Id, f.Sponsor.Id);
        var caller = defect == "sponsor-caller" ? f.F.Source.Sponsor.UserId
            : defect == "classifier-caller" ? Fixture.Id(999) : f.Caller;
        Assert.ThrowsException<HoldException>(() => new AuthorityDecisionRules(f.F.Policy,
            defect == "missing-trust" ? null : f.Trust).Evaluate(reference, caller,
            defect == "missing-provider" ? f.F : f, f.F.Now));
    }

    [DataTestMethod]
    [DataRow("unknown")]
    [DataRow("withdrawn")]
    [DataRow("revision")]
    [DataRow("authorization")]
    [DataRow("owner")]
    [DataRow("sponsor-owner")]
    [DataRow("maker-owner")]
    [DataRow("collector-owner")]
    [DataRow("disabled-owner")]
    [DataRow("future-approval")]
    [DataRow("future-effective")]
    [DataRow("missing-effective")]
    [DataRow("local-effective")]
    [DataRow("effective-before-approval")]
    [DataRow("expired-approval")]
    public void ApprovalMustBeCurrentExplicitAndIndependentlyAttributed(string defect)
    {
        var f = new PolicyFixture();
        if (defect == "unknown") f.Snapshot.Approval = PolicyApprovalState.Unknown;
        if (defect == "withdrawn") f.Snapshot.Approval = PolicyApprovalState.Withdrawn;
        if (defect == "revision") f.Snapshot.Revision = "superseded";
        if (defect == "authorization") f.Snapshot.AuthorizationId = Fixture.Id(999);
        if (defect == "owner") f.Snapshot.ApprovedBy = f.F.Source.Makers[0].UserId;
        if (defect == "sponsor-owner")
        {
            f.Trust.PolicyOwner = f.F.Source.Sponsor;
            f.Snapshot.ApprovedBy = f.F.Source.Sponsor.UserId;
        }
        if (defect == "maker-owner")
        {
            f.Trust.PolicyOwner = f.F.Source.Makers[0];
            f.Snapshot.ApprovedBy = f.Trust.PolicyOwner.UserId;
        }
        if (defect == "collector-owner")
        {
            f.Trust.PolicyOwner = f.F.Policy.Collector;
            f.Snapshot.ApprovedBy = f.Trust.PolicyOwner.UserId;
        }
        if (defect == "disabled-owner")
        {
            var owner = f.Read("systemuser", f.Trust.PolicyOwner.UserId);
            owner["isdisabled"] = true;
            f.F.Put(owner);
        }
        if (defect == "future-approval") f.Snapshot.ApprovedAtUtc = f.F.Now.AddTicks(1);
        if (defect == "future-effective") f.Snapshot.EffectiveAtUtc = f.F.Now.AddTicks(1);
        if (defect == "missing-effective") f.Snapshot.EffectiveAtUtc = default;
        if (defect == "local-effective")
            f.Snapshot.EffectiveAtUtc = DateTime.SpecifyKind(f.F.Now, DateTimeKind.Local);
        if (defect == "effective-before-approval")
            f.Snapshot.EffectiveAtUtc = f.Snapshot.ApprovedAtUtc.AddTicks(-1);
        if (defect == "expired-approval") f.Snapshot.ExpiresAtUtc = f.F.Now;
        Assert.ThrowsException<HoldException>(() => f.Evaluate());
    }

    [TestMethod]
    public void ScheduledApprovalOnlyEvaluatesAtOrAfterItsBoundEffectiveTime()
    {
        var f = new PolicyFixture();
        f.Snapshot.EffectiveAtUtc = f.F.Now;
        var decision = f.Evaluate();
        Assert.AreEqual(f.F.Now.ToString("O"),
            CanonicalJson.Text(CanonicalJson.Parse(decision.EvidenceJson!), "effective_at_utc"));
        f.Snapshot.EffectiveAtUtc = f.F.Now.AddTicks(1);
        Assert.ThrowsException<HoldException>(() => f.Evaluate());
    }

    [DataTestMethod]
    [DataRow("source")]
    [DataRow("components")]
    public void ExactFreshnessLimitCannotProduceAnAlreadyExpiredPolicyReceipt(string limit)
    {
        var f = new PolicyFixture();
        var revision = f.InitialRevision();
        if (limit == "source")
        {
            var observed = f.Read(AuthorityRules.Observation, f.F.Source.ObservationId);
            observed["cap_observedat"] = f.F.Now.AddMinutes(-15);
            f.F.Put(observed);
            var head = f.Read(AuthorityRules.Head, f.F.Source.HeadId);
            head["cap_observationrowversion"] = observed.RowVersion;
            f.F.Put(head);
            f.Snapshot.HeadRowVersion = head.RowVersion!;
            f.Snapshot.ObservationRowVersion = observed.RowVersion!;
        }
        else f.Snapshot.ObservedAtUtc = f.F.Now.AddMinutes(-15);
        PolicyEvaluationReceipt? receipt = null;
        var error = Assert.ThrowsException<HoldException>(() =>
            receipt = f.Receipt(Fixture.Id(980), revision, f.Expected(revision.Id)));
        StringAssert.Contains(error.Message, "policy-evidence-expired");
        Assert.IsNull(receipt);
    }

    [DataTestMethod]
    [DataRow("actions", "orders.write")]
    [DataRow("actions", "retrieve-and-cite,orders.write")]
    [DataRow("actions", "publish")]
    [DataRow("actions", "send")]
    [DataRow("data", "personal")]
    [DataRow("people_decisions", "employment")]
    [DataRow("claims", "medical-recommendation")]
    [DataRow("audience", "consumer")]
    [DataRow("purpose", "uncertain")]
    [DataRow("destination", "unapproved-source")]
    [DataRow("runtime_application", "00000000-0000-0000-0000-000000000999")]
    [DataRow("low_risk", "true")]
    public void HigherRiskUncertainAndAdditionalAuthorityNeverDefaultToPolicy(string field, string value)
    {
        var f = new PolicyFixture();
        f.Profile[field] = value;
        f.SetProfile();
        Assert.ThrowsException<HoldException>(() => f.Evaluate());
    }

    [DataTestMethod]
    [DataRow("scope")]
    [DataRow("sponsor")]
    [DataRow("scope-evidence")]
    [DataRow("head")]
    [DataRow("observation")]
    [DataRow("source-manifest")]
    [DataRow("component-manifest")]
    [DataRow("stale-components")]
    [DataRow("future-components")]
    [DataRow("profile-hash")]
    [DataRow("duplicate-profile")]
    [DataRow("loose-profile")]
    [DataRow("concurrent-head")]
    public void MissingChangedOrMalformedEvidenceFailsClosed(string defect)
    {
        var f = new PolicyFixture();
        if (defect == "scope") f.Snapshot.ScopeId = Fixture.Id(999);
        if (defect == "sponsor") f.Snapshot.SponsorRowVersion = "999";
        if (defect == "scope-evidence") f.Snapshot.ScopeEvidenceHash = CanonicalJson.Hash("other scope");
        if (defect == "head") f.Snapshot.HeadRowVersion = "999";
        if (defect == "observation") f.Snapshot.ObservationRowVersion = "999";
        if (defect == "source-manifest") f.Snapshot.SourceManifestHash = "";
        if (defect == "component-manifest") f.Snapshot.ComponentManifestHash += "\n";
        if (defect == "stale-components") f.Snapshot.ObservedAtUtc = f.F.Now.AddMinutes(-15).AddTicks(-1);
        if (defect == "future-components") f.Snapshot.ObservedAtUtc = f.F.Now.AddTicks(1);
        if (defect == "profile-hash") f.Snapshot.ProfileHash = CanonicalJson.Hash("changed");
        if (defect == "duplicate-profile")
            f.Snapshot.ProfileJson = f.Snapshot.ProfileJson.Insert(1, "\"actions\":\"retrieve-and-cite\",");
        if (defect == "loose-profile")
        {
            f.Snapshot.ProfileJson = f.Snapshot.ProfileJson.Replace("\"none\"", "false");
            f.Snapshot.ProfileHash = CanonicalJson.Hash(f.Snapshot.ProfileJson);
        }
        if (defect == "concurrent-head")
            f.OnSnapshot = () => f.F.Put(f.Read(AuthorityRules.Head, f.F.Source.HeadId));
        Assert.ThrowsException<HoldException>(() => f.Evaluate());
    }

    [DataTestMethod]
    [DataRow((int)ReviewState.Unknown)]
    [DataRow((int)ReviewState.Hold)]
    [DataRow((int)ReviewState.Conflict)]
    [DataRow((int)ReviewState.BoardRequired)]
    public void AllUnresolvedReviewStatesWithholdPolicyEligibility(int state)
    {
        var f = new PolicyFixture();
        f.Snapshot.Review = (ReviewState)state;
        Assert.ThrowsException<HoldException>(() => f.Evaluate());
    }

    [TestMethod]
    public void NewGovernedScopeInvalidatesPolicyRatherThanRestoringPreviousEligibility()
    {
        var f = new PolicyFixture();
        f.Evaluate();
        var next = f.F.ScopeRequest(503);
        next["cap_scopeversion"] = 2;
        next["cap_usageboundary"] = "Proposed order-write; board review required";
        f.F.AcceptKernel(next, f.F.Source.Makers[0].UserId);
        var error = Assert.ThrowsException<HoldException>(() => f.Evaluate());
        StringAssert.Contains(error.Message, "not-current-scope");
    }

    [TestMethod]
    public void LocalRevisionPreparationAppendsApprovalThenWithdrawalWithoutMutatingHistoryOrHead()
    {
        var f = new PolicyFixture();
        var headVersion = f.Expected().HeadRowVersion;
        var initial = f.InitialRevision();
        var next = f.Preparation.PrepareRevision(Fixture.Id(971), "synthetic-standing-rule-2",
            PolicyApprovalState.Approved, f.Trust.PolicyOwner.UserId, f.F.Now, f.F.Now.AddDays(2),
            initial, f.Expected(initial.Id), new[] { initial.Id }, f, f.F.Now);
        var withdrawal = f.Preparation.PrepareRevision(Fixture.Id(972), "synthetic-standing-rule-3",
            PolicyApprovalState.Withdrawn, f.Trust.PolicyOwner.UserId, f.F.Now, null,
            next, f.Expected(next.Id, "2"), new[] { initial.Id, next.Id }, f, f.F.Now);
        Assert.AreEqual(1, initial.Sequence);
        Assert.AreEqual(initial.Id, next.PreviousRevisionId);
        Assert.AreEqual(next.Id, withdrawal.PreviousRevisionId);
        Assert.AreEqual(3, withdrawal.Sequence);
        Assert.AreEqual(PolicyApprovalState.Approved, initial.State);
        Assert.AreEqual(PolicyApprovalState.Approved, next.State);
        Assert.AreEqual(PolicyApprovalState.Withdrawn, withdrawal.State);
        Assert.AreEqual("2", withdrawal.Expected.CurrentRevisionRowVersion);
        Assert.AreEqual(headVersion, f.Expected().HeadRowVersion, "Preparation does not update the head.");
        Assert.AreEqual(initial.Id, f.Trust.AuthorizationId, "A new approval does not rebind trust.");
        f.Snapshot.AuthorizationId = next.Id;
        f.Snapshot.Revision = next.Revision;
        f.Snapshot.ExpiresAtUtc = next.ExpiresAtUtc!.Value;
        Assert.ThrowsException<HoldException>(() =>
            f.Receipt(Fixture.Id(980), next, f.Expected(next.Id, "2")));
        Assert.ThrowsException<HoldException>(() =>
            f.Receipt(Fixture.Id(980), withdrawal, f.Expected(withdrawal.Id, "3")));
    }

    [DataTestMethod]
    [DataRow("wrong-caller")]
    [DataRow("application-owner")]
    [DataRow("maker-owner")]
    [DataRow("evaluator-owner")]
    [DataRow("wrong-source")]
    [DataRow("wrong-owner")]
    [DataRow("past-revision")]
    public void LocalRevisionPreparationRejectsWrongActorSourceOwnerAndPastVersion(string defect)
    {
        var f = new PolicyFixture();
        var initial = f.InitialRevision();
        var expected = f.Expected(initial.Id);
        var caller = f.Trust.PolicyOwner.UserId;
        if (defect == "wrong-caller") caller = f.F.Source.Sponsor.UserId;
        if (defect == "application-owner") f.Trust.PolicyOwner.ApplicationId = Fixture.Id(999);
        if (defect == "maker-owner") f.Trust.PolicyOwner = f.F.Source.Makers[0];
        if (defect == "evaluator-owner") f.Trust.PolicyOwner = f.F.Policy.Reuse!.Callers[0].Principal;
        if (defect == "wrong-owner") f.Trust.PolicyOwner = f.F.Source.Board;
        if (defect.EndsWith("-owner")) caller = f.Trust.PolicyOwner.UserId;
        if (defect == "wrong-source")
        {
            var other = f.F.Policy.Sources[1];
            expected = new PolicyWriteExpectation(other.BotId, other.HeadId,
                AuthorityRules.Version(f.Read(AuthorityRules.Head, other.HeadId)), initial.Id, "1");
        }
        if (defect == "past-revision") expected = f.Expected(Fixture.Id(999), "2");
        Assert.ThrowsException<HoldException>(() => f.Preparation.PrepareRevision(Fixture.Id(971), "next",
            PolicyApprovalState.Withdrawn, caller, f.F.Now, null, initial, expected,
            Array.Empty<Guid>(), f, f.F.Now));
    }

    [DataTestMethod]
    [DataRow("local-date")]
    [DataRow("backdate")]
    [DataRow("expiry")]
    [DataRow("duplicate")]
    [DataRow("same-revision")]
    [DataRow("initial-withdrawal")]
    public void LocalRevisionPreparationRejectsInvalidDatesReplaysAndRevisionReuse(string defect)
    {
        var f = new PolicyFixture();
        var initial = f.InitialRevision();
        var effective = defect == "local-date" ? DateTime.SpecifyKind(f.F.Now, DateTimeKind.Local)
            : defect == "backdate" ? f.F.Now.AddTicks(-1) : f.F.Now;
        Assert.ThrowsException<HoldException>(() => f.Preparation.PrepareRevision(Fixture.Id(971),
            defect == "same-revision" ? initial.Revision : "next",
            defect == "initial-withdrawal" ? PolicyApprovalState.Withdrawn : PolicyApprovalState.Approved,
            f.Trust.PolicyOwner.UserId, effective, defect == "initial-withdrawal" ? null
                : defect == "expiry" ? f.F.Now : f.F.Now.AddDays(1),
            defect == "initial-withdrawal" ? null : initial,
            defect == "initial-withdrawal" ? f.Expected() : f.Expected(initial.Id),
            defect == "duplicate" ? new[] { Fixture.Id(971) } : Array.Empty<Guid>(), f, f.F.Now));
    }

    [TestMethod]
    public void FutureEffectiveApprovalCannotEvaluateButCanBeWithdrawnImmediately()
    {
        var f = new PolicyFixture();
        var pending = f.Preparation.PrepareRevision(f.Trust.AuthorizationId, f.Trust.Revision,
            PolicyApprovalState.Approved, f.Trust.PolicyOwner.UserId, f.F.Now.AddHours(1),
            f.F.Now.AddDays(1), null, f.Expected(), Array.Empty<Guid>(), f, f.F.Now);
        Assert.ThrowsException<HoldException>(() =>
            f.Receipt(Fixture.Id(980), pending, f.Expected(pending.Id)));
        var withdrawn = f.Preparation.PrepareRevision(Fixture.Id(971), "withdraw-pending",
            PolicyApprovalState.Withdrawn, f.Trust.PolicyOwner.UserId, f.F.Now, null, pending,
            f.Expected(pending.Id), new[] { pending.Id }, f, f.F.Now);
        Assert.AreEqual(PolicyApprovalState.Withdrawn, withdrawn.State);
        Assert.AreEqual(pending.Id, withdrawn.PreviousRevisionId);
    }

    [TestMethod]
    public void SuccessfulLocalReceiptAttributesActualEvaluatorAndFreezesExactEvaluatedEvidence()
    {
        var f = new PolicyFixture();
        var revision = f.InitialRevision();
        var expected = f.Expected(revision.Id);
        var before = f.F.Rows.ToDictionary(p => p.Key, p => p.Value.RowVersion);
        var decision = f.Evaluate();
        var receipt = f.Receipt(Fixture.Id(980), revision, expected);
        Assert.AreEqual(f.Caller, receipt.EvaluatorUserId);
        Assert.AreEqual(f.F.Policy.Reuse!.Callers[0].Principal.ObjectId, receipt.EvaluatorObjectId);
        Assert.AreEqual(f.F.Policy.Reuse!.Callers[0].Principal.ApplicationId, receipt.EvaluatorApplicationId);
        Assert.AreEqual(decision.EvidenceHash, receipt.EvidenceHash);
        Assert.AreEqual(CanonicalJson.Hash(receipt.EvidenceJson), receipt.EvidenceHash);
        Assert.AreEqual(decision.EvidenceExpiresAtUtc, receipt.ExpiresAtUtc);
        var evidence = CanonicalJson.Parse(receipt.EvidenceJson);
        Assert.AreEqual(f.Snapshot.ComponentManifestHash, CanonicalJson.Text(evidence, "component_manifest"));
        Assert.AreEqual(f.Snapshot.SourceManifestHash, CanonicalJson.Text(evidence, "source_manifest"));
        Assert.AreEqual(f.Snapshot.ProfileHash, CanonicalJson.Text(evidence, "profile"));
        Assert.AreEqual(f.Scope.RowVersion, CanonicalJson.Text(evidence, "scope_row_version"));
        Assert.AreEqual(f.Sponsor.RowVersion, CanonicalJson.Text(evidence, "sponsor_row_version"));
        Assert.AreEqual(f.Snapshot.ObservationRowVersion, CanonicalJson.Text(evidence, "observation_row_version"));
        Assert.AreEqual("Clear", CanonicalJson.Text(evidence, "review"));
        var owner = revision.OwnerUserId;
        f.Snapshot.ComponentManifestHash = CanonicalJson.Hash("changed synthetic components");
        f.Snapshot.Review = ReviewState.Hold;
        f.Trust.PolicyOwner.UserId = Fixture.Id(999);
        Assert.AreEqual(owner, revision.OwnerUserId);
        Assert.AreEqual("Clear", CanonicalJson.Text(CanonicalJson.Parse(receipt.EvidenceJson), "review"));
        Assert.IsTrue(before.All(p => f.F.Rows[p.Key].RowVersion == p.Value));
        Assert.AreEqual(before.Count, f.F.Rows.Count);
        Assert.AreEqual(0, f.F.CasAttempts, "No atomicity or persistence is simulated.");
    }

    [TestMethod]
    public void ReceiptReplayIsRejectedAgainstObservedHistoryAndFreshRequestsAreReevaluated()
    {
        var f = new PolicyFixture();
        var revision = f.InitialRevision();
        var expected = f.Expected(revision.Id);
        var first = f.Receipt(Fixture.Id(980), revision, expected);
        var error = Assert.ThrowsException<HoldException>(() =>
            f.Receipt(first.RequestId, revision, expected, first.RequestId));
        StringAssert.Contains(error.Message, "duplicate-policy-request");
        var next = f.Receipt(Fixture.Id(981), revision, expected, first.RequestId);
        Assert.AreEqual(first.EvidenceHash, next.EvidenceHash);
        Assert.AreNotEqual(first.RequestId, next.RequestId);
        f.Snapshot.Review = ReviewState.Hold;
        Assert.ThrowsException<HoldException>(() =>
            f.Receipt(Fixture.Id(982), revision, expected, first.RequestId, next.RequestId));
    }

    [DataTestMethod]
    [DataRow("head")]
    [DataRow("current-pointer")]
    [DataRow("revision-rowversion")]
    [DataRow("approval-date")]
    [DataRow("effective-date")]
    [DataRow("stale")]
    [DataRow("held")]
    [DataRow("changed-scope")]
    [DataRow("changed-manifest")]
    public void DeniedOrStalePreparationReturnsNoReceiptAndWritesNothing(string defect)
    {
        var f = new PolicyFixture();
        var revision = f.InitialRevision();
        var expected = f.Expected(revision.Id);
        if (defect == "head") f.F.Put(f.Read(AuthorityRules.Head, f.F.Source.HeadId));
        if (defect == "current-pointer") expected = f.Expected(Fixture.Id(999));
        if (defect == "revision-rowversion") expected = f.Expected(revision.Id, "2");
        if (defect == "approval-date") f.Snapshot.ApprovedAtUtc = f.F.Now.AddTicks(-1);
        if (defect == "effective-date")
        {
            var earlier = f.F.Now.AddTicks(-1);
            revision = f.Preparation.PrepareRevision(f.Trust.AuthorizationId, f.Trust.Revision,
                PolicyApprovalState.Approved, f.Trust.PolicyOwner.UserId, earlier, f.Snapshot.ExpiresAtUtc,
                null, f.Expected(), Array.Empty<Guid>(), f, earlier);
            f.Snapshot.ApprovedAtUtc = earlier;
        }
        if (defect == "stale") f.Snapshot.ObservedAtUtc = f.F.Now.AddMinutes(-16);
        if (defect == "held") f.Snapshot.Review = ReviewState.Hold;
        if (defect == "changed-scope") f.Snapshot.ScopeEvidenceHash = CanonicalJson.Hash("changed scope");
        if (defect == "changed-manifest") f.Snapshot.SourceManifestHash = "";
        var before = f.F.Rows.ToDictionary(p => p.Key, p => p.Value.RowVersion);
        PolicyEvaluationReceipt? receipt = null;
        Assert.ThrowsException<HoldException>(() => receipt = f.Receipt(Fixture.Id(980), revision, expected));
        Assert.IsNull(receipt);
        Assert.AreEqual(before.Count, f.F.Rows.Count);
        Assert.IsTrue(before.All(p => f.F.Rows[p.Key].RowVersion == p.Value));
        Assert.AreEqual(0, f.F.CasAttempts);
    }

    private static readonly DateTime ApprovalNow = new(2026, 11, 20, 18, 1, 0, DateTimeKind.Utc);

    private static string ApprovalBody(string outcome = "Approve", string responseOutcome = "Approve",
        string? tenant = null, string? reviewer = null, string? details = null,
        string? requested = null, string? responded = null, string? completed = null,
        string? responseList = null, string? title = null, DateTime? referenceNow = null,
        Guid? approvalId = null)
    {
        var clock = referenceNow ?? ApprovalNow;
        var responder = CanonicalJson.Object(new Dictionary<string, string>
        {
            ["id"] = reviewer ?? Fixture.Id(951).ToString("D"),
            ["tenantId"] = tenant ?? AuthorityPolicy.Tenant,
            ["displayName"] = "", ["email"] = "", ["userPrincipalName"] = ""
        });
        var response = "{\"responder\":" + responder + ",\"approverResponse\":"
            + CanonicalJson.Quote(responseOutcome) + ",\"requestDate\":"
            + CanonicalJson.Quote(clock.AddSeconds(-64).ToString("O")) + ",\"responseDate\":"
            + CanonicalJson.Quote(responded ?? clock.AddSeconds(-22).ToString("O"))
            + ",\"comments\":\"\"}";
        var fields = CanonicalJson.Object(new Dictionary<string, string>
        {
            ["name"] = (approvalId ?? Fixture.Id(970)).ToString("D"),
            ["title"] = title ?? "Synthetic correlation fixture",
            ["details"] = details ?? "Synthetic packet; no authority",
            ["outcome"] = outcome, ["requestDate"] = requested ?? clock.AddSeconds(-65).ToString("O"),
            ["completionDate"] = completed ?? clock.AddSeconds(-21).ToString("O"),
            ["responseSummary"] = "", ["expirationDate"] = "", ["priority"] = ""
        });
        return fields.Substring(0, fields.Length - 1) + ",\"responses\":"
            + (responseList ?? "[" + response + "]") + "}";
    }

    private static ApprovalResponseEvidence CorrelateApproval(string body, DateTime? now = null)
        => ApprovalResponseEvidence.Correlate(body, Fixture.Id(970), Fixture.Id(951),
            "Synthetic correlation fixture", CanonicalJson.Hash("Synthetic packet; no authority"),
            ApprovalNow.AddMinutes(-2), ApprovalNow.AddMinutes(1), now ?? ApprovalNow);

    [TestMethod]
    public void BasicResponseShapeCorrelatesPacketReviewerAndTime()
    {
        var result = CorrelateApproval(ApprovalBody());
        Assert.AreEqual(Fixture.Id(970), result.ApprovalId);
        Assert.AreEqual(ApprovalNow.AddSeconds(-22), result.RespondedAtUtc);
        Assert.AreEqual(ApprovalNow.AddSeconds(-21), result.CompletedAtUtc);
    }

    [TestMethod]
    public void CancelledSucceededActionBodyCannotBecomeApproval()
        => Assert.ThrowsException<HoldException>(() =>
            CorrelateApproval(ApprovalBody(outcome: "", responseList: "[]")));

    [DataTestMethod]
    [DataRow("reject")]
    [DataRow("different-response")]
    [DataRow("reviewer")]
    [DataRow("tenant")]
    [DataRow("changed-details")]
    [DataRow("old-request")]
    [DataRow("future-response")]
    [DataRow("completion-before-response")]
    [DataRow("no-timezone")]
    [DataRow("missing-response")]
    [DataRow("duplicate-response")]
    [DataRow("wrong-approval")]
    [DataRow("wrong-title")]
    [DataRow("duplicate-outcome")]
    public void UncorrelatedOrUnresolvedApprovalEvidenceIsRejected(string defect)
    {
        var body = defect switch
        {
            "reject" => ApprovalBody(outcome: "Reject", responseOutcome: "Reject"),
            "different-response" => ApprovalBody(responseOutcome: "Reject"),
            "reviewer" => ApprovalBody(reviewer: Fixture.Id(952).ToString("D")),
            "tenant" => ApprovalBody(tenant: Fixture.Id(953).ToString("D")),
            "changed-details" => ApprovalBody(details: "Changed packet"),
            "old-request" => ApprovalBody(requested: "2026-11-20T17:00:00Z"),
            "future-response" => ApprovalBody(responded: "2026-11-20T18:02:00Z"),
            "completion-before-response" => ApprovalBody(completed: "2026-11-20T18:00:00Z"),
            "no-timezone" => ApprovalBody(completed: "2026-11-20T18:00:39"),
            "missing-response" => ApprovalBody(responseList: "[]"),
            "duplicate-response" => ApprovalBody(responseList: "[{},{}]"),
            "wrong-approval" => ApprovalBody().Replace(Fixture.Id(970).ToString("D"), Fixture.Id(971).ToString("D")),
            "wrong-title" => ApprovalBody().Replace("Synthetic correlation fixture", "Different title"),
            "duplicate-outcome" => ApprovalBody().Replace("\"outcome\":\"Approve\"",
                "\"outcome\":\"Approve\",\"outcome\":\"Reject\""),
            _ => throw new InvalidOperationException("Unknown test defect")
        };
        Assert.ThrowsException<HoldException>(() => CorrelateApproval(body));
    }

    [TestMethod]
    public void CorrelatedResponseCannotBeUsedAtOrAfterItsAuthorizedExpiry()
        => Assert.ThrowsException<HoldException>(() =>
            CorrelateApproval(ApprovalBody(), ApprovalNow.AddMinutes(1)));

    private static PolicyAdoptionEvidence ReviewedPolicy(PolicyFixture f)
    {
        var packet = new PolicyReviewPacket(f.F.Policy, f.Trust, f.Expected(), f.Trust.AuthorizationId,
            f.Trust.Revision, PolicyApprovalState.Approved, f.Snapshot.SourceManifestHash,
            f.Snapshot.ComponentManifestHash, f.F.Now.AddMinutes(-2), f.F.Now.AddMinutes(1),
            f.Snapshot.ExpiresAtUtc);
        var body = ApprovalBody(details: packet.Details, title: packet.Title, referenceNow: f.F.Now);
        return PolicyAdoptionEvidence.Correlate(packet, Fixture.Id(970), body, f.F.Now);
    }

    private static StandingPolicyRevision PrepareReviewed(PolicyFixture f, PolicyAdoptionEvidence review,
        Guid? recorder = null, Guid? requestId = null, DateTime? now = null)
        => f.Preparation.PrepareReviewedRevision(requestId ?? f.Trust.AuthorizationId,
            recorder ?? f.F.Policy.Control.UserId, review, null, f.Expected(), Array.Empty<Guid>(),
            f, now ?? f.F.Now);

    [TestMethod]
    public void ReviewedPolicySeparatesHumanDecisionFromServiceRecordingAndBindsEvaluation()
    {
        var f = new PolicyFixture();
        var review = ReviewedPolicy(f);
        var before = f.F.Rows.Count;
        var revision = PrepareReviewed(f, review);
        Assert.AreEqual(f.Trust.PolicyOwner.UserId, revision.OwnerUserId);
        Assert.AreEqual(f.F.Policy.Control.UserId, revision.RecordedByUserId);
        Assert.AreEqual(f.F.Now.AddSeconds(-22), revision.ApprovedAtUtc);
        Assert.AreEqual(f.F.Now, revision.RecordedAtUtc);
        f.Snapshot.ApprovedAtUtc = revision.ApprovedAtUtc;
        f.Snapshot.EffectiveAtUtc = revision.EffectiveAtUtc;
        var receipt = f.Receipt(Fixture.Id(980), revision, f.Expected(revision.Id));
        Assert.AreEqual(revision.Id, receipt.PolicyRevisionId);
        Assert.AreEqual(before, f.F.Rows.Count);
        Assert.AreEqual(0, f.F.CasAttempts);
    }

    [DataTestMethod]
    [DataRow("human-recorder")]
    [DataRow("evaluator-recorder")]
    [DataRow("new-request")]
    [DataRow("expired-review")]
    [DataRow("changed-destination")]
    public void UnreviewedOrReboundServiceRecordingIsRejected(string defect)
    {
        var f = new PolicyFixture();
        var review = ReviewedPolicy(f);
        if (defect == "changed-destination") f.Trust.Destination = "changed";
        Assert.ThrowsException<HoldException>(() => PrepareReviewed(f, review,
            recorder: defect == "human-recorder" ? f.Trust.PolicyOwner.UserId
                : defect == "evaluator-recorder" ? f.Caller : null,
            requestId: defect == "new-request" ? Fixture.Id(999) : null,
            now: defect == "expired-review" ? f.F.Now.AddMinutes(1) : null));
    }

    [TestMethod]
    public void ReadinessResponseCannotAdoptARealPolicyPacket()
    {
        var f = new PolicyFixture();
        var packet = ReviewedPolicy(f).Packet;
        Assert.ThrowsException<HoldException>(() => PolicyAdoptionEvidence.Correlate(packet,
            Fixture.Id(970), ApprovalBody(referenceNow: f.F.Now), f.F.Now));
    }

    [DataTestMethod]
    [DataRow("source")]
    [DataRow("components")]
    [DataRow("hold")]
    public void ReviewedPolicyCannotAuthorizeChangedBaselineOrClearOtherHolds(string defect)
    {
        var f = new PolicyFixture();
        var revision = PrepareReviewed(f, ReviewedPolicy(f));
        f.Snapshot.ApprovedAtUtc = revision.ApprovedAtUtc;
        f.Snapshot.EffectiveAtUtc = revision.EffectiveAtUtc;
        if (defect == "source") f.Snapshot.SourceManifestHash = CanonicalJson.Hash("changed source");
        if (defect == "components") f.Snapshot.ComponentManifestHash = CanonicalJson.Hash("changed components");
        if (defect == "hold") f.Snapshot.Review = ReviewState.Hold;
        Assert.ThrowsException<HoldException>(() =>
            f.Receipt(Fixture.Id(980), revision, f.Expected(revision.Id)));
    }

    [TestMethod]
    public void WithdrawalRequiresItsOwnReviewedPacketAndServiceRecording()
    {
        var f = new PolicyFixture();
        var initial = PrepareReviewed(f, ReviewedPolicy(f));
        var now = f.F.Now.AddMinutes(3);
        var packet = new PolicyReviewPacket(f.F.Policy, f.Trust, f.Expected(initial.Id),
            Fixture.Id(991), "synthetic-withdrawal-2", PolicyApprovalState.Withdrawn,
            f.Snapshot.SourceManifestHash, f.Snapshot.ComponentManifestHash,
            f.F.Now.AddMinutes(1), now.AddMinutes(1), null);
        var body = ApprovalBody(details: packet.Details, title: packet.Title,
            referenceNow: now, approvalId: Fixture.Id(992));
        var review = PolicyAdoptionEvidence.Correlate(packet, Fixture.Id(992), body, now);
        var withdrawn = f.Preparation.PrepareReviewedRevision(Fixture.Id(991),
            f.F.Policy.Control.UserId, review, initial, f.Expected(initial.Id),
            new[] { initial.Id }, f, now);
        Assert.AreEqual(PolicyApprovalState.Withdrawn, withdrawn.State);
        Assert.AreEqual(2, withdrawn.Sequence);
        Assert.AreEqual(initial.Id, withdrawn.PreviousRevisionId);
        Assert.AreEqual(f.F.Policy.Control.UserId, withdrawn.RecordedByUserId);
        Assert.AreEqual(PolicyApprovalState.Approved, initial.State);
        Assert.IsNull(withdrawn.ExpiresAtUtc);
        Assert.ThrowsException<HoldException>(() => f.Preparation.PrepareEvaluation(
            Fixture.Id(993), f.Scope.Id, f.Sponsor.Id, f.Caller, withdrawn,
            f.Expected(withdrawn.Id), Array.Empty<Guid>(), f, now));
    }

    [DataTestMethod]
    [DataRow("unreviewed-parent")]
    [DataRow("review-before-parent-recorded")]
    public void ReviewedRevisionCannotUseUnreviewedOrNotYetRecordedParent(string defect)
    {
        var f = new PolicyFixture();
        var initial = defect == "unreviewed-parent" ? f.InitialRevision()
            : PrepareReviewed(f, ReviewedPolicy(f));
        var now = f.F.Now.AddMinutes(3);
        var packet = new PolicyReviewPacket(f.F.Policy, f.Trust, f.Expected(initial.Id),
            Fixture.Id(991), "synthetic-withdrawal-2", PolicyApprovalState.Withdrawn,
            f.Snapshot.SourceManifestHash, f.Snapshot.ComponentManifestHash,
            f.F.Now.AddMinutes(defect == "review-before-parent-recorded" ? -2 : 1),
            now.AddMinutes(1), null);
        var body = ApprovalBody(details: packet.Details, title: packet.Title,
            referenceNow: now, approvalId: Fixture.Id(992));
        var review = PolicyAdoptionEvidence.Correlate(packet, Fixture.Id(992), body, now);
        Assert.ThrowsException<HoldException>(() => f.Preparation.PrepareReviewedRevision(
            Fixture.Id(991), f.F.Policy.Control.UserId, review, initial,
            f.Expected(initial.Id), new[] { initial.Id }, f, now));
    }

    private sealed class NativeApprovalService : IOrganizationService
    {
        private readonly PolicyFixture fixture;
        internal readonly Principal Producer = new()
        { UserId = Fixture.Id(996), ObjectId = Fixture.Id(997), ApplicationId = Fixture.Id(998) };
        internal readonly Dictionary<string, Entity> Rows = new();
        internal string Defect = "";
        internal int WhoReads;
        internal int ApprovalReads;
        internal int QueryReads;
        internal int MetadataReads;
        internal int PrivilegeReads;

        internal NativeApprovalService(PolicyFixture f, PolicyReviewPacket packet)
        {
            fixture = f;
            var approval = new Entity(NativeApprovalEvidence.ApprovalTable, Fixture.Id(970)) { RowVersion = "1" };
            approval["statecode"] = new OptionSetValue(1);
            approval["statuscode"] = new OptionSetValue(192350004);
            approval["msdyn_flow_approval_title"] = packet.Title;
            approval["msdyn_flow_approval_details"] = packet.Details;
            approval["msdyn_flow_approval_result"] = "Approve";
            approval["msdyn_flow_approval_allowreassign"] = false;
            approval["msdyn_flow_approval_requesttype"] = new OptionSetValue(192350001);
            approval["msdyn_flow_approval_approvalstagekey"] = "synthetic-completed-header-stage";
            approval["createdon"] = f.F.Now.AddSeconds(-65);
            approval["msdyn_flow_approval_completedon"] = f.F.Now.AddSeconds(-21);
            approval["createdby"] = new EntityReference("systemuser", Producer.UserId);
            approval["modifiedby"] = new EntityReference("systemuser", Producer.UserId);
            Rows.Add(approval.LogicalName, approval);
            foreach (var table in new[] { NativeApprovalEvidence.RequestTable, NativeApprovalEvidence.ResponseTable })
            {
                var response = table == NativeApprovalEvidence.ResponseTable;
                var row = new Entity(table, Fixture.Id(response ? 995 : 994)) { RowVersion = "1" };
                row[table + "_approval"] = approval.ToEntityReference();
                row[table + "_stage"] = new OptionSetValue(192350001);
                row[table + "_approvalstagekey"] = "synthetic-basic-stage";
                row[table + "idx_owninguserid"] = f.Trust.PolicyOwner.UserId.ToString("D").ToUpperInvariant();
                row["ownerid"] = new EntityReference("systemuser", f.Trust.PolicyOwner.UserId);
                row["createdon"] = f.F.Now.AddSeconds(response ? -22 : -64);
                // Native observed service creator is not the nominated human.
                row["createdby"] = new EntityReference("systemuser", Fixture.Id(996));
                row["modifiedby"] = new EntityReference("systemuser", Producer.UserId);
                if (response)
                {
                    row["statecode"] = new OptionSetValue(1);
                    row["statuscode"] = new OptionSetValue(192350002);
                    row[table + "_response"] = "Approve";
                }
                else
                {
                    row[table + "_allowreassignment"] = false;
                    row[table + "_responseoptionstype"] = new OptionSetValue(192350001);
                }
                Rows.Add(table, row);
            }
        }

        private static Entity Project(Entity row, ColumnSet columns)
        {
            Assert.IsFalse(columns.AllColumns);
            Assert.IsFalse(columns.Columns.Any(c => c.Contains("comments") || c.Contains("additionalfields")
                || c.Contains("name")));
            var copy = new Entity(row.LogicalName, row.Id) { RowVersion = row.RowVersion };
            foreach (var field in row.Attributes.Where(p => columns.Columns.Contains(p.Key)))
                copy[field.Key] = field.Value;
            return copy;
        }

        public OrganizationResponse Execute(OrganizationRequest request)
        {
            if (request is RetrieveEntityRequest entity)
            {
                MetadataReads++;
                Assert.AreEqual(EntityFilters.Privileges, entity.EntityFilters);
                Assert.IsFalse(entity.RetrieveAsIfPublished);
                var tables = new[] { NativeApprovalEvidence.ApprovalTable,
                    NativeApprovalEvidence.RequestTable, NativeApprovalEvidence.ResponseTable };
                var index = Array.IndexOf(tables, entity.LogicalName);
                Assert.IsTrue(index >= 0);
                var id = Fixture.Id(980 + index);
                if (Defect == "duplicate-privilege") id = Fixture.Id(980);
                if (Defect == "changed-privilege" && MetadataReads > 3) id = Fixture.Id(989 + index);
                var privilegeJson = "{\"PrivilegeId\":\""
                    + (Defect == "empty-privilege-id" ? Guid.Empty : id).ToString("D")
                    + "\",\"PrivilegeType\":" + (int)PrivilegeType.Read + "}";
                var privilegesJson = Defect == "missing-read" ? "[]" :
                    Defect == "duplicate-read" ? "[" + privilegeJson + "," + privilegeJson + "]" :
                    "[" + privilegeJson + "]";
                var metadataJson = "{\"LogicalName\":\""
                    + (Defect == "foreign-table" ? "unrelated" : entity.LogicalName)
                    + "\",\"Privileges\":" + privilegesJson + "}";
                using var stream = new MemoryStream(Encoding.UTF8.GetBytes(metadataJson));
                var metadata = (EntityMetadata)new DataContractJsonSerializer(typeof(EntityMetadata)).ReadObject(stream)!;
                var metadataResult = new RetrieveEntityResponse();
                metadataResult.Results["EntityMetadata"] = metadata;
                return metadataResult;
            }
            if (request is RetrieveUserPrivilegeByPrivilegeIdRequest privilege)
            {
                PrivilegeReads++;
                Assert.AreEqual(fixture.F.Policy.Control.UserId, privilege.UserId);
                if (Defect == "privilege-sdk-fault") throw new InvalidOperationException("Synthetic privilege fault");
                var grant = new RolePrivilege
                {
                    PrivilegeId = Defect == "foreign-privilege" ? Fixture.Id(999) : privilege.PrivilegeId,
                    BusinessUnitId = Defect == "foreign-business-unit" ? Fixture.Id(999) : fixture.F.Policy.BusinessUnitId,
                    Depth = Defect == "local-read" || (Defect == "revoked-read" && PrivilegeReads > 3)
                        ? PrivilegeDepth.Local : PrivilegeDepth.Global
                };
                var privilegeResult = new RetrieveUserPrivilegeByPrivilegeIdResponse();
                privilegeResult.Results["RolePrivileges"] = Defect == "missing-grant" ? Array.Empty<RolePrivilege>() :
                    Defect == "foreign-extra-grant" ? new[] { grant, new RolePrivilege
                    { PrivilegeId = privilege.PrivilegeId, BusinessUnitId = Fixture.Id(999), Depth = PrivilegeDepth.Basic } } :
                    new[] { grant };
                return privilegeResult;
            }
            Assert.IsInstanceOfType<WhoAmIRequest>(request);
            WhoReads++;
            var result = new WhoAmIResponse();
            result.Results["OrganizationId"] = Defect == "organization" ? Fixture.Id(999) : fixture.F.Policy.OrganizationId;
            result.Results["UserId"] = Defect == "reader" ? fixture.Caller : fixture.F.Policy.Control.UserId;
            return result;
        }

        public Entity Retrieve(string table, Guid id, ColumnSet columns)
        {
            if (table == "systemuser")
            {
                if (id == Producer.UserId)
                {
                    var producer = new Entity("systemuser", id);
                    producer["azureactivedirectoryobjectid"] = Producer.ObjectId;
                    producer["applicationid"] = Producer.ApplicationId;
                    producer["businessunitid"] = new EntityReference("businessunit", fixture.F.Policy.BusinessUnitId);
                    producer["accessmode"] = new OptionSetValue(4);
                    producer["isdisabled"] = Defect == "disabled-producer";
                    return Project(producer, columns);
                }
                return Project(fixture.F.Read(table, id), columns);
            }
            Assert.AreEqual(NativeApprovalEvidence.ApprovalTable, table);
            Assert.AreEqual(Fixture.Id(970), id);
            ApprovalReads++;
            var result = Project(Rows[table], columns);
            if (Defect == "changed-approval" && ApprovalReads == 2) result.RowVersion = "2";
            return result;
        }

        public EntityCollection RetrieveMultiple(QueryBase queryBase)
        {
            QueryReads++;
            if (Defect == "sdk-fault") throw new InvalidOperationException("Synthetic read fault");
            var query = (QueryExpression)queryBase;
            Assert.AreEqual(2, query.TopCount);
            Assert.AreEqual(1, query.Criteria.Conditions.Count);
            Assert.AreEqual(query.EntityName + "_approval", query.Criteria.Conditions[0].AttributeName);
            Assert.AreEqual(ConditionOperator.Equal, query.Criteria.Conditions[0].Operator);
            Assert.AreEqual(Fixture.Id(970), query.Criteria.Conditions[0].Values.Single());
            Assert.AreEqual(0, query.Criteria.Filters.Count);
            var row = Project(Rows[query.EntityName], query.ColumnSet);
            var result = new EntityCollection();
            if (Defect != "missing-response" || query.EntityName != NativeApprovalEvidence.ResponseTable)
                result.Entities.Add(row);
            if (Defect == "duplicate" || (Defect == "new-second-pass-response" && QueryReads == 4))
                result.Entities.Add(row);
            if (Defect == "paged") result.MoreRecords = true;
            if (Defect == "replaced-response" && QueryReads == 4) row.Id = Fixture.Id(999);
            return result;
        }

        public Guid Create(Entity entity) => throw new InvalidOperationException("Unexpected write");
        public void Update(Entity entity) => throw new InvalidOperationException("Unexpected write");
        public void Delete(string table, Guid id) => throw new InvalidOperationException("Unexpected write");
        public void Associate(string table, Guid id, Relationship relationship, EntityReferenceCollection related)
            => throw new InvalidOperationException("Unexpected write");
        public void Disassociate(string table, Guid id, Relationship relationship, EntityReferenceCollection related)
            => throw new InvalidOperationException("Unexpected write");
    }

    [TestMethod]
    public void NativeReadCorrelatesLinkedRecordsWithoutConfusingServiceCreatorAndHumanResponder()
    {
        var f = new PolicyFixture();
        var packet = ReviewedPolicy(f).Packet;
        var service = new NativeApprovalService(f, packet);
        var adoption = PolicyAdoptionEvidence.ReadNative(service, f.F.Policy, f.Trust, packet,
            service.Producer, Fixture.Id(970), f.F.Now);
        Assert.AreEqual(Fixture.Id(994), adoption.NativeEvidence!.RequestId);
        Assert.AreEqual(Fixture.Id(995), adoption.NativeEvidence.ResponseId);
        Assert.AreEqual(f.Trust.PolicyOwner.ObjectId, adoption.Response.ReviewerObjectId);
        Assert.AreEqual(f.F.Now.AddSeconds(-22), adoption.Response.RespondedAtUtc);
        Assert.AreEqual(f.F.Policy.Control.UserId, PrepareReviewed(f, adoption).RecordedByUserId);
        Assert.AreEqual(1, service.WhoReads);
        Assert.AreEqual(2, service.ApprovalReads);
        Assert.AreEqual(4, service.QueryReads);
        Assert.AreEqual(6, service.MetadataReads);
        Assert.AreEqual(6, service.PrivilegeReads);
        Assert.AreEqual(service.Producer.ObjectId, adoption.NativeEvidence.ProducerObjectId);
        Assert.AreEqual(service.Producer.ApplicationId, adoption.NativeEvidence.ProducerApplicationId);
    }

    [DataTestMethod]
    [DataRow("foreign-table")]
    [DataRow("missing-read")]
    [DataRow("duplicate-read")]
    [DataRow("empty-privilege-id")]
    [DataRow("duplicate-privilege")]
    [DataRow("missing-grant")]
    [DataRow("local-read")]
    [DataRow("foreign-privilege")]
    [DataRow("foreign-business-unit")]
    [DataRow("foreign-extra-grant")]
    [DataRow("changed-privilege")]
    [DataRow("revoked-read")]
    public void NativeReadRejectsUnprovedOrChangedCompleteVisibility(string defect)
    {
        var f = new PolicyFixture();
        var packet = ReviewedPolicy(f).Packet;
        var service = new NativeApprovalService(f, packet) { Defect = defect };
        Assert.ThrowsException<HoldException>(() => PolicyAdoptionEvidence.ReadNative(
            service, f.F.Policy, f.Trust, packet, service.Producer, Fixture.Id(970), f.F.Now));
        if (defect != "changed-privilege" && defect != "revoked-read")
            Assert.AreEqual(0, service.ApprovalReads);
    }

    [TestMethod]
    public void NativeReadDoesNotRetryUnavailableEffectiveVisibility()
    {
        var f = new PolicyFixture();
        var packet = ReviewedPolicy(f).Packet;
        var service = new NativeApprovalService(f, packet) { Defect = "privilege-sdk-fault" };
        Assert.ThrowsException<InvalidOperationException>(() => PolicyAdoptionEvidence.ReadNative(
            service, f.F.Policy, f.Trust, packet, service.Producer, Fixture.Id(970), f.F.Now));
        Assert.AreEqual(1, service.PrivilegeReads);
        Assert.AreEqual(0, service.ApprovalReads);
    }

    [DataTestMethod]
    [DataRow("header-createdby")]
    [DataRow("header-modifiedby")]
    [DataRow("request-createdby")]
    [DataRow("request-modifiedby")]
    [DataRow("response-createdby")]
    [DataRow("response-modifiedby")]
    [DataRow("header-on-behalf")]
    [DataRow("request-on-behalf")]
    [DataRow("response-on-behalf")]
    [DataRow("header-modified-on-behalf")]
    [DataRow("request-modified-on-behalf")]
    [DataRow("response-modified-on-behalf")]
    [DataRow("missing-createdby")]
    [DataRow("team-creator")]
    [DataRow("disabled-producer")]
    [DataRow("wrong-producer-object")]
    [DataRow("wrong-producer-app")]
    [DataRow("human-producer")]
    [DataRow("control-producer")]
    [DataRow("empty-producer")]
    public void NativeReadRejectsUnboundProducerOrForeignRecordOrigin(string defect)
    {
        var f = new PolicyFixture();
        var packet = ReviewedPolicy(f).Packet;
        var service = new NativeApprovalService(f, packet) { Defect = defect };
        var expected = new Principal
        {
            UserId = service.Producer.UserId, ObjectId = service.Producer.ObjectId,
            ApplicationId = service.Producer.ApplicationId
        };
        var approval = service.Rows[NativeApprovalEvidence.ApprovalTable];
        var request = service.Rows[NativeApprovalEvidence.RequestTable];
        var response = service.Rows[NativeApprovalEvidence.ResponseTable];
        switch (defect)
        {
            case "header-createdby": approval["createdby"] = new EntityReference("systemuser", f.Trust.PolicyOwner.UserId); break;
            case "header-modifiedby": approval["modifiedby"] = new EntityReference("systemuser", f.Trust.PolicyOwner.UserId); break;
            case "request-createdby": request["createdby"] = new EntityReference("systemuser", f.Trust.PolicyOwner.UserId); break;
            case "request-modifiedby": request["modifiedby"] = new EntityReference("systemuser", f.Trust.PolicyOwner.UserId); break;
            case "response-createdby": response["createdby"] = new EntityReference("systemuser", f.Trust.PolicyOwner.UserId); break;
            case "response-modifiedby": response["modifiedby"] = new EntityReference("systemuser", f.Trust.PolicyOwner.UserId); break;
            case "header-on-behalf": approval["createdonbehalfby"] = new EntityReference("systemuser", Fixture.Id(999)); break;
            case "request-on-behalf": request["createdonbehalfby"] = new EntityReference("systemuser", Fixture.Id(999)); break;
            case "response-on-behalf": response["createdonbehalfby"] = new EntityReference("systemuser", Fixture.Id(999)); break;
            case "header-modified-on-behalf": approval["modifiedonbehalfby"] = new EntityReference("systemuser", Fixture.Id(999)); break;
            case "request-modified-on-behalf": request["modifiedonbehalfby"] = new EntityReference("systemuser", Fixture.Id(999)); break;
            case "response-modified-on-behalf": response["modifiedonbehalfby"] = new EntityReference("systemuser", Fixture.Id(999)); break;
            case "missing-createdby": response.Attributes.Remove("createdby"); break;
            case "team-creator": response["createdby"] = new EntityReference("team", service.Producer.UserId); break;
            case "wrong-producer-object": expected.ObjectId = Fixture.Id(999); break;
            case "wrong-producer-app": expected.ApplicationId = Fixture.Id(999); break;
            case "human-producer": expected.ApplicationId = Guid.Empty; break;
            case "control-producer": expected = f.F.Policy.Control; break;
            case "empty-producer": expected = new Principal(); break;
        }
        Assert.ThrowsException<HoldException>(() => PolicyAdoptionEvidence.ReadNative(
            service, f.F.Policy, f.Trust, packet, expected, Fixture.Id(970), f.F.Now));
    }

    [DataTestMethod]
    [DataRow("organization")]
    [DataRow("reader")]
    [DataRow("cancelled")]
    [DataRow("saved-response")]
    [DataRow("packet")]
    [DataRow("response-owner")]
    [DataRow("index-owner")]
    [DataRow("team-owner")]
    [DataRow("reassignment")]
    [DataRow("reassigned-from")]
    [DataRow("stage")]
    [DataRow("request-type")]
    [DataRow("approval-link")]
    [DataRow("old-request")]
    [DataRow("no-utc")]
    [DataRow("assignment-before-request")]
    [DataRow("missing-response")]
    [DataRow("duplicate")]
    [DataRow("paged")]
    [DataRow("changed-approval")]
    [DataRow("replaced-response")]
    [DataRow("new-second-pass-response")]
    public void NativeReadRejectsUnresolvedMismatchedOrChangedEvidence(string defect)
    {
        var f = new PolicyFixture();
        var packet = ReviewedPolicy(f).Packet;
        var service = new NativeApprovalService(f, packet) { Defect = defect };
        var approval = service.Rows[NativeApprovalEvidence.ApprovalTable];
        var request = service.Rows[NativeApprovalEvidence.RequestTable];
        var response = service.Rows[NativeApprovalEvidence.ResponseTable];
        switch (defect)
        {
            case "cancelled": approval["statuscode"] = new OptionSetValue(192350006); break;
            case "saved-response": response["statuscode"] = new OptionSetValue(192350001); break;
            case "packet": approval["msdyn_flow_approval_details"] = "synthetic readiness only"; break;
            case "response-owner": response["ownerid"] = new EntityReference("systemuser", Fixture.Id(999)); break;
            case "index-owner": response["msdyn_flow_approvalresponseidx_owninguserid"] = Fixture.Id(999).ToString("D"); break;
            case "team-owner": response["ownerid"] = new EntityReference("team", f.Trust.PolicyOwner.UserId); break;
            case "reassignment": request["msdyn_flow_approvalrequest_allowreassignment"] = true; break;
            case "reassigned-from": request["msdyn_flow_approvalrequest_reassignedfrom"] = request.ToEntityReference(); break;
            case "stage": response["msdyn_flow_approvalresponse_approvalstagekey"] = "different"; break;
            case "request-type": approval["msdyn_flow_approval_requesttype"] = new OptionSetValue(192350002); break;
            case "approval-link": response["msdyn_flow_approvalresponse_approval"] = new EntityReference(NativeApprovalEvidence.ApprovalTable, Fixture.Id(999)); break;
            case "old-request": approval["createdon"] = f.F.Now.AddDays(-1); break;
            case "no-utc": response["createdon"] = DateTime.SpecifyKind(f.F.Now.AddSeconds(-22), DateTimeKind.Unspecified); break;
            case "assignment-before-request": request["createdon"] = f.F.Now.AddSeconds(-66); break;
        }
        Assert.ThrowsException<HoldException>(() => PolicyAdoptionEvidence.ReadNative(service,
            f.F.Policy, f.Trust, packet, service.Producer, Fixture.Id(970), f.F.Now));
    }

    [TestMethod]
    public void NativeReadDoesNotRetryOrConvertSdkFailureToApproval()
    {
        var f = new PolicyFixture();
        var packet = ReviewedPolicy(f).Packet;
        var service = new NativeApprovalService(f, packet) { Defect = "sdk-fault" };
        Assert.ThrowsException<InvalidOperationException>(() => PolicyAdoptionEvidence.ReadNative(
            service, f.F.Policy, f.Trust, packet, service.Producer, Fixture.Id(970), f.F.Now));
        Assert.AreEqual(1, service.QueryReads);
    }
}
