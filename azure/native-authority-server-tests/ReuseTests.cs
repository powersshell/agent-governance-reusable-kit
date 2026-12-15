using System;
using System.Linq;
using System.Xml.Linq;
using Capstone.NativeAuthority;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using Microsoft.Xrm.Sdk;
using Microsoft.Xrm.Sdk.Messages;

namespace Capstone.NativeAuthority.Tests;

[TestClass]
public sealed class ReuseTests
{
    [TestMethod]
    public void ApprovedStoredIdentifiersProduceOnlyServerBoundEvidenceAfterHeadCas()
    {
        var f = new Fixture();
        var records = f.Approved();
        f.EnableReuse();
        var context = f.MakeReuseContext(records.Board.Id);
        context.OutputParameters["Result"] = "forged prior success";
        context.OutputParameters["Eligible"] = true;
        var result = CanonicalJson.Parse(f.RunReuse(context));
        Assert.AreEqual(1, f.CasAttempts);
        Assert.AreEqual(1, context.OutputParameters.Count);
        Assert.AreEqual("eligible_observed_scope", CanonicalJson.Text(result, "decision"));
        Assert.AreEqual("human_board", CanonicalJson.Text(result, "decision_basis"));
        Assert.AreEqual(records.Board.Id.ToString("D"), CanonicalJson.Text(result, "authority_record_id"));
        Assert.AreEqual(f.Policy.Revision, CanonicalJson.Text(result, "authority_policy_revision"));
        Assert.AreEqual(context.UserId.ToString("D"), CanonicalJson.Text(result, "evaluator_user_id"));
        Assert.AreEqual(context.InputParameters["RequestId"], CanonicalJson.Text(result, "request_id"));
        Assert.AreEqual(context.UserId.ToString("D"), CanonicalJson.Text(result, "caller_user_id"));
        Assert.AreEqual(f.Policy.Reuse!.Callers[0].Principal.ObjectId.ToString("D"),
            CanonicalJson.Text(result, "caller_object_id"));
        Assert.AreEqual(f.Source.BotId.ToString("D"), CanonicalJson.Text(result, "source_bot_id"));
        Assert.AreEqual(records.Board.Id.ToString("D"), CanonicalJson.Text(result, "board_decision_id"));
        Assert.AreEqual(records.Board.RowVersion, CanonicalJson.Text(result, "board_row_version"));
        Assert.AreEqual(records.Scope.Id.ToString("D"), CanonicalJson.Text(result, "scope_id"));
        Assert.AreEqual(records.Sponsor.Id.ToString("D"), CanonicalJson.Text(result, "sponsor_attestation_id"));
        Assert.AreEqual(records.Board["cap_approvalconditions"], CanonicalJson.Text(result, "approval_conditions"));
        Assert.AreEqual(f.Read(AuthorityRules.Head, f.Source.HeadId).RowVersion,
            CanonicalJson.Text(result, "head_row_version"));
        var observation = f.Read(AuthorityRules.Observation, f.Source.ObservationId);
        Assert.AreEqual(observation.RowVersion, CanonicalJson.Text(result, "observation_row_version"));
        Assert.AreEqual(DateTime.SpecifyKind((DateTime)observation["cap_observedat"], DateTimeKind.Utc)
            .AddMinutes(15).ToString("O"), CanonicalJson.Text(result, "evidence_expires_at_utc"));
        Assert.IsTrue(f.RequestedServiceUsers.All(id => id == f.Policy.Control.UserId));
        Assert.AreEqual(records.Board.RowVersion, f.Read(AuthorityRules.Board, records.Board.Id).RowVersion);
    }

    [DataTestMethod]
    [DataRow("unknown")]
    [DataRow("wrong-source")]
    [DataRow("disabled")]
    [DataRow("object")]
    [DataRow("application")]
    public void ReuseRejectsUnboundOrChangedApplicationCallerBeforeCas(string defect)
    {
        var f = new Fixture();
        var records = f.Approved();
        f.EnableReuse();
        var context = f.MakeReuseContext(records.Board.Id);
        var values = ((ContextProxy)(object)context).Values;
        if (defect == "unknown")
            values["UserId"] = values["InitiatingUserId"] = Fixture.Id(999);
        else if (defect == "wrong-source")
            context.InputParameters["SourceBotId"] = f.Policy.Sources[1].BotId.ToString("D");
        else
        {
            var user = f.Read("systemuser", context.UserId);
            if (defect == "disabled") user["isdisabled"] = true;
            if (defect == "object") user["azureactivedirectoryobjectid"] = Fixture.Id(999);
            if (defect == "application") user["applicationid"] = Fixture.Id(999);
            f.Put(user);
        }
        Assert.ThrowsException<InvalidPluginExecutionException>(() => f.RunReuse(context));
        Assert.AreEqual(0, f.CasAttempts);
        Assert.AreEqual(0, context.OutputParameters.Count);
    }

    [DataTestMethod]
    [DataRow("missing-transaction")]
    [DataRow("participant-step")]
    [DataRow("wrong-message")]
    [DataRow("wrong-organization")]
    [DataRow("impersonated")]
    [DataRow("nested")]
    [DataRow("async")]
    [DataRow("main-operation")]
    public void ReuseRequiresItsExactDirectSynchronousTransactionalStep(string defect)
    {
        var f = new Fixture();
        f.EnableReuse();
        var context = f.MakeReuseContext(Fixture.Id(502));
        context.OutputParameters["Result"] = "forged prior success";
        var values = ((ContextProxy)(object)context).Values;
        if (defect == "missing-transaction") values["IsInTransaction"] = false;
        if (defect == "participant-step")
            values["OwningExtension"] = new EntityReference("sdkmessageprocessingstep",
                f.Policy.ParticipantStepIds.First());
        if (defect == "wrong-message") values["MessageName"] = "cap_ArbitraryAction";
        if (defect == "wrong-organization") values["OrganizationId"] = Fixture.Id(999);
        if (defect == "impersonated") values["InitiatingUserId"] = f.Policy.SetupAdminId;
        if (defect == "nested") { values["Depth"] = 2; values["ParentContext"] = context; }
        if (defect == "async") values["Mode"] = 1;
        if (defect == "main-operation") values["Stage"] = 30;
        Assert.ThrowsException<InvalidPluginExecutionException>(() => f.RunReuse(context));
        Assert.AreEqual(0, f.CasAttempts);
        Assert.AreEqual(0, f.RequestedServiceUsers.Count);
        Assert.AreEqual(0, context.OutputParameters.Count);
    }

    [DataTestMethod]
    [DataRow("approved-field")]
    [DataRow("entity-payload")]
    [DataRow("noncanonical-id")]
    [DataRow("bypass")]
    public void ReuseAcceptsOnlyTheThreeCanonicalIdentifierStrings(string defect)
    {
        var f = new Fixture();
        f.EnableReuse();
        var context = f.MakeReuseContext(Fixture.Id(502));
        if (defect == "approved-field") context.InputParameters["cap_decision"] = 100000000;
        if (defect == "entity-payload")
            context.InputParameters["BoardDecisionId"] = new Entity(AuthorityRules.Board, Fixture.Id(502));
        if (defect == "noncanonical-id")
            context.InputParameters["RequestId"] = Fixture.Id(750).ToString("B");
        if (defect == "bypass") context.InputParameters["BypassBusinessLogicExecution"] = "CustomSync";
        Assert.ThrowsException<InvalidPluginExecutionException>(() => f.RunReuse(context));
        Assert.AreEqual(0, f.CasAttempts);
        Assert.AreEqual(0, context.OutputParameters.Count);
    }

    [DataTestMethod]
    [DataRow("stale")]
    [DataRow("held-board")]
    [DataRow("unknown-board")]
    [DataRow("cross-source")]
    [DataRow("conflict")]
    public void ReuseFailurePublishesNoOutputAndRollsBackHeadInSimulation(string defect)
    {
        var f = new Fixture();
        var records = f.Approved();
        f.EnableReuse();
        var context = f.MakeReuseContext(records.Board.Id);
        var source = f.Source;
        if (defect == "stale")
        {
            var observation = f.Read(AuthorityRules.Observation, f.Source.ObservationId);
            observation["cap_observedat"] = f.Now.AddMinutes(-16);
            f.Put(observation);
        }
        if (defect == "held-board")
        {
            var board = f.Read(AuthorityRules.Board, records.Board.Id);
            board["cap_decision"] = new OptionSetValue(100000001);
            f.Put(board);
        }
        if (defect == "unknown-board") context.InputParameters["BoardDecisionId"] = Fixture.Id(999).ToString("D");
        if (defect == "cross-source")
        {
            source = f.Policy.Sources[1];
            var values = ((ContextProxy)(object)context).Values;
            values["UserId"] = values["InitiatingUserId"] = f.Policy.Reuse!.Callers[1].Principal.UserId;
            context.InputParameters["SourceBotId"] = source.BotId.ToString("D");
        }
        if (defect == "conflict") f.FailCas = true;
        var before = f.Read(AuthorityRules.Head, source.HeadId);
        context.OutputParameters["Result"] = "forged prior success";
        Assert.ThrowsException<InvalidPluginExecutionException>(() => f.RunReuse(context));
        Assert.AreEqual(1, f.CasAttempts);
        Assert.AreEqual(before.RowVersion, f.Read(AuthorityRules.Head, source.HeadId).RowVersion);
        Assert.AreEqual(0, context.OutputParameters.Count);
    }

    [DataTestMethod]
    [DataRow("other-head")]
    [DataRow("scope-pointer")]
    [DataRow("participant-step")]
    public void ReuseHeadGuardAllowsOnlyItsSourceLockTokenFromTheSeparateActionStep(string defect)
    {
        var f = new Fixture();
        f.EnableReuse();
        var parent = f.MakeReuseContext(Fixture.Id(502));
        var headId = defect == "other-head" ? f.Policy.Sources[1].HeadId : f.Source.HeadId;
        var before = f.Read(AuthorityRules.Head, headId);
        var patch = new Entity(AuthorityRules.Head, headId) { RowVersion = before.RowVersion };
        patch["cap_locktoken"] = Guid.NewGuid().ToString("D");
        if (defect == "scope-pointer") patch["cap_currentscopeid"] = Fixture.Id(500).ToString("D");
        if (defect == "participant-step")
            ((ContextProxy)(object)parent).Values["OwningExtension"] =
                new EntityReference("sdkmessageprocessingstep", f.Policy.ParticipantStepIds.First());
        parent.SharedVariables[AuthorityPlugin.Prefix + "internalhead"] = headId.ToString("D");
        parent.SharedVariables[AuthorityPlugin.Prefix + "internalfields"] =
            string.Join(",", patch.Attributes.Keys.OrderBy(k => k, StringComparer.Ordinal));
        f.Context = parent;
        Assert.ThrowsException<InvalidPluginExecutionException>(() => f.Execute(new UpdateRequest
        { Target = patch, ConcurrencyBehavior = ConcurrencyBehavior.IfRowVersionMatches }));
        Assert.AreEqual(before.RowVersion, f.Read(AuthorityRules.Head, headId).RowVersion);
    }

    [DataTestMethod]
    [DataRow("absent")]
    [DataRow("participant-step")]
    [DataRow("dynamic-message")]
    [DataRow("human-caller")]
    [DataRow("control-caller")]
    [DataRow("missing-source")]
    public void ReuseConfigurationCannotBorrowAnExistingStepIdentityOrHumanAuthority(string defect)
    {
        var f = new Fixture();
        f.EnableReuse();
        var root = XElement.Parse(f.SecureConfiguration());
        var reuse = root.Element("Reuse")!;
        if (defect == "absent") reuse.Remove();
        if (defect == "participant-step") reuse.SetAttributeValue("step", f.Policy.ParticipantStepIds.First());
        if (defect == "dynamic-message") reuse.SetAttributeValue("message", "cap_ArbitraryAction");
        if (defect == "missing-source") reuse.Elements("Caller").Last().Remove();
        if (defect == "human-caller") reuse.Elements("Caller").First().Attribute("application")!.Remove();
        if (defect == "control-caller")
        {
            var caller = reuse.Elements("Caller").First();
            caller.SetAttributeValue("user", f.Policy.Control.UserId);
            caller.SetAttributeValue("object", f.Policy.Control.ObjectId);
            caller.SetAttributeValue("application", f.Policy.Control.ApplicationId);
        }
        Assert.ThrowsException<HoldException>(() => new ReuseDecisionPlugin("", root.ToString()));
    }
}
