using System;
using System.Collections.Generic;
using System.Linq;
using System.Xml.Linq;
using Capstone.NativeAuthority;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using Microsoft.Xrm.Sdk;
using Microsoft.Xrm.Sdk.Messages;

namespace Capstone.NativeAuthority.Tests;

[TestClass]
public sealed class AdapterTests
{
    [TestMethod]
    public void SyntheticPipelineUsesRealSdkCasAndPublishesHeadOnlyAfterCoreCreate()
    {
        var f = new Fixture();
        var scope = f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId);
        Assert.AreEqual(scope.Id.ToString("D"),
            f.Read(AuthorityRules.Head, f.Source.HeadId).GetAttributeValue<string>("cap_currentscopeid"));
        Assert.AreEqual(f.Source.Makers[0].UserId, scope.GetAttributeValue<EntityReference>("createdby").Id);
        Assert.AreEqual(2, f.CasAttempts);
        Assert.IsTrue(f.RequestedServiceUsers.All(id => id.HasValue && id.Value != Guid.Empty));
        var sponsor = f.RunPipeline(f.SponsorRequest(scope), f.Source.Sponsor.UserId);
        var board = f.RunPipeline(f.BoardRequest(scope, sponsor), f.Source.Board.UserId);
        f.Rules.RequireEligible(board, f, DateTime.UtcNow);
    }

    [TestMethod]
    public void CasConflictIsAHoldWithoutRetryOrAnyRecordCreation()
    {
        var f = new Fixture { FailCas = true };
        var before = f.Read(AuthorityRules.Head, f.Source.HeadId);
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId));
        Assert.AreEqual(1, f.CasAttempts);
        Assert.AreEqual(before.RowVersion, f.Read(AuthorityRules.Head, f.Source.HeadId).RowVersion);
        Assert.IsFalse(f.Rows.Keys.Any(k => k.Item1 == AuthorityRules.Scope));
    }

    [TestMethod]
    public void MissingHeadIsAHoldAndNeverCreatesAControlRow()
    {
        var f = new Fixture();
        f.Rows.Remove((AuthorityRules.Head, f.Source.HeadId));
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId));
        Assert.AreEqual(0, f.CasAttempts);
        Assert.IsFalse(f.Rows.ContainsKey((AuthorityRules.Head, f.Source.HeadId)));
    }

    [TestMethod]
    public void PostoperationFailureRollsBackHeadAndAuthorityInTheLocalSimulation()
    {
        var f = new Fixture { TamperAfterCreate = true };
        var head = f.Read(AuthorityRules.Head, f.Source.HeadId);
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId));
        Assert.AreEqual(head.RowVersion, f.Read(AuthorityRules.Head, f.Source.HeadId).RowVersion);
        Assert.IsFalse(f.Rows.Keys.Any(k => k.Item1 == AuthorityRules.Scope));
    }

    [TestMethod]
    public void FailedPostCreateHeadPublicationRollsBackTheAlreadyCreatedScopeInSimulation()
    {
        var f = new Fixture { FailCasOnAttempt = 2 };
        var before = f.Read(AuthorityRules.Head, f.Source.HeadId);
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId));
        Assert.AreEqual(2, f.CasAttempts);
        Assert.AreEqual(before.RowVersion, f.Read(AuthorityRules.Head, f.Source.HeadId).RowVersion);
        Assert.IsFalse(f.Rows.Keys.Any(k => k.Item1 == AuthorityRules.Scope));
    }

    [TestMethod]
    public void UnexpectedEffectiveControlPrivilegeIsAHoldNotAnAcceptedBaseline()
    {
        var f = new Fixture { ExtraControlPrivilege = true };
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId));
        Assert.AreEqual(0, f.CasAttempts);
    }

    [TestMethod]
    public void TeamInheritedBasicAggregateDoesNotHideTheRequiredEffectiveLocalDepth()
    {
        var f = new Fixture { TeamInheritedControlPrivileges = true };
        var scope = f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId);
        Assert.AreEqual(scope.Id.ToString("D"),
            f.Read(AuthorityRules.Head, f.Source.HeadId)["cap_currentscopeid"]);
        Assert.AreEqual(14, f.EffectivePrivilegeChecks);
    }

    [DataTestMethod]
    [DataRow("team-global-head")]
    [DataRow("insufficient-local-depth")]
    [DataRow("foreign-privilege")]
    [DataRow("foreign-business-unit")]
    [DataRow("empty-response")]
    [DataRow("missing-response")]
    [DataRow("unavailable")]
    public void AggregateSevenRightsCannotSubstituteForExactEffectivePrivilegeDepth(string defect)
    {
        var f = new Fixture
        { TeamInheritedControlPrivileges = true, EffectivePrivilegeDefect = defect };
        var before = f.Read(AuthorityRules.Head, f.Source.HeadId);
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId));
        Assert.AreEqual(0, f.CasAttempts);
        Assert.AreEqual(before.RowVersion, f.Read(AuthorityRules.Head, f.Source.HeadId).RowVersion);
    }

    [TestMethod]
    public void CompetingExpectedScopeVersionCannotCreateAnotherCurrentScope()
    {
        var f = new Fixture();
        var second = f.ScopeRequest(510);
        var first = f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId);
        var head = f.Read(AuthorityRules.Head, f.Source.HeadId);
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(second, f.Source.Makers[0].UserId));
        Assert.AreEqual(head.RowVersion, f.Read(AuthorityRules.Head, f.Source.HeadId).RowVersion);
        Assert.AreEqual(1, f.Rows.Values.Count(r => r.LogicalName == AuthorityRules.Scope));
        Assert.AreEqual(first.Id.ToString("D"), head.GetAttributeValue<string>("cap_currentscopeid"));
    }

    [TestMethod]
    public void UniqueBackstopRejectsReplayAndChangedDecisionWithoutChangingHistory()
    {
        var f = new Fixture();
        var scope = f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId);
        var sponsor = f.RunPipeline(f.SponsorRequest(scope), f.Source.Sponsor.UserId);
        var replay = f.SponsorRequest(scope);
        replay["cap_sponsorconditions"] = "Changed replay payload";
        var head = f.Read(AuthorityRules.Head, f.Source.HeadId);
        Assert.ThrowsException<System.ServiceModel.FaultException<OrganizationServiceFault>>(() =>
            f.RunPipeline(replay, f.Source.Sponsor.UserId));
        Assert.AreEqual(head.RowVersion, f.Read(AuthorityRules.Head, f.Source.HeadId).RowVersion);
        Assert.AreEqual(sponsor["cap_sponsorconditions"],
            f.Read(AuthorityRules.Sponsor, sponsor.Id)["cap_sponsorconditions"]);
        var anotherRequestId = f.SponsorRequest(scope, 599);
        Assert.ThrowsException<System.ServiceModel.FaultException<OrganizationServiceFault>>(() =>
            f.RunPipeline(anotherRequestId, f.Source.Sponsor.UserId));
    }

    [DataTestMethod]
    [DataRow("not-transaction")]
    [DataRow("async")]
    [DataRow("impersonated")]
    [DataRow("nested")]
    [DataRow("other-organization")]
    [DataRow("unknown-step")]
    [DataRow("bypass")]
    public void AdapterRejectsUnsupportedContextBeforeWriting(string defect)
    {
        var f = new Fixture();
        f.Context = f.MakeContext(f.ScopeRequest(), f.Source.Makers[0].UserId);
        var values = ((ContextProxy)(object)f.Context).Values;
        if (defect == "not-transaction") values["IsInTransaction"] = false;
        if (defect == "async") values["Mode"] = 1;
        if (defect == "impersonated") values["InitiatingUserId"] = f.Policy.SetupAdminId;
        if (defect == "nested") { values["Depth"] = 2; values["ParentContext"] = f.Context; }
        if (defect == "other-organization") values["OrganizationId"] = Fixture.Id(999);
        if (defect == "unknown-step")
            values["OwningExtension"] = new EntityReference("sdkmessageprocessingstep", Fixture.Id(999));
        if (defect == "bypass")
            f.Context.InputParameters["BypassBusinessLogicExecution"] = "CustomSync";
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            new AuthorityPlugin("", f.SecureConfiguration()).Execute(f));
        Assert.AreEqual(0, f.CasAttempts);
    }

    [DataTestMethod]
    [DataRow("Update")]
    [DataRow("Delete")]
    [DataRow("Upsert")]
    [DataRow("Assign")]
    [DataRow("GrantAccess")]
    [DataRow("ModifyAccess")]
    [DataRow("RevokeAccess")]
    [DataRow("Associate")]
    [DataRow("Disassociate")]
    [DataRow("Merge")]
    [DataRow("SetState")]
    [DataRow("CreateMultiple")]
    [DataRow("UpdateMultiple")]
    [DataRow("UpsertMultiple")]
    [DataRow("DeleteMultiple")]
    [DataRow("Create")]
    public void HistoryAndAlternateWritePathsAreDenied(string message)
    {
        var f = new Fixture();
        f.Context = f.MakeContext(new Entity(AuthorityRules.Scope, Fixture.Id(500)),
            f.Source.Makers[0].UserId, message: message);
        Assert.ThrowsException<InvalidPluginExecutionException>(() => new AuthorityMutationGuard(f.Policy).Execute(f));
    }

    [TestMethod]
    public void ADirectControlApplicationUpdateCannotForgeTheInternalParent()
    {
        var f = new Fixture();
        var target = new Entity(AuthorityRules.Head, f.Source.HeadId);
        target["cap_currentscopeversion"] = 100;
        f.Context = f.MakeContext(target, f.Policy.Control.UserId, message: "Update");
        Assert.ThrowsException<InvalidPluginExecutionException>(() => new AuthorityMutationGuard(f.Policy).Execute(f));
    }

    [DataTestMethod]
    [DataRow("cap_authorityhead")]
    [DataRow("cap_governanceobservation")]
    public void PostSeedCreateGuardDeniesControlOrCollectorCreatingAnotherCanonicalRow(string table)
    {
        var f = new Fixture();
        foreach (var caller in new[] { f.Policy.Control.UserId, f.Policy.Collector.UserId })
        {
            f.Context = f.MakeContext(new Entity(table, Fixture.Id(999)), caller);
            Assert.ThrowsException<InvalidPluginExecutionException>(() =>
                new AuthorityMutationGuard(f.Policy).Execute(f));
        }
        Assert.IsFalse(f.Rows.Keys.Any(k => k.Item2 == Fixture.Id(999)));
    }

    [TestMethod]
    public void StaleSdkRowversionCannotAcquireTheHead()
    {
        var f = new Fixture();
        var head = f.Read(AuthorityRules.Head, f.Source.HeadId);
        var patch = new Entity(AuthorityRules.Head, head.Id) { RowVersion = head.RowVersion };
        patch["cap_locktoken"] = Guid.NewGuid().ToString();
        f.Put(head);
        Assert.ThrowsException<System.ServiceModel.FaultException<OrganizationServiceFault>>(() =>
            f.Execute(new UpdateRequest { Target = patch, ConcurrencyBehavior = ConcurrencyBehavior.IfRowVersionMatches }));
    }

    [TestMethod]
    public void CollectorRefreshParticipatesInTheHeadTransactionWithoutResurrectingChangedScope()
    {
        var f = new Fixture();
        var records = f.Approved();
        var update = new Entity(AuthorityRules.Observation, f.Source.ObservationId);
        update["cap_observedat"] = DateTime.UtcNow.AddMilliseconds(-1);
        f.RunPipeline(update, f.Policy.Collector.UserId, "Update");
        f.Rules.RequireEligible(records.Board, f, DateTime.UtcNow);
        Assert.AreEqual(1, f.Read(AuthorityRules.Head, f.Source.HeadId)["cap_canonicalrevision"]);
        var changed = new Entity(AuthorityRules.Observation, f.Source.ObservationId);
        changed["cap_sourceetag"] = "W/\"71\"";
        changed["cap_observedat"] = DateTime.UtcNow.AddMilliseconds(-1);
        f.RunPipeline(changed, f.Policy.Collector.UserId, "Update");
        Assert.AreEqual(2, f.Read(AuthorityRules.Head, f.Source.HeadId)["cap_canonicalrevision"]);
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(records.Board, f, DateTime.UtcNow));
        Assert.AreEqual(records.Board.RowVersion, f.Read(AuthorityRules.Board, records.Board.Id).RowVersion);
    }

    [TestMethod]
    public void CollectorCannotClaimChangedMetadataUnderTheSameSourceEtag()
    {
        var f = new Fixture();
        var observation = f.Read(AuthorityRules.Observation, f.Source.ObservationId);
        var update = new Entity(AuthorityRules.Observation, observation.Id);
        var text = ((string)observation["cap_metadatajson"]).Replace("Synthetic pilot", "Changed pilot");
        update["cap_metadatajson"] = text;
        update["cap_sourcehash"] = CanonicalJson.Hash(text);
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(update, f.Policy.Collector.UserId, "Update"));
        Assert.AreEqual(observation["cap_sourcehash"],
            f.Read(AuthorityRules.Observation, observation.Id)["cap_sourcehash"]);
    }

    [DataTestMethod]
    [DataRow("missing-provenance")]
    [DataRow("etag-regression")]
    [DataRow("time-regression")]
    [DataRow("other-collector")]
    public void CollectorCannotAdvanceAuthorityWithUnresolvedOrRegressiveProvenance(string defect)
    {
        var f = new Fixture();
        var before = f.Read(AuthorityRules.Head, f.Source.HeadId);
        var update = new Entity(AuthorityRules.Observation, f.Source.ObservationId);
        if (defect == "missing-provenance")
        {
            var row = f.Read(AuthorityRules.Observation, f.Source.ObservationId);
            row.Attributes.Remove("cap_sourceetag");
            f.Put(row);
        }
        if (defect == "etag-regression") update["cap_sourceetag"] = "W/\"69\"";
        if (defect == "time-regression") update["cap_observedat"] = f.Now.AddMinutes(-2);
        if (update.Attributes.Count == 0) update["cap_reviewstate"] = "needs_business_evidence";
        var user = defect == "other-collector" ? f.Source.Makers[0].UserId : f.Policy.Collector.UserId;
        Assert.ThrowsException<InvalidPluginExecutionException>(() => f.RunPipeline(update, user, "Update"));
        Assert.AreEqual(before.RowVersion, f.Read(AuthorityRules.Head, f.Source.HeadId).RowVersion);
    }

    [TestMethod]
    public void ChangedObservedSourceNeedsANewScopeAndNewIndependentDecisions()
    {
        var f = new Fixture();
        var previous = f.Approved();
        var update = new Entity(AuthorityRules.Observation, f.Source.ObservationId);
        update["cap_sourceetag"] = "W/\"71\"";
        f.RunPipeline(update, f.Policy.Collector.UserId, "Update");
        var newScope = f.ScopeRequest(510);
        newScope["cap_scopeversion"] = 2;
        var scope = f.RunPipeline(newScope, f.Source.Makers[0].UserId);
        var oldSponsorBoardRequest = f.BoardRequest(scope, previous.Sponsor, 512);
        Assert.ThrowsException<InvalidPluginExecutionException>(() =>
            f.RunPipeline(oldSponsorBoardRequest, f.Source.Board.UserId));
        var sponsor = f.RunPipeline(f.SponsorRequest(scope, 511), f.Source.Sponsor.UserId);
        var board = f.RunPipeline(f.BoardRequest(scope, sponsor, 512), f.Source.Board.UserId);
        f.Rules.RequireEligible(board, f, DateTime.UtcNow);
        Assert.ThrowsException<HoldException>(() => f.Rules.RequireEligible(previous.Board, f, DateTime.UtcNow));
    }

    [TestMethod]
    public void PublicAdapterUsesTheVerifiedNamedAccountWithoutAcceptingPayloadHumanPresence()
    {
        var f = new Fixture();
        var scope = f.RunPipeline(f.ScopeRequest(), f.Source.Makers[0].UserId);
        Assert.AreEqual(f.Source.Makers[0].UserId,
            scope.GetAttributeValue<EntityReference>("createdby").Id);
        var forged = f.SponsorRequest(scope);
        forged["cap_humanreviewacknowledged"] = true;
        f.Context = f.MakeContext(forged, f.Source.Sponsor.UserId);
        var plugin = new AuthorityPlugin("", f.SecureConfiguration());
        var attemptsBefore = f.CasAttempts;
        var error = Assert.ThrowsException<InvalidPluginExecutionException>(() => plugin.Execute(f));
        StringAssert.Contains(error.Message, "client-protected-or-unknown-column");
        Assert.AreEqual(attemptsBefore, f.CasAttempts);
    }

    [TestMethod]
    public void ConfigurationRequiresAnExplicitRosterAndCannotEnableABypassFlag()
    {
        var f = new Fixture();
        Assert.ThrowsException<HoldException>(() => AuthorityPolicy.Parse(""));
        var root = XElement.Parse(f.SecureConfiguration());
        root.SetAttributeValue("humanValidated", "true");
        Assert.ThrowsException<HoldException>(() => AuthorityPolicy.Parse(root.ToString()));
    }

    [DataTestMethod]
    [DataRow("unknown")]
    [DataRow("setup-admin")]
    [DataRow("application")]
    [DataRow("disabled")]
    [DataRow("business-unit")]
    [DataRow("object-id")]
    public void PublicAdapterDeniesUnverifiedNamedAccountBeforeHeadCas(string defect)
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
        Assert.ThrowsException<InvalidPluginExecutionException>(() => f.RunPipeline(f.ScopeRequest(), caller));
        Assert.AreEqual(0, f.CasAttempts);
    }

    [TestMethod]
    public void PublicAdapterRequiresCompleteNominationConfiguration()
    {
        var f = new Fixture();
        var root = XElement.Parse(f.SecureConfiguration());
        root.Elements("Source").First().Element("Sponsor")!.Remove();
        Assert.ThrowsException<HoldException>(() => new AuthorityPlugin("", root.ToString()));
    }
}
