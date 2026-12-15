using System;
using System.Linq;
using Capstone.NativeAuthority;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using Microsoft.Xrm.Sdk;

namespace Capstone.NativeAuthority.Tests;

[TestClass]
public sealed class AuthorityTests
{
    [TestMethod]
    public void IndependentDecisionsBindToTheActualScopeSponsorAndCurrentEvidence()
    {
        var f = new Fixture();
        var records = f.Approved();
        f.Rules.RequireEligible(records.Board, f, f.Now);
        Assert.AreEqual(records.Scope["cap_evidencehash"], records.Board["cap_evidencehash"]);
        Assert.AreEqual(records.Scope.RowVersion, records.Sponsor["cap_scoperowversion"]);
        Assert.AreEqual(records.Sponsor.RowVersion, records.Board["cap_sponsorrowversion"]);
    }

    [DataTestMethod]
    [DataRow("unknown")]
    [DataRow("application")]
    [DataRow("disabled")]
    [DataRow("business-unit")]
    [DataRow("object-id")]
    [DataRow("setup-admin")]
    public void HumanIdentityCannotComeFromPayloadOrAnUnverifiedRoster(string defect)
    {
        var f = new Fixture();
        var caller = f.Source.Makers[0].UserId;
        if (defect == "unknown") caller = Fixture.Id(999);
        else if (defect == "setup-admin") caller = f.Policy.SetupAdminId;
        else
        {
            var user = f.Read("systemuser", caller);
            if (defect == "application") user["applicationid"] = Fixture.Id(999);
            if (defect == "disabled") user["isdisabled"] = true;
            if (defect == "business-unit") user["businessunitid"] = new EntityReference("businessunit", Fixture.Id(999));
            if (defect == "object-id") user["azureactivedirectoryobjectid"] = Fixture.Id(999);
            f.Put(user);
        }
        Assert.ThrowsException<HoldException>(() => f.Rules.Prepare(f.ScopeRequest(), caller, f, f.Now));
    }

    [DataTestMethod]
    [DataRow("cap_evidencehash")]
    [DataRow("cap_policyrevision")]
    [DataRow("cap_canonicalrevision")]
    [DataRow("cap_nominatedsponsor")]
    [DataRow("createdby")]
    [DataRow("createdon")]
    [DataRow("createdonbehalfby")]
    [DataRow("overriddencreatedon")]
    [DataRow("ownerid")]
    public void ClientCannotPopulateProtectedAttributionOrBindingFields(string field)
    {
        var f = new Fixture();
        var request = f.ScopeRequest();
        request[field] = "forged";
        Assert.ThrowsException<HoldException>(() =>
            f.Rules.Prepare(request, f.Source.Makers[0].UserId, f, f.Now));
    }

    [DataTestMethod]
    [DataRow("missing-time")]
    [DataRow("future")]
    [DataRow("expired")]
    [DataRow("tampered-json")]
    [DataRow("missing-etag")]
    [DataRow("wrong-tenant")]
    [DataRow("wrong-environment")]
    [DataRow("wrong-record")]
    [DataRow("missing-rowversion")]
    public void CanonicalEvidenceIsFailClosed(string defect)
    {
        var f = new Fixture();
        var row = f.Read(AuthorityRules.Observation, f.Source.ObservationId);
        if (defect == "missing-time") row.Attributes.Remove("cap_observedat");
        if (defect == "future") row["cap_observedat"] = f.Now.AddTicks(1);
        if (defect == "expired") row["cap_observedat"] = f.Now.AddMinutes(-15).AddTicks(-1);
        if (defect == "tampered-json") row["cap_metadatajson"] = ((string)row["cap_metadatajson"]).Replace("Synthetic", "Forged");
        if (defect == "missing-etag") row.Attributes.Remove("cap_sourceetag");
        if (defect == "wrong-tenant") row["cap_tenantid"] = Fixture.Id(999).ToString("D");
        if (defect == "wrong-environment") row["cap_environmentid"] = Fixture.Id(999).ToString("D");
        if (defect == "wrong-record") row.Id = Fixture.Id(999);
        if (defect == "missing-rowversion") row.RowVersion = null;
        Assert.ThrowsException<HoldException>(() =>
        {
            f.Rules.ValidateObservation(row, f.Source, f.Now);
            AuthorityRules.Version(row);
        });
    }

    [TestMethod]
    public void ExactlyFifteenMinutesIsEligibleButOneTickLaterIsNot()
    {
        var f = new Fixture();
        var records = f.Approved();
        var observed = (DateTime)f.Read(AuthorityRules.Observation, f.Source.ObservationId)["cap_observedat"];
        f.Rules.RequireEligible(records.Board, f, observed.AddMinutes(15));
        Assert.ThrowsException<HoldException>(() =>
            f.Rules.RequireEligible(records.Board, f, observed.AddMinutes(15).AddTicks(1)));
        Assert.IsNotNull(f.Read(AuthorityRules.Board, records.Board.Id));
    }

    [DataTestMethod]
    [DataRow("wrong-observation")]
    [DataRow("stale-observation-version")]
    [DataRow("forged-hash")]
    [DataRow("duplicate-json")]
    [DataRow("boolean-schema")]
    [DataRow("second-reference")]
    public void EvidenceReferencesMustMatchTheCanonicalSnapshot(string defect)
    {
        var f = new Fixture();
        var request = f.ScopeRequest();
        var json = (string)request["cap_evidencejson"];
        if (defect == "wrong-observation") json = json.Replace(f.Source.ObservationId.ToString(), Fixture.Id(999).ToString());
        if (defect == "stale-observation-version")
            json = json.Replace("\"row_version\":\"" + f.Read(AuthorityRules.Observation, f.Source.ObservationId).RowVersion,
                "\"row_version\":\"999");
        if (defect == "forged-hash")
            json = json.Replace((string)f.Read(AuthorityRules.Observation, f.Source.ObservationId)["cap_sourcehash"], new string('a', 64));
        if (defect == "duplicate-json") json = json.Replace("\"schema_version\":1", "\"schema_version\":1,\"schema_version\":1");
        if (defect == "boolean-schema") json = json.Replace("\"schema_version\":1", "\"schema_version\":true");
        if (defect == "second-reference") json = json.Replace("}]}", "},{\"kind\":\"governance_observation\"}]}");
        request["cap_evidencejson"] = json;
        Assert.ThrowsException<HoldException>(() =>
            f.Rules.Prepare(request, f.Source.Makers[0].UserId, f, f.Now));
    }

    [DataTestMethod]
    [DataRow("scope-version")]
    [DataRow("scope-rowversion")]
    [DataRow("nomination")]
    [DataRow("scope-content")]
    [DataRow("superseded-scope")]
    [DataRow("policy-revision")]
    [DataRow("canonical-revision")]
    public void SponsorshipCannotAcceptStaleOrSubstitutedScope(string defect)
    {
        var f = new Fixture();
        var scope = f.AcceptKernel(f.ScopeRequest(), f.Source.Makers[0].UserId);
        var request = f.SponsorRequest(scope);
        if (defect == "scope-version") request["cap_scopeversion"] = 2;
        if (defect == "scope-rowversion") request["cap_scoperowversion"] = "999";
        if (defect == "nomination") scope["cap_nominatedsponsor"] = Fixture.Id(999).ToString();
        if (defect == "scope-content") scope["cap_usageboundary"] = "Write orders";
        if (defect == "policy-revision") scope["cap_policyrevision"] = "another-policy";
        if (defect == "canonical-revision") scope["cap_canonicalrevision"] = 2;
        if (new[] { "nomination", "scope-content", "policy-revision", "canonical-revision" }.Contains(defect)) f.Put(scope);
        if (defect == "superseded-scope")
        {
            var head = f.Read(AuthorityRules.Head, f.Source.HeadId);
            head["cap_currentscopeid"] = Fixture.Id(999).ToString("D");
            f.Put(head);
        }
        Assert.ThrowsException<HoldException>(() =>
            f.Rules.Prepare(request, f.Source.Sponsor.UserId, f, f.Now));
    }

    [DataTestMethod]
    [DataRow("maker")]
    [DataRow("sponsor")]
    [DataRow("declined")]
    [DataRow("foreign-scope")]
    [DataRow("sponsor-version")]
    [DataRow("sponsor-hash")]
    [DataRow("missing-conditions")]
    public void BoardMustBeIndependentAndBindAnAcceptedSponsor(string defect)
    {
        var f = new Fixture();
        var scope = f.AcceptKernel(f.ScopeRequest(), f.Source.Makers[0].UserId);
        var sponsorRequest = f.SponsorRequest(scope);
        if (defect == "declined") sponsorRequest["cap_attestation"] = new OptionSetValue(100000001);
        var sponsor = f.AcceptKernel(sponsorRequest, f.Source.Sponsor.UserId);
        if (defect == "foreign-scope") sponsor["cap_scopeversionid"] = new EntityReference(AuthorityRules.Scope, Fixture.Id(999));
        if (defect == "sponsor-hash") sponsor["cap_evidencehash"] = new string('a', 64);
        if (defect == "foreign-scope" || defect == "sponsor-hash") f.Put(sponsor);
        var request = f.BoardRequest(scope, sponsor);
        if (defect == "sponsor-version") request["cap_sponsorrowversion"] = "999";
        if (defect == "missing-conditions") request.Attributes.Remove("cap_approvalconditions");
        var caller = defect == "maker" ? f.Source.Makers[0].UserId
            : defect == "sponsor" ? f.Source.Sponsor.UserId : f.Source.Board.UserId;
        Assert.ThrowsException<HoldException>(() => f.Rules.Prepare(request, caller, f, f.Now));
    }

    [TestMethod]
    public void PolicyRejectsIdentityAliasingAndBoardMakerOverlap()
    {
        var f = new Fixture();
        f.Source.Board = f.Source.Makers[0];
        Assert.ThrowsException<HoldException>(() => f.Policy.Validate());
    }

    [TestMethod]
    public void UnchangedCanonicalRefreshCanRestoreFreshnessWithoutChangingHistory()
    {
        var f = new Fixture();
        var records = f.Approved();
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(records.Board, f, f.Now.AddMinutes(16)));
        var observation = f.Read(AuthorityRules.Observation, f.Source.ObservationId);
        observation["cap_observedat"] = f.Now.AddMinutes(16);
        f.Put(observation);
        var head = f.Read(AuthorityRules.Head, f.Source.HeadId);
        head["cap_observationrowversion"] = observation.RowVersion;
        f.Put(head);
        f.Rules.RequireEligible(records.Board, f, f.Now.AddMinutes(16));
        Assert.AreEqual(records.Scope.RowVersion, f.Read(AuthorityRules.Scope, records.Scope.Id).RowVersion);
    }

    [TestMethod]
    public void ObservedChangeAndReturnToOldHashDoesNotResurrectAnOldDecision()
    {
        var f = new Fixture();
        var records = f.Approved();
        var head = f.Read(AuthorityRules.Head, f.Source.HeadId);
        head["cap_canonicalrevision"] = 3;
        f.Put(head);
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(records.Board, f, f.Now));
    }

    [TestMethod]
    public void RejectionRemainsHistoryButNeverBecomesReuseEligibility()
    {
        var f = new Fixture();
        var scope = f.AcceptKernel(f.ScopeRequest(), f.Source.Makers[0].UserId);
        var sponsor = f.AcceptKernel(f.SponsorRequest(scope), f.Source.Sponsor.UserId);
        var request = f.BoardRequest(scope, sponsor);
        request["cap_decision"] = new OptionSetValue(100000001);
        var rejected = f.AcceptKernel(request, f.Source.Board.UserId);
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(rejected, f, f.Now));
        Assert.AreEqual(100000001, f.Read(AuthorityRules.Board, rejected.Id)
            .GetAttributeValue<OptionSetValue>("cap_decision").Value);
    }

    [TestMethod]
    public void DetachedApprovedCloneCannotOverrideThePersistedBoardRejection()
    {
        var f = new Fixture();
        var scope = f.AcceptKernel(f.ScopeRequest(), f.Source.Makers[0].UserId);
        var sponsor = f.AcceptKernel(f.SponsorRequest(scope), f.Source.Sponsor.UserId);
        var request = f.BoardRequest(scope, sponsor);
        request["cap_decision"] = new OptionSetValue(100000001);
        var rejected = f.AcceptKernel(request, f.Source.Board.UserId);
        var detached = Fixture.Clone(rejected);
        detached["cap_decision"] = new OptionSetValue(100000000);
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(detached, f, f.Now));
        Assert.AreEqual(100000001, f.Read(AuthorityRules.Board, rejected.Id)
            .GetAttributeValue<OptionSetValue>("cap_decision").Value);
    }

    [TestMethod]
    public void UnknownBoardIdentifierCannotBorrowAnApprovedSnapshot()
    {
        var f = new Fixture();
        var records = f.Approved();
        var detached = Fixture.Clone(records.Board);
        detached.Id = Fixture.Id(999);
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(detached, f, f.Now));
    }

    [TestMethod]
    public void EligibilityUsesOnlyTheIdentifierFromCallerSuppliedBoardContent()
    {
        var f = new Fixture();
        var records = f.Approved();
        var identifierOnly = new Entity(AuthorityRules.Board, records.Board.Id);
        f.Rules.RequireEligible(identifierOnly, f, f.Now);
        identifierOnly["cap_decision"] = new OptionSetValue(100000001);
        identifierOnly["cap_sourcebotid"] = Fixture.Id(999).ToString("D");
        identifierOnly.RowVersion = "not-a-rowversion";
        f.Rules.RequireEligible(identifierOnly, f, f.Now);
    }

    [TestMethod]
    public void DisabledNamedReviewerWithholdsReuseRatherThanTransferringTheirDecision()
    {
        var f = new Fixture();
        var records = f.Approved();
        var reviewer = f.Read("systemuser", f.Source.Board.UserId);
        reviewer["isdisabled"] = true;
        f.Put(reviewer);
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(records.Board, f, f.Now));
    }

    [DataTestMethod]
    [DataRow("missing")]
    [DataRow("malformed")]
    [DataRow("lookup")]
    [DataRow("zero")]
    [DataRow("foreign")]
    public void TextHeadPointerMustBeTheExactCanonicalNonzeroScopeIdentifier(string defect)
    {
        var f = new Fixture();
        var records = f.Approved();
        var head = f.Read(AuthorityRules.Head, f.Source.HeadId);
        if (defect == "missing") head.Attributes.Remove("cap_currentscopeid");
        if (defect == "malformed") head["cap_currentscopeid"] = records.Scope.Id.ToString("N");
        if (defect == "lookup") head["cap_currentscopeid"] = records.Scope.ToEntityReference();
        if (defect == "zero") head["cap_currentscopeid"] = Guid.Empty.ToString("D");
        if (defect == "foreign") head["cap_currentscopeid"] = Fixture.Id(999).ToString("D");
        f.Put(head);
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(records.Board, f, f.Now));
    }
}
