using System;
using System.Collections.Generic;
using System.Linq;
using System.Xml;
using System.Xml.Linq;
using Microsoft.Xrm.Sdk;

namespace Capstone.NativeAuthority
{
    public sealed class HoldException : Exception
    {
        public HoldException(string code) : base("HOLD: " + code) { }
    }

    public static class Require
    {
        public static void That(bool value, string code)
        {
            if (!value) throw new HoldException(code);
        }

        public static Guid Id(string? value)
        {
            Guid id;
            That(Guid.TryParse(value, out id) && id != Guid.Empty
                && id.ToString("D") == value, "canonical-guid-required");
            return id;
        }
    }

    public sealed class Principal
    {
        public Guid UserId { get; set; }
        public Guid ObjectId { get; set; }
        public Guid ApplicationId { get; set; }
    }

    public sealed class SourcePolicy
    {
        public Guid BotId { get; set; }
        public Guid ObservationId { get; set; }
        public Guid HeadId { get; set; }
        public List<Principal> Makers { get; } = new List<Principal>();
        public Principal Sponsor { get; set; } = new Principal();
        public Principal Board { get; set; } = new Principal();
    }

    public sealed class ControlPrivilege
    {
        public Guid Id { get; set; }
        public string Name { get; set; } = "";
        public string Depth { get; set; } = "";
    }

    public sealed class ReuseCaller
    {
        public Guid SourceBotId { get; set; }
        public Principal Principal { get; set; } = new Principal();
    }

    public sealed class ReusePolicy
    {
        public const string MessageName = "cap_EvaluateReuse";
        public Guid StepId { get; set; }
        public List<ReuseCaller> Callers { get; } = new List<ReuseCaller>();
    }

    public sealed class AuthorityPolicy
    {
        public const string Tenant = "e0e0e0e0-0000-4000-8000-000000000001";
        public Guid OrganizationId { get; set; }
        public Guid EnvironmentId { get; set; }
        public Guid BusinessUnitId { get; set; }
        public Guid SetupAdminId { get; set; }
        public string Revision { get; set; } = "";
        public Principal Control { get; set; } = new Principal();
        public Principal Collector { get; set; } = new Principal();
        public List<SourcePolicy> Sources { get; } = new List<SourcePolicy>();
        public HashSet<Guid> ParticipantStepIds { get; } = new HashSet<Guid>();
        public List<ControlPrivilege> ControlPrivileges { get; } = new List<ControlPrivilege>();
        public ReusePolicy? Reuse { get; set; }

        public static AuthorityPolicy Parse(string secureConfiguration)
        {
            Require.That(!string.IsNullOrWhiteSpace(secureConfiguration)
                && secureConfiguration.Length <= 32000, "secure-policy-required");
            var settings = new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null };
            XDocument document;
            using (var reader = XmlReader.Create(new System.IO.StringReader(secureConfiguration), settings))
                document = XDocument.Load(reader);
            var root = document.Root!;
            Require.That(root != null, "policy-root-required");
            Shape(root!, new[] { "tenant", "freshnessMinutes", "organization", "environment",
                "businessUnit", "setupAdmin", "revision" },
                new[] { "Control", "Collector", "Source", "ParticipantStep", "ControlPrivilege", "Reuse" });
            Require.That(root!.Elements("Control").Count() == 1
                && root.Elements("Collector").Count() == 1
                && root.Elements("Reuse").Count() <= 1, "one-control-and-collector-required");
            Require.That(root.Name == "AuthorityPolicy"
                && (string?)root.Attribute("tenant") == Tenant
                && (string?)root.Attribute("freshnessMinutes") == "15", "policy-tenant-or-freshness");
            var policy = new AuthorityPolicy
            {
                OrganizationId = Require.Id((string?)root.Attribute("organization")),
                EnvironmentId = Require.Id((string?)root.Attribute("environment")),
                BusinessUnitId = Require.Id((string?)root.Attribute("businessUnit")),
                SetupAdminId = Require.Id((string?)root.Attribute("setupAdmin")),
                Revision = (string?)root.Attribute("revision") ?? "",
                Control = ReadPrincipal(root.Element("Control")),
                Collector = ReadPrincipal(root.Element("Collector"))
            };
            foreach (var source in root.Elements("Source"))
            {
                Shape(source, new[] { "bot", "observation", "head" },
                    new[] { "Maker", "Sponsor", "Board" });
                Require.That(source.Elements("Sponsor").Count() == 1
                    && source.Elements("Board").Count() == 1, "one-nomination-and-reviewer-required");
                var binding = new SourcePolicy
                {
                    BotId = Require.Id((string?)source.Attribute("bot")),
                    ObservationId = Require.Id((string?)source.Attribute("observation")),
                    HeadId = Require.Id((string?)source.Attribute("head")),
                    Sponsor = ReadPrincipal(source.Element("Sponsor")),
                    Board = ReadPrincipal(source.Element("Board"))
                };
                binding.Makers.AddRange(source.Elements("Maker").Select(ReadPrincipal));
                policy.Sources.Add(binding);
            }
            foreach (var step in root.Elements("ParticipantStep"))
            {
                Shape(step, new[] { "id" }, new string[0]);
                Require.That(policy.ParticipantStepIds.Add(Require.Id((string?)step.Attribute("id"))),
                    "duplicate-participant-step");
            }
            foreach (var privilege in root.Elements("ControlPrivilege"))
            {
                Shape(privilege, new[] { "id", "name", "depth" }, new string[0]);
                policy.ControlPrivileges.Add(new ControlPrivilege
                {
                    Id = Require.Id((string?)privilege.Attribute("id")),
                    Name = (string?)privilege.Attribute("name") ?? "",
                    Depth = (string?)privilege.Attribute("depth") ?? ""
                });
            }
            var reuse = root.Element("Reuse");
            if (reuse != null)
            {
                Shape(reuse, new[] { "step", "message" }, new[] { "Caller" });
                Require.That((string?)reuse.Attribute("message") == ReusePolicy.MessageName,
                    "fixed-reuse-message-required");
                policy.Reuse = new ReusePolicy { StepId = Require.Id((string?)reuse.Attribute("step")) };
                foreach (var caller in reuse.Elements("Caller"))
                {
                    Shape(caller, new[] { "source", "user", "object", "application" }, new string[0]);
                    policy.Reuse.Callers.Add(new ReuseCaller
                    {
                        SourceBotId = Require.Id((string?)caller.Attribute("source")),
                        Principal = new Principal
                        {
                            UserId = Require.Id((string?)caller.Attribute("user")),
                            ObjectId = Require.Id((string?)caller.Attribute("object")),
                            ApplicationId = Require.Id((string?)caller.Attribute("application"))
                        }
                    });
                }
            }
            policy.Validate();
            return policy;
        }

        private static Principal ReadPrincipal(XElement? node)
        {
            Require.That(node != null, "principal-binding-required");
            Shape(node!, new[] { "user", "object", "application" }, new string[0]);
            return new Principal
            {
                UserId = Require.Id((string?)node!.Attribute("user")),
                ObjectId = Require.Id((string?)node.Attribute("object")),
                ApplicationId = node.Attribute("application") == null ? Guid.Empty
                    : Require.Id((string?)node.Attribute("application"))
            };
        }

        private static void Shape(XElement element, string[] attributes, string[] children)
        {
            Require.That(element.Name.NamespaceName == ""
                && element.Attributes().All(a => a.Name.NamespaceName == "" && attributes.Contains(a.Name.LocalName))
                && element.Elements().All(e => e.Name.NamespaceName == "" && children.Contains(e.Name.LocalName)),
                "unknown-policy-property");
        }

        public void Validate()
        {
            Require.That(OrganizationId != Guid.Empty && EnvironmentId != Guid.Empty
                && BusinessUnitId != Guid.Empty && SetupAdminId != Guid.Empty
                && Revision.Length >= 1 && Revision.Length <= 80, "incomplete-policy");
            Require.That(Control.UserId != Guid.Empty && Control.ObjectId != Guid.Empty
                && Control.ApplicationId != Guid.Empty, "dedicated-control-application-required");
            Require.That(Collector.UserId != Guid.Empty && Collector.ObjectId != Guid.Empty
                && Collector.UserId != Control.UserId, "collector-binding-required");
            var allowedBots = new HashSet<Guid>
            {
                Guid.Parse("e0e0e0e0-0000-4000-8000-000000000012"),
                Guid.Parse("e0e0e0e0-0000-4000-8000-000000000013")
            };
            Require.That(Sources.Count == 2 && allowedBots.SetEquals(Sources.Select(s => s.BotId))
                && Sources.Select(s => s.ObservationId).Distinct().Count() == 2
                && Sources.Select(s => s.HeadId).Distinct().Count() == 2
                && Sources.All(s => s.ObservationId != Guid.Empty && s.HeadId != Guid.Empty),
                "exact-pilot-source-bindings-required");
            foreach (var source in Sources)
            {
                Require.That(source.Makers.Count > 0
                    && source.Makers.Select(p => p.UserId).Distinct().Count() == source.Makers.Count,
                    "named-makers-required");
                var people = source.Makers.Concat(new[] { source.Sponsor, source.Board }).ToArray();
                Require.That(people.All(p => p.UserId != Guid.Empty && p.ObjectId != Guid.Empty
                    && p.ApplicationId == Guid.Empty && p.UserId != SetupAdminId
                    && p.UserId != Control.UserId && p.UserId != Collector.UserId
                    && p.ObjectId != Control.ObjectId && p.ObjectId != Collector.ObjectId),
                    "nonadmin-independent-human-roster-required");
                Require.That(source.Board.UserId != source.Sponsor.UserId
                    && source.Makers.All(p => p.UserId != source.Board.UserId
                        && p.UserId != source.Sponsor.UserId)
                    && people.Select(p => p.ObjectId).Distinct().Count() == people.Length,
                    "separation-of-duties-required");
            }
            Require.That(Control.UserId != SetupAdminId && Collector.UserId != SetupAdminId
                && Control.ObjectId != Collector.ObjectId, "setup-admin-is-not-runtime");
            Require.That(ParticipantStepIds.Count == 8 && !ParticipantStepIds.Contains(Guid.Empty),
                "eight-explicit-participant-steps-required");
            var expected = new Dictionary<string, string>(StringComparer.Ordinal)
            {
                ["prvReadUser"] = "Local",
                ["prvReadcap_GovernanceObservation"] = "Local",
                ["prvReadcap_BusinessScopeVersion"] = "Local",
                ["prvReadcap_SponsorAttestation"] = "Local",
                ["prvReadcap_BoardDecision"] = "Local",
                ["prvReadcap_AuthorityHead"] = "Basic",
                ["prvWritecap_AuthorityHead"] = "Basic"
            };
            Require.That(ControlPrivileges.Count == expected.Count
                && ControlPrivileges.Select(p => p.Id).Distinct().Count() == expected.Count
                && ControlPrivileges.All(p => p.Id != Guid.Empty && expected.ContainsKey(p.Name)
                    && expected[p.Name] == p.Depth)
                && ControlPrivileges.Select(p => p.Name).Distinct().Count() == expected.Count,
                "exact-nonadmin-control-privilege-contract-required");
            if (Reuse != null)
            {
                Require.That(Reuse.StepId != Guid.Empty && !ParticipantStepIds.Contains(Reuse.StepId)
                    && Reuse.Callers.Count == Sources.Count
                    && Reuse.Callers.Select(c => c.SourceBotId).Distinct().Count() == Sources.Count
                    && Reuse.Callers.All(c => Sources.Any(s => s.BotId == c.SourceBotId)),
                    "separate-reuse-step-and-source-callers-required");
                var existing = Sources.SelectMany(s => s.Makers.Concat(new[] { s.Sponsor, s.Board }))
                    .Concat(new[] { Control, Collector }).ToArray();
                foreach (var binding in Reuse.Callers)
                {
                    var caller = binding.Principal;
                    Require.That(caller.UserId != Guid.Empty && caller.ObjectId != Guid.Empty
                        && caller.ApplicationId != Guid.Empty && caller.UserId != SetupAdminId
                        && existing.All(p => p.UserId != caller.UserId && p.ObjectId != caller.ObjectId
                            && p.ApplicationId != caller.ApplicationId),
                        "dedicated-reuse-application-caller-required");
                    Require.That(Reuse.Callers.All(c =>
                        (c.Principal.UserId != caller.UserId && c.Principal.ObjectId != caller.ObjectId
                            && c.Principal.ApplicationId != caller.ApplicationId)
                        || (c.Principal.UserId == caller.UserId && c.Principal.ObjectId == caller.ObjectId
                            && c.Principal.ApplicationId == caller.ApplicationId)),
                        "inconsistent-reuse-caller-identity");
                }
            }
        }

        public SourcePolicy Source(string bot)
        {
            var id = Require.Id(bot);
            var found = Sources.SingleOrDefault(s => s.BotId == id);
            Require.That(found != null, "source-not-allowlisted");
            return found!;
        }
    }
}
