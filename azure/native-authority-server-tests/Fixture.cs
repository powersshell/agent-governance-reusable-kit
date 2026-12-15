using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.ServiceModel;
using System.Xml.Linq;
using Capstone.NativeAuthority;
using Microsoft.Crm.Sdk.Messages;
using Microsoft.Xrm.Sdk;
using Microsoft.Xrm.Sdk.Messages;
using Microsoft.Xrm.Sdk.Query;

namespace Capstone.NativeAuthority.Tests;

public class ContextProxy : DispatchProxy
{
    internal readonly Dictionary<string, object?> Values = new();
    protected override object? Invoke(MethodInfo? method, object?[]? args)
    {
        var name = method!.Name;
        if (name.StartsWith("get_"))
            return Values.TryGetValue(name.Substring(4), out var value) ? value
                : method.ReturnType.IsValueType ? Activator.CreateInstance(method.ReturnType) : null;
        throw new NotSupportedException(name);
    }

    internal static IPluginExecutionContext Create(Dictionary<string, object?> values)
    {
        var result = DispatchProxy.Create<IPluginExecutionContext, ContextProxy>();
        foreach (var item in values) ((ContextProxy)(object)result).Values[item.Key] = item.Value;
        return result;
    }
}

internal sealed class Fixture : IAuthorityStore, IOrganizationService, IOrganizationServiceFactory, IServiceProvider
{
    internal readonly AuthorityPolicy Policy = new();
    internal readonly Dictionary<(string, Guid), Entity> Rows = new();
    internal AuthorityRules Rules;
    internal SourcePolicy Source => Policy.Sources[0];
    internal readonly DateTime Now = DateTime.UtcNow;
    internal IPluginExecutionContext? Context;
    internal bool FailCas;
    internal int FailCasOnAttempt;
    internal bool ExtraControlPrivilege;
    internal bool TeamInheritedControlPrivileges;
    internal string? EffectivePrivilegeDefect;
    internal int EffectivePrivilegeChecks;
    internal bool TamperAfterCreate;
    internal int CasAttempts;
    internal readonly List<Guid?> RequestedServiceUsers = new();
    private long version = 100;

    internal static Guid Id(int number) => Guid.Parse("00000000-0000-0000-0000-" + number.ToString("D12"));

    internal Fixture()
    {
        Policy.OrganizationId = Id(1);
        Policy.EnvironmentId = Id(2);
        Policy.BusinessUnitId = Id(3);
        Policy.SetupAdminId = Id(4);
        Policy.Revision = "synthetic-policy-1";
        Policy.Control = new Principal { UserId = Id(5), ObjectId = Id(105), ApplicationId = Id(205) };
        Policy.Collector = new Principal { UserId = Id(6), ObjectId = Id(106), ApplicationId = Id(206) };
        var bots = new[] { "e0e0e0e0-0000-4000-8000-000000000012", "e0e0e0e0-0000-4000-8000-000000000013" };
        for (var i = 0; i < 2; i++)
        {
            var source = new SourcePolicy
            {
                BotId = Guid.Parse(bots[i]), ObservationId = Id(20 + i), HeadId = Id(30 + i),
                Sponsor = new Principal { UserId = Id(50 + i), ObjectId = Id(150 + i) },
                Board = new Principal { UserId = Id(60 + i), ObjectId = Id(160 + i) }
            };
            source.Makers.Add(new Principal { UserId = Id(40 + i), ObjectId = Id(140 + i) });
            Policy.Sources.Add(source);
            Put(User(source.Makers[0]));
            Put(User(source.Sponsor));
            Put(User(source.Board));
            var metadata = "{\"_ownerid_value\":\"" + Id(6) + "\",\"accesscontrolpolicy\":2,"
                + "\"authenticationmode\":2,\"authenticationtrigger\":1,\"authorizedsecuritygroupids\":null,"
                + "\"botid\":\"" + source.BotId + "\",\"name\":\"Synthetic pilot\","
                + "\"publishedon\":null,\"schemaname\":\"synthetic_pilot\"}";
            var observation = new Entity(AuthorityRules.Observation, source.ObservationId);
            observation["cap_tenantid"] = AuthorityPolicy.Tenant;
            observation["cap_environmentid"] = Policy.EnvironmentId.ToString("D");
            observation["cap_sourcebotid"] = source.BotId.ToString("D");
            observation["cap_sourceschema"] = "synthetic_pilot";
            observation["cap_metadatajson"] = metadata;
            observation["cap_sourcehash"] = CanonicalJson.Hash(metadata);
            observation["cap_sourceetag"] = "W/\"70\"";
            observation["cap_observedat"] = Now.AddMinutes(-1);
            Put(observation);
            var head = new Entity(AuthorityRules.Head, source.HeadId);
            foreach (var name in new[] { "cap_tenantid", "cap_environmentid", "cap_sourcebotid",
                "cap_sourcehash", "cap_sourceetag" }) head[name] = observation[name];
            head["ownerid"] = new EntityReference("systemuser", Policy.Control.UserId);
            head["cap_observationid"] = source.ObservationId.ToString("D");
            head["cap_observationrowversion"] = observation.RowVersion;
            head["cap_canonicalrevision"] = 1;
            head["cap_currentscopeversion"] = 0;
            Put(head);
        }
        Put(User(Policy.Control));
        Put(User(Policy.Collector));
        var names = new[] { "prvReadUser", "prvReadcap_GovernanceObservation",
            "prvReadcap_BusinessScopeVersion", "prvReadcap_SponsorAttestation",
            "prvReadcap_BoardDecision", "prvReadcap_AuthorityHead", "prvWritecap_AuthorityHead" };
        for (var i = 0; i < names.Length; i++)
        {
            Policy.ControlPrivileges.Add(new ControlPrivilege
            { Id = Id(300 + i), Name = names[i], Depth = i < 5 ? "Local" : "Basic" });
            var privilege = new Entity("privilege", Id(300 + i));
            privilege["name"] = names[i];
            Put(privilege);
        }
        for (var i = 0; i < 8; i++) Policy.ParticipantStepIds.Add(Id(400 + i));
        Policy.Validate();
        Rules = new AuthorityRules(Policy);
    }

    private Entity User(Principal principal)
    {
        var user = new Entity("systemuser", principal.UserId);
        user["azureactivedirectoryobjectid"] = principal.ObjectId;
        user["applicationid"] = principal.ApplicationId;
        user["isdisabled"] = false;
        user["businessunitid"] = new EntityReference("businessunit", Policy.BusinessUnitId);
        user["accessmode"] = new OptionSetValue(principal.ApplicationId == Guid.Empty ? 0 : 4);
        return user;
    }

    internal void Put(Entity row)
    {
        row.RowVersion = (++version).ToString();
        Rows[(row.LogicalName, row.Id)] = Clone(row);
    }

    internal static Entity Clone(Entity row)
    {
        var result = new Entity(row.LogicalName, row.Id) { RowVersion = row.RowVersion };
        foreach (var entry in row.Attributes) result[entry.Key] = entry.Value;
        return result;
    }

    public Entity Read(string table, Guid id)
    {
        if (!Rows.TryGetValue((table, id), out var row)) throw new HoldException("missing-preseeded-record");
        return Clone(row);
    }

    internal Entity ScopeRequest(int command = 500)
    {
        var source = Source;
        var observation = Read(AuthorityRules.Observation, source.ObservationId);
        var scope = new Entity(AuthorityRules.Scope);
        scope["cap_name"] = "Synthetic scope";
        scope["cap_requestid"] = Id(command).ToString("D");
        scope["cap_sourcebotid"] = source.BotId.ToString("D");
        scope["cap_sourceetag"] = observation["cap_sourceetag"];
        scope["cap_scopeversion"] = 1;
        scope["cap_businesspurpose"] = "Answer fictional product questions";
        scope["cap_businessoutcome"] = "Named synthetic accountable function";
        scope["cap_successmeasure"] = "Review synthetic evidence before reuse";
        scope["cap_usageboundary"] = "Read-only fictional product information";
        scope["cap_evidencejson"] = "{\"schema_version\":1,\"items\":[{\"kind\":\"governance_observation\","
            + "\"record_id\":\"" + observation.Id + "\",\"row_version\":\"" + observation.RowVersion
            + "\",\"sha256\":\"" + observation["cap_sourcehash"] + "\"}]}";
        return scope;
    }

    internal Entity SponsorRequest(Entity scope, int command = 501)
    {
        var row = CommonDecision(AuthorityRules.Sponsor, scope, command);
        row["cap_attestation"] = new OptionSetValue(100000000);
        row["cap_sponsorconditions"] = "None; synthetic explicit acceptance";
        return row;
    }

    internal Entity BoardRequest(Entity scope, Entity sponsor, int command = 502)
    {
        var row = CommonDecision(AuthorityRules.Board, scope, command);
        row["cap_sponsorattestationid"] = sponsor.ToEntityReference();
        row["cap_sponsorrowversion"] = sponsor.RowVersion;
        row["cap_decision"] = new OptionSetValue(100000000);
        row["cap_approvalconditions"] = "Synthetic read-only scope only";
        row["cap_decisionrationale"] = "Synthetic independent review completed";
        return row;
    }

    private Entity CommonDecision(string table, Entity scope, int command)
    {
        var row = new Entity(table);
        row["cap_name"] = "Synthetic decision";
        row["cap_requestid"] = Id(command).ToString("D");
        row["cap_sourcebotid"] = scope["cap_sourcebotid"];
        row["cap_sourceetag"] = scope["cap_sourceetag"];
        row["cap_scopeversion"] = scope["cap_scopeversion"];
        row["cap_scopeversionid"] = scope.ToEntityReference();
        row["cap_scoperowversion"] = scope.RowVersion;
        return row;
    }

    internal Entity AcceptKernel(Entity request, Guid caller)
    {
        Rules.Prepare(request, caller, this, Now);
        request["createdby"] = new EntityReference("systemuser", caller);
        request["ownerid"] = new EntityReference("systemuser", caller);
        request["createdon"] = Now;
        EnforceKeys(request);
        Put(request);
        if (request.LogicalName == AuthorityRules.Scope)
        {
            var head = Read(AuthorityRules.Head, Source.HeadId);
            head["cap_currentscopeid"] = request.Id.ToString("D");
            head["cap_currentscopeversion"] = request["cap_scopeversion"];
            Put(head);
        }
        return Read(request.LogicalName, request.Id);
    }

    internal (Entity Scope, Entity Sponsor, Entity Board) Approved()
    {
        var scope = AcceptKernel(ScopeRequest(), Source.Makers[0].UserId);
        var sponsor = AcceptKernel(SponsorRequest(scope), Source.Sponsor.UserId);
        var board = AcceptKernel(BoardRequest(scope, sponsor), Source.Board.UserId);
        return (scope, sponsor, board);
    }

    internal IPluginExecutionContext MakeContext(Entity target, Guid user, int stage = 20,
        string message = "Create", ParameterCollection? shared = null)
    {
        return ContextProxy.Create(new Dictionary<string, object?>
        {
            ["OrganizationId"] = Policy.OrganizationId, ["Mode"] = 0, ["IsInTransaction"] = true,
            ["Stage"] = stage, ["UserId"] = user, ["InitiatingUserId"] = user, ["Depth"] = 1,
            ["ParentContext"] = null, ["PrimaryEntityName"] = target.LogicalName,
            ["PrimaryEntityId"] = target.Id, ["MessageName"] = message,
            ["OwningExtension"] = new EntityReference("sdkmessageprocessingstep",
                Policy.ParticipantStepIds.ElementAt(stage == 20 ? 0 : 1)),
            ["InputParameters"] = new ParameterCollection { ["Target"] = target },
            ["SharedVariables"] = shared ?? new ParameterCollection()
        });
    }

    internal void EnableReuse()
    {
        Policy.Reuse = new ReusePolicy { StepId = Id(450) };
        for (var i = 0; i < Policy.Sources.Count; i++)
        {
            var principal = new Principal
            { UserId = Id(700 + i), ObjectId = Id(800 + i), ApplicationId = Id(900 + i) };
            Policy.Reuse.Callers.Add(new ReuseCaller
            { SourceBotId = Policy.Sources[i].BotId, Principal = principal });
            Put(User(principal));
        }
        Policy.Validate();
    }

    internal IPluginExecutionContext MakeReuseContext(Guid boardId)
    {
        var caller = Policy.Reuse!.Callers[0].Principal.UserId;
        return ContextProxy.Create(new Dictionary<string, object?>
        {
            ["OrganizationId"] = Policy.OrganizationId, ["Mode"] = 0, ["IsInTransaction"] = true,
            ["Stage"] = 40, ["UserId"] = caller, ["InitiatingUserId"] = caller, ["Depth"] = 1,
            ["ParentContext"] = null, ["PrimaryEntityName"] = "", ["PrimaryEntityId"] = Guid.Empty,
            ["MessageName"] = ReusePolicy.MessageName,
            ["OwningExtension"] = new EntityReference("sdkmessageprocessingstep", Policy.Reuse.StepId),
            ["InputParameters"] = new ParameterCollection
            {
                ["SourceBotId"] = Source.BotId.ToString("D"),
                ["BoardDecisionId"] = boardId.ToString("D"),
                ["RequestId"] = Id(750).ToString("D")
            },
            ["OutputParameters"] = new ParameterCollection(), ["SharedVariables"] = new ParameterCollection()
        });
    }

    internal string RunReuse(IPluginExecutionContext context)
    {
        // Local rollback simulation only; this does not prove a native action transaction.
        var snapshot = Rows.ToDictionary(k => k.Key, k => Clone(k.Value));
        Context = context;
        try
        {
            new ReuseDecisionPlugin("", SecureConfiguration()).Execute(this);
            return (string)context.OutputParameters["Result"];
        }
        catch
        {
            Rows.Clear();
            foreach (var entry in snapshot) Rows.Add(entry.Key, entry.Value);
            throw;
        }
    }

    internal Entity RunPipeline(Entity target, Guid user, string message = "Create")
    {
        // This is a rollback simulation, NOT evidence of Dataverse isolation or ambient transactions.
        var snapshot = Rows.ToDictionary(k => k.Key, k => Clone(k.Value));
        var plugin = new AuthorityPlugin("", SecureConfiguration());
        var shared = new ParameterCollection();
        try
        {
            Context = MakeContext(target, user, 20, message, shared);
            plugin.Execute(this);
            if (message == "Create")
            {
                EnforceKeys(target);
                var row = Clone(target);
                row["createdby"] = new EntityReference("systemuser", user);
                row["ownerid"] = new EntityReference("systemuser", user);
                row["createdon"] = DateTime.UtcNow;
                if (TamperAfterCreate) row["createdonbehalfby"] = new EntityReference("systemuser", Policy.SetupAdminId);
                Put(row);
            }
            else
            {
                var row = Read(target.LogicalName, target.Id);
                foreach (var item in target.Attributes) row[item.Key] = item.Value;
                Put(row);
            }
            Context = MakeContext(target, user, 40, message, shared);
            plugin.Execute(this);
            return Read(target.LogicalName, target.Id);
        }
        catch
        {
            Rows.Clear();
            foreach (var entry in snapshot) Rows.Add(entry.Key, entry.Value);
            throw;
        }
    }

    private void EnforceKeys(Entity target)
    {
        var sameTable = Rows.Values.Where(r => r.LogicalName == target.LogicalName);
        var duplicate = sameTable.Any(r => r.Id == target.Id
            || r.GetAttributeValue<string>("cap_requestid") == target.GetAttributeValue<string>("cap_requestid"));
        if (target.LogicalName == AuthorityRules.Scope)
            duplicate |= sameTable.Any(r => r.GetAttributeValue<string>("cap_sourcebotid")
                == target.GetAttributeValue<string>("cap_sourcebotid")
                && r.GetAttributeValue<int>("cap_scopeversion") == target.GetAttributeValue<int>("cap_scopeversion"));
        else duplicate |= sameTable.Any(r => r.GetAttributeValue<EntityReference>("cap_scopeversionid")?.Id
            == target.GetAttributeValue<EntityReference>("cap_scopeversionid")?.Id);
        if (duplicate)
            throw new FaultException<OrganizationServiceFault>(new OrganizationServiceFault
            { ErrorCode = unchecked((int)0x80040237), Message = "Simulated native unique-key conflict" });
    }

    public object? GetService(Type type) => type == typeof(IPluginExecutionContext) ? Context
        : type == typeof(IOrganizationServiceFactory) ? this : null;

    public IOrganizationService CreateOrganizationService(Guid? userId)
    {
        RequestedServiceUsers.Add(userId);
        Require.That(userId != null && userId != Guid.Empty, "no-system-service");
        return this;
    }

    public OrganizationResponse Execute(OrganizationRequest request)
    {
        if (request is RetrieveUserPrivilegesRequest)
        {
            var result = new RetrieveUserPrivilegesResponse();
            var privileges = Policy.ControlPrivileges.Select(p => new RolePrivilege
            {
                PrivilegeId = p.Id, BusinessUnitId = Policy.BusinessUnitId,
                Depth = TeamInheritedControlPrivileges ? PrivilegeDepth.Basic : Enum.Parse<PrivilegeDepth>(p.Depth)
            }).ToList();
            if (ExtraControlPrivilege) privileges.Add(new RolePrivilege
            { PrivilegeId = Id(999), BusinessUnitId = Policy.BusinessUnitId, Depth = PrivilegeDepth.Global });
            result.Results["RolePrivileges"] = privileges.ToArray();
            return result;
        }
        if (request is RetrieveUserPrivilegeByPrivilegeIdRequest effective)
        {
            Require.That(effective.UserId == Policy.Control.UserId, "control-privilege-user-binding");
            EffectivePrivilegeChecks++;
            var expected = Policy.ControlPrivileges.Single(p => p.Id == effective.PrivilegeId);
            var actual = new RolePrivilege
            {
                PrivilegeId = expected.Id, BusinessUnitId = Policy.BusinessUnitId,
                Depth = Enum.Parse<PrivilegeDepth>(expected.Depth)
            };
            if (EffectivePrivilegeDefect == "foreign-privilege") actual.PrivilegeId = Id(999);
            if (EffectivePrivilegeDefect == "foreign-business-unit") actual.BusinessUnitId = Id(999);
            if (EffectivePrivilegeDefect == "insufficient-local-depth" && expected.Depth == "Local")
                actual.Depth = PrivilegeDepth.Basic;
            if (EffectivePrivilegeDefect == "team-global-head" && expected.Depth == "Basic")
                actual.Depth = PrivilegeDepth.Global;
            if (EffectivePrivilegeDefect == "unavailable") throw new NotSupportedException();
            var result = new RetrieveUserPrivilegeByPrivilegeIdResponse();
            if (EffectivePrivilegeDefect != "missing-response")
                result.Results["RolePrivileges"] = EffectivePrivilegeDefect == "empty-response"
                    ? Array.Empty<RolePrivilege>() : TeamInheritedControlPrivileges
                        ? new[] { new RolePrivilege
                            { PrivilegeId = expected.Id, BusinessUnitId = Policy.BusinessUnitId,
                                Depth = PrivilegeDepth.Basic }, actual }
                        : new[] { actual };
            return result;
        }
        if (request is UpdateRequest update)
        {
            CasAttempts++;
            Require.That(update.ConcurrencyBehavior == ConcurrencyBehavior.IfRowVersionMatches,
                "cas-behavior-required");
            var actual = Read(update.Target.LogicalName, update.Target.Id);
            if (FailCas || CasAttempts == FailCasOnAttempt || actual.RowVersion != update.Target.RowVersion)
                throw new FaultException<OrganizationServiceFault>(new OrganizationServiceFault
                { ErrorCode = -2147088254, Message = "Synthetic CAS conflict" });
            var original = Context!;
            var values = new Dictionary<string, object?>(((ContextProxy)(object)original).Values)
            {
                ["UserId"] = Policy.Control.UserId, ["Depth"] = 2, ["Stage"] = 20,
                ["ParentContext"] = original, ["PrimaryEntityName"] = AuthorityRules.Head,
                ["MessageName"] = "Update",
                ["InputParameters"] = new ParameterCollection { ["Target"] = update.Target }
            };
            Context = ContextProxy.Create(values);
            try { new AuthorityMutationGuard(Policy).Execute(this); }
            finally { Context = original; }
            foreach (var entry in update.Target.Attributes) actual[entry.Key] = entry.Value;
            Put(actual);
            return new UpdateResponse();
        }
        throw new NotSupportedException(request.RequestName);
    }

    public Entity Retrieve(string entityName, Guid id, ColumnSet columnSet) => Read(entityName, id);
    public Guid Create(Entity entity) => throw new NotSupportedException();
    public void Update(Entity entity) => throw new NotSupportedException();
    public void Delete(string entityName, Guid id) => throw new NotSupportedException();
    public EntityCollection RetrieveMultiple(QueryBase query) => throw new NotSupportedException();
    public void Associate(string entityName, Guid id, Relationship relationship, EntityReferenceCollection relatedEntities)
        => throw new NotSupportedException();
    public void Disassociate(string entityName, Guid id, Relationship relationship, EntityReferenceCollection relatedEntities)
        => throw new NotSupportedException();

    internal string SecureConfiguration()
    {
        XElement Person(string name, Principal p) => new(name,
            new XAttribute("user", p.UserId), new XAttribute("object", p.ObjectId),
            p.ApplicationId == Guid.Empty ? null : new XAttribute("application", p.ApplicationId));
        return new XElement("AuthorityPolicy",
            new XAttribute("tenant", AuthorityPolicy.Tenant), new XAttribute("freshnessMinutes", 15),
            new XAttribute("organization", Policy.OrganizationId), new XAttribute("environment", Policy.EnvironmentId),
            new XAttribute("businessUnit", Policy.BusinessUnitId), new XAttribute("setupAdmin", Policy.SetupAdminId),
            new XAttribute("revision", Policy.Revision), Person("Control", Policy.Control), Person("Collector", Policy.Collector),
            Policy.Sources.Select(s => new XElement("Source", new XAttribute("bot", s.BotId),
                new XAttribute("observation", s.ObservationId), new XAttribute("head", s.HeadId),
                s.Makers.Select(p => Person("Maker", p)), Person("Sponsor", s.Sponsor), Person("Board", s.Board))),
            Policy.ParticipantStepIds.Select(id => new XElement("ParticipantStep", new XAttribute("id", id))),
            Policy.Reuse == null ? null : new XElement("Reuse",
                new XAttribute("message", ReusePolicy.MessageName), new XAttribute("step", Policy.Reuse.StepId),
                Policy.Reuse.Callers.Select(c => new XElement("Caller",
                    new XAttribute("source", c.SourceBotId), new XAttribute("user", c.Principal.UserId),
                    new XAttribute("object", c.Principal.ObjectId),
                    new XAttribute("application", c.Principal.ApplicationId)))),
            Policy.ControlPrivileges.Select(p => new XElement("ControlPrivilege", new XAttribute("id", p.Id),
                new XAttribute("name", p.Name), new XAttribute("depth", p.Depth)))).ToString();
    }
}
