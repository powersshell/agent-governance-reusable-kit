using System;
using System.Globalization;
using System.Linq;
using System.Security.Cryptography;
using Microsoft.Crm.Sdk.Messages;
using Microsoft.Xrm.Sdk;
using Microsoft.Xrm.Sdk.Query;

namespace Capstone.NativeAuthority
{
    internal sealed class ComponentFileEvidence
    {
        internal Guid ComponentId { get; }
        internal Guid FileId { get; }
        internal string ComponentRowVersion { get; }
        internal long Length { get; }
        internal string Sha256 { get; }

        private ComponentFileEvidence(Guid componentId, Guid fileId, string version, long length, string hash)
        {
            ComponentId = componentId; FileId = fileId; ComponentRowVersion = version;
            Length = length; Sha256 = hash;
        }

        // A bounded read, not a complete manifest or an atomic source-edit prevention claim.
        // The future authenticated provider supplies the service and reviewed byte budget.
        internal static ComponentFileEvidence Read(IOrganizationService service, Guid sourceId,
            Guid componentId, long maximumBytes)
        {
            Require.That(service != null && sourceId != Guid.Empty && componentId != Guid.Empty
                && maximumBytes > 0 && maximumBytes <= int.MaxValue, "component-file-read-budget-required");
            var before = ReadComponent(service!, sourceId, componentId);
            var fileId = (Guid)before["filedata"];
            var version = AuthorityRules.Version(before);
            var initialized = (InitializeFileBlocksDownloadResponse)service!.Execute(
                new InitializeFileBlocksDownloadRequest
                {
                    Target = new EntityReference("botcomponent", componentId),
                    FileAttributeName = "filedata"
                });
            var size = initialized.FileSizeInBytes;
            Require.That(size > 0 && size <= maximumBytes
                && !string.IsNullOrWhiteSpace(initialized.FileContinuationToken),
                "component-file-size-or-handle-unresolved");
            string digest;
            using (var hash = SHA256.Create())
            {
                for (long offset = 0; offset < size;)
                {
                    var length = initialized.IsChunkingSupported
                        ? Math.Min(4L * 1024 * 1024, size - offset) : size;
                    var block = (DownloadBlockResponse)service.Execute(new DownloadBlockRequest
                    {
                        FileContinuationToken = initialized.FileContinuationToken,
                        Offset = offset, BlockLength = length
                    });
                    Require.That(block.Data != null && block.Data.LongLength == length,
                        "component-file-block-length-disagrees");
                    hash.TransformBlock(block.Data!, 0, block.Data!.Length, null, 0);
                    offset += length;
                }
                hash.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
                digest = string.Concat(hash.Hash!.Select(b => b.ToString("x2", CultureInfo.InvariantCulture)));
            }
            var after = ReadComponent(service, sourceId, componentId);
            Require.That(AuthorityRules.Version(after) == version && (Guid)after["filedata"] == fileId,
                "component-file-changed-during-read");
            return new ComponentFileEvidence(componentId, fileId, version, size, digest);
        }

        private static Entity ReadComponent(IOrganizationService service, Guid sourceId, Guid componentId)
        {
            var row = service.Retrieve("botcomponent", componentId,
                new ColumnSet("componenttype", "parentbotid", "filedata", "versionnumber"));
            Require.That(row != null && row.Id == componentId && row.LogicalName == "botcomponent"
                && row.Contains("componenttype") && row["componenttype"] is OptionSetValue type
                && type.Value == 14 && row.Contains("filedata") && row["filedata"] is Guid fileId
                && fileId != Guid.Empty, "component-file-binding-unresolved");
            Require.That(AuthorityRules.Reference(row!, "parentbotid", "bot").Id == sourceId,
                "component-file-source-disagrees");
            return row!;
        }
    }
}
