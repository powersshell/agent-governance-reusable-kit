using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using Capstone.NativeAuthority;
using Microsoft.Crm.Sdk.Messages;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using Microsoft.Xrm.Sdk;
using Microsoft.Xrm.Sdk.Query;

namespace Capstone.NativeAuthority.Tests;

[TestClass]
public sealed class ComponentFileEvidenceTests
{
    private sealed class FileService : IOrganizationService
    {
        internal readonly byte[] Bytes;
        internal readonly List<DownloadBlockRequest> Blocks = new();
        internal bool Chunking = true;
        internal string Defect = "";
        internal int Reads;
        internal int Initializations;

        internal FileService(int size)
        {
            Bytes = new byte[size];
            Bytes[0] = 255; Bytes[size - 1] = 129;
        }

        public Entity Retrieve(string table, Guid id, ColumnSet columns)
        {
            Reads++;
            var row = new Entity("botcomponent", Fixture.Id(850))
                { RowVersion = Defect == "rowversion" && Reads == 2 ? "2" : "1" };
            row["parentbotid"] = new EntityReference("bot", Fixture.Id(Defect == "source" ? 852 : 851));
            row["componenttype"] = new OptionSetValue(Defect == "type" ? 9 : 14);
            if (Defect != "missing-file")
                row["filedata"] = Fixture.Id(Defect == "file-id" && Reads == 2 ? 854 : 853);
            return row;
        }

        public OrganizationResponse Execute(OrganizationRequest request)
        {
            if (request is InitializeFileBlocksDownloadRequest initialize)
            {
                Initializations++;
                Assert.AreEqual("botcomponent", initialize.Target.LogicalName);
                Assert.AreEqual(Fixture.Id(850), initialize.Target.Id);
                Assert.AreEqual("filedata", initialize.FileAttributeName);
                var response = new InitializeFileBlocksDownloadResponse();
                response.Results["FileSizeInBytes"] = (long)Bytes.Length;
                response.Results["FileContinuationToken"] = "synthetic-download-handle";
                response.Results["IsChunkingSupported"] = Chunking;
                return response;
            }
            if (request is DownloadBlockRequest block)
            {
                Blocks.Add(block);
                if (Defect == "sdk-fault") throw new InvalidOperationException("Synthetic SDK fault");
                var data = Bytes.Skip((int)block.Offset).Take((int)block.BlockLength).ToArray();
                if (Defect == "short-block") data = data.Take(data.Length - 1).ToArray();
                var response = new DownloadBlockResponse();
                response.Results["Data"] = data;
                return response;
            }
            throw new InvalidOperationException("Unexpected SDK request");
        }

        public Guid Create(Entity entity) => throw new InvalidOperationException("Unexpected write");
        public void Update(Entity entity) => throw new InvalidOperationException("Unexpected write");
        public void Delete(string table, Guid id) => throw new InvalidOperationException("Unexpected write");
        public void Associate(string table, Guid id, Relationship relationship, EntityReferenceCollection related)
            => throw new InvalidOperationException("Unexpected write");
        public void Disassociate(string table, Guid id, Relationship relationship, EntityReferenceCollection related)
            => throw new InvalidOperationException("Unexpected write");
        public EntityCollection RetrieveMultiple(QueryBase query)
            => throw new InvalidOperationException("Unexpected query");

        internal ComponentFileEvidence Read(long budget = 8 * 1024 * 1024)
            => ComponentFileEvidence.Read(this, Fixture.Id(851), Fixture.Id(850), budget);
    }

    [TestMethod]
    public void BinaryKnowledgeFileIsHashedAcrossChunksIncludingTheShortFinalBlock()
    {
        var service = new FileService(4 * 1024 * 1024 + 3);
        var result = service.Read();
        Assert.AreEqual(2, service.Blocks.Count);
        Assert.AreEqual(4L * 1024 * 1024, service.Blocks[1].Offset);
        Assert.AreEqual(3L, service.Blocks[1].BlockLength);
        Assert.AreEqual(Convert.ToHexString(SHA256.HashData(service.Bytes)).ToLowerInvariant(), result.Sha256);
        Assert.AreEqual((long)service.Bytes.Length, result.Length);
    }

    [TestMethod]
    public void NonChunkingStorageUsesOneBoundedWholeFileRequest()
    {
        var service = new FileService(32) { Chunking = false };
        service.Read(32);
        Assert.AreEqual(1, service.Blocks.Count);
        Assert.AreEqual(32L, service.Blocks[0].BlockLength);
    }

    [TestMethod]
    public void OversizeFileIsRejectedBeforeDownloadingAnyBytes()
    {
        var service = new FileService(32);
        Assert.ThrowsException<HoldException>(() => service.Read(31));
        Assert.AreEqual(0, service.Blocks.Count);
    }

    [DataTestMethod]
    [DataRow("source")]
    [DataRow("type")]
    [DataRow("missing-file")]
    public void UnboundFileIsRejectedBeforeInitializingDownload(string defect)
    {
        var service = new FileService(32) { Defect = defect };
        Assert.ThrowsException<HoldException>(() => service.Read());
        Assert.AreEqual(0, service.Initializations);
    }

    [DataTestMethod]
    [DataRow("short-block")]
    [DataRow("rowversion")]
    [DataRow("file-id")]
    public void IncompleteOrChangedFileNeverProducesEvidence(string defect)
    {
        var service = new FileService(32) { Defect = defect };
        ComponentFileEvidence? result = null;
        Assert.ThrowsException<HoldException>(() => result = service.Read());
        Assert.IsNull(result);
    }

    [TestMethod]
    public void SdkFailureIsNotRetriedOrConvertedIntoAHash()
    {
        var service = new FileService(32) { Defect = "sdk-fault" };
        Assert.ThrowsException<InvalidOperationException>(() => service.Read());
        Assert.AreEqual(1, service.Blocks.Count);
    }
}
