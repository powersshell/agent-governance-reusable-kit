using System;
using System.Linq;
using Microsoft.Crm.Sdk.Messages;
using Microsoft.Xrm.Sdk;
using Microsoft.Xrm.Sdk.Messages;
using Microsoft.Xrm.Sdk.Metadata;
using Microsoft.Xrm.Sdk.Query;

namespace Capstone.NativeAuthority
{
    // The host must verify tenant, protected packet provenance and upstream mutation integrity.
    // SDK reads authenticate their connection, not the integrity of every writable managed row.
    internal sealed class NativeApprovalEvidence
    {
        internal const string ApprovalTable = "msdyn_flow_approval";
        internal const string RequestTable = "msdyn_flow_approvalrequest";
        internal const string ResponseTable = "msdyn_flow_approvalresponse";
        internal Guid ApprovalId { get; }
        internal Guid RequestId { get; }
        internal Guid ResponseId { get; }
        internal Guid ReviewerObjectId { get; }
        internal Guid ProducerUserId { get; }
        internal Guid ProducerObjectId { get; }
        internal Guid ProducerApplicationId { get; }
        internal string DetailsHash { get; }
        internal DateTime RespondedAtUtc { get; }
        internal DateTime CompletedAtUtc { get; }
        internal string ApprovalRowVersion { get; }
        internal string RequestRowVersion { get; }
        internal string ResponseRowVersion { get; }

        private NativeApprovalEvidence(Entity approval, Entity request, Entity response,
            Principal reviewer, Principal producer, string detailsHash)
        {
            ApprovalId = approval.Id; RequestId = request.Id; ResponseId = response.Id;
            ReviewerObjectId = reviewer.ObjectId; DetailsHash = detailsHash;
            ProducerUserId = producer.UserId; ProducerObjectId = producer.ObjectId;
            ProducerApplicationId = producer.ApplicationId;
            RespondedAtUtc = Date(response, "createdon");
            CompletedAtUtc = Date(approval, "msdyn_flow_approval_completedon");
            ApprovalRowVersion = AuthorityRules.Version(approval);
            RequestRowVersion = AuthorityRules.Version(request);
            ResponseRowVersion = AuthorityRules.Version(response);
        }

        internal static NativeApprovalEvidence Read(IOrganizationService service, AuthorityPolicy policy,
            Principal reviewer, Principal producer, Guid approvalId, string title, string detailsHash,
            DateTime notBeforeUtc, DateTime expiresAtUtc, DateTime now)
        {
            Require.That(service != null && reviewer.UserId != Guid.Empty,
                "native-approval-service-and-reviewer-required");
            Require.That(producer != null && producer.UserId != Guid.Empty
                && producer.ObjectId != Guid.Empty && producer.ApplicationId != Guid.Empty
                && producer.UserId != policy.Control.UserId && producer.UserId != reviewer.UserId,
                "native-approval-independent-producer-required");
            ApprovalResponseEvidence.ValidateExpectation(approvalId, reviewer.ObjectId, title,
                detailsHash, notBeforeUtc, expiresAtUtc, now);
            var who = (WhoAmIResponse)service!.Execute(new WhoAmIRequest());
            Require.That(who.OrganizationId == policy.OrganizationId && who.UserId == policy.Control.UserId,
                "native-approval-organization-or-reader-disagrees");
            var principalColumns = new ColumnSet("azureactivedirectoryobjectid", "applicationid",
                "isdisabled", "businessunitid", "accessmode");
            var rules = new AuthorityRules(policy);
            rules.ValidatePrincipal(service.Retrieve("systemuser", policy.Control.UserId, principalColumns),
                policy.Control, false);
            rules.ValidatePrincipal(service.Retrieve("systemuser", reviewer.UserId, principalColumns),
                reviewer, true);
            rules.ValidatePrincipal(service.Retrieve("systemuser", producer!.UserId, principalColumns),
                producer, false);

            var readPrivileges = ReadVisibility(service, policy);
            var before = ReadSet(service, approvalId);
            Validate(before, reviewer, producer, title, detailsHash, notBeforeUtc, now);
            var after = ReadSet(service, approvalId);
            Validate(after, reviewer, producer, title, detailsHash, notBeforeUtc, now);
            for (var index = 0; index < before.Length; index++)
                Require.That(before[index].Id == after[index].Id
                    && AuthorityRules.Version(before[index]) == AuthorityRules.Version(after[index]),
                    "native-approval-evidence-changed");
            Require.That(Enumerable.SequenceEqual(readPrivileges, ReadVisibility(service, policy)),
                "native-approval-read-privileges-changed");
            return new NativeApprovalEvidence(after[0], after[1], after[2], reviewer, producer, detailsHash);
        }

        private static Guid[] ReadVisibility(IOrganizationService service, AuthorityPolicy policy)
        {
            var privileges = new Guid[3];
            var tables = new[] { ApprovalTable, RequestTable, ResponseTable };
            for (var index = 0; index < tables.Length; index++)
            {
                var response = (RetrieveEntityResponse)service.Execute(new RetrieveEntityRequest
                {
                    LogicalName = tables[index], EntityFilters = EntityFilters.Privileges,
                    RetrieveAsIfPublished = false
                });
                var metadata = response.EntityMetadata;
                var reads = metadata?.Privileges?.Where(p => p.PrivilegeType == PrivilegeType.Read).ToArray();
                Require.That(metadata?.LogicalName == tables[index] && reads != null
                    && reads.Length == 1 && reads[0].PrivilegeId != Guid.Empty,
                    "native-approval-read-metadata-unresolved");
                var id = reads![0].PrivilegeId;
                var effective = (RetrieveUserPrivilegeByPrivilegeIdResponse)service.Execute(
                    new RetrieveUserPrivilegeByPrivilegeIdRequest
                    { UserId = policy.Control.UserId, PrivilegeId = id });
                Require.That(effective.RolePrivileges != null && effective.RolePrivileges.Length > 0
                    && effective.RolePrivileges.All(p => p.PrivilegeId == id
                        && p.BusinessUnitId == policy.BusinessUnitId
                        && (p.Depth == PrivilegeDepth.Basic || p.Depth == PrivilegeDepth.Local
                            || p.Depth == PrivilegeDepth.Deep || p.Depth == PrivilegeDepth.Global))
                    && effective.RolePrivileges.Any(p => p.Depth == PrivilegeDepth.Global),
                    "native-approval-global-read-required");
                privileges[index] = id;
            }
            Require.That(privileges.Distinct().Count() == tables.Length,
                "native-approval-read-privileges-not-distinct");
            return privileges;
        }

        private static Entity[] ReadSet(IOrganizationService service, Guid approvalId)
        {
            var approval = service.Retrieve(ApprovalTable, approvalId, new ColumnSet(
                "statecode", "statuscode", "msdyn_flow_approval_title", "msdyn_flow_approval_details",
                "msdyn_flow_approval_result", "msdyn_flow_approval_completedon", "createdon",
                "msdyn_flow_approval_allowreassign", "msdyn_flow_approval_requesttype",
                "versionnumber", "createdby", "modifiedby", "createdonbehalfby", "modifiedonbehalfby"));
            Require.That(approval != null && approval.LogicalName == ApprovalTable && approval.Id == approvalId,
                "native-approval-record-disagrees");
            var request = ReadSingle(service, RequestTable, approvalId, new[] {
                "ownerid", "createdon", "versionnumber", "msdyn_flow_approvalrequest_approval",
                "msdyn_flow_approvalrequest_stage", "msdyn_flow_approvalrequest_approvalstagekey",
                "msdyn_flow_approvalrequest_allowreassignment", "msdyn_flow_approvalrequest_reassignedfrom",
                "msdyn_flow_approvalrequest_responseoptionstype", "msdyn_flow_approvalrequestidx_owninguserid",
                "createdby", "modifiedby", "createdonbehalfby", "modifiedonbehalfby" });
            var response = ReadSingle(service, ResponseTable, approvalId, new[] {
                "ownerid", "createdon", "versionnumber", "statecode", "statuscode",
                "msdyn_flow_approvalresponse_approval", "msdyn_flow_approvalresponse_stage",
                "msdyn_flow_approvalresponse_approvalstagekey", "msdyn_flow_approvalresponse_response",
                "msdyn_flow_approvalresponseidx_owninguserid", "createdby", "modifiedby",
                "createdonbehalfby", "modifiedonbehalfby" });
            return new[] { approval!, request, response };
        }

        private static Entity ReadSingle(IOrganizationService service, string table, Guid approvalId,
            string[] columns)
        {
            // Do not filter by owner/stage: that would hide surplus assignments/responses.
            var query = new QueryExpression(table) { ColumnSet = new ColumnSet(columns), TopCount = 2 };
            query.Criteria.AddCondition(table + "_approval", ConditionOperator.Equal, approvalId);
            var result = service.RetrieveMultiple(query);
            Require.That(result != null && !result.MoreRecords && result.Entities.Count == 1,
                "native-approval-single-linked-record-required");
            var row = result!.Entities.Single();
            Require.That(row.LogicalName == table && row.Id != Guid.Empty
                && AuthorityRules.Reference(row, table + "_approval", ApprovalTable).Id == approvalId,
                "native-approval-linked-record-disagrees");
            AuthorityRules.Version(row);
            return row;
        }

        private static void Validate(Entity[] rows, Principal reviewer, Principal producer, string title, string detailsHash,
            DateTime notBeforeUtc, DateTime now)
        {
            var approval = rows[0]; var request = rows[1]; var response = rows[2];
            foreach (var row in rows)
                Require.That(AuthorityRules.Reference(row, "createdby", "systemuser").Id == producer.UserId
                    && AuthorityRules.Reference(row, "modifiedby", "systemuser").Id == producer.UserId
                    && (!row.Contains("createdonbehalfby") || row["createdonbehalfby"] == null)
                    && (!row.Contains("modifiedonbehalfby") || row["modifiedonbehalfby"] == null),
                    "native-approval-producer-origin-unresolved");
            AuthorityRules.Version(approval);
            Require.That(Choice(approval, "statecode") == 1 && Choice(approval, "statuscode") == 192350004
                && AuthorityRules.Text(approval, "msdyn_flow_approval_result") == "Approve"
                && AuthorityRules.Text(approval, "msdyn_flow_approval_title") == title
                && CanonicalJson.Hash(AuthorityRules.Text(approval, "msdyn_flow_approval_details", 32768)) == detailsHash
                && Choice(approval, "msdyn_flow_approval_requesttype") == 192350001
                && IsFalse(approval, "msdyn_flow_approval_allowreassign"),
                "native-approval-not-exact-completed-approve");
            Require.That(Choice(response, "statecode") == 1 && Choice(response, "statuscode") == 192350002
                && AuthorityRules.Text(response, "msdyn_flow_approvalresponse_response") == "Approve"
                && Choice(request, "msdyn_flow_approvalrequest_stage") == 192350001
                && Choice(response, "msdyn_flow_approvalresponse_stage") == 192350001
                && Choice(request, "msdyn_flow_approvalrequest_responseoptionstype") == 192350001
                && AuthorityRules.Text(request, "msdyn_flow_approvalrequest_approvalstagekey")
                    == AuthorityRules.Text(response, "msdyn_flow_approvalresponse_approvalstagekey")
                && IsFalse(request, "msdyn_flow_approvalrequest_allowreassignment")
                && (!request.Contains("msdyn_flow_approvalrequest_reassignedfrom")
                    || request["msdyn_flow_approvalrequest_reassignedfrom"] == null),
                "native-approval-response-or-assignment-unresolved");
            foreach (var row in new[] { request, response })
            {
                Guid indexOwner;
                Require.That(AuthorityRules.Reference(row, "ownerid", "systemuser").Id == reviewer.UserId
                    && Guid.TryParseExact(AuthorityRules.Text(row, row.LogicalName + "idx_owninguserid"),
                        "D", out indexOwner) && indexOwner == reviewer.UserId,
                    "native-approval-nominated-owner-disagrees");
            }
            ApprovalResponseEvidence.ValidateTimes(Date(approval, "createdon"), Date(request, "createdon"),
                Date(response, "createdon"), Date(approval, "msdyn_flow_approval_completedon"),
                notBeforeUtc, now);
        }

        private static bool IsFalse(Entity row, string name)
            => row.Contains(name) && row[name] is bool value && !value;

        private static int Choice(Entity row, string name)
        {
            Require.That(row.Contains(name) && row[name] is OptionSetValue, "native-approval-choice-required");
            return ((OptionSetValue)row[name]).Value;
        }

        private static DateTime Date(Entity row, string name)
        {
            Require.That(row.Contains(name) && row[name] is DateTime value
                && value.Kind == DateTimeKind.Utc, "native-approval-utc-required");
            return (DateTime)row[name];
        }
    }
}
