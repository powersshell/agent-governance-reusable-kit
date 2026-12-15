using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;
using System.Xml.Linq;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace Capstone.NativeAuthority.Tests;

[TestClass]
public sealed class DeploymentArtifactTests
{
    private static string ProjectDirectory()
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory != null && !Directory.Exists(Path.Combine(directory.FullName, "native-authority-server")))
            directory = directory.Parent;
        Assert.IsNotNull(directory, "Cannot locate the sibling server project.");
        return Path.Combine(directory.FullName, "native-authority-server");
    }

    [TestMethod]
    public void BuiltPluginPackageContainsOnlyTheDeployableFrameworkAssembly()
    {
        var root = ProjectDirectory();
        var packagePath = Path.Combine(root, "bin", "Release", "Capstone.NativeAuthority.1.0.0.nupkg");
        Assert.IsTrue(File.Exists(packagePath), "Build the Release server project before testing the deployment artifact.");
        using var package = ZipFile.OpenRead(packagePath);
        var binaries = package.Entries.Where(e => e.FullName.StartsWith("lib/", StringComparison.Ordinal)).ToArray();
        Assert.AreEqual(1, binaries.Length, "Do not ship SDK, test, reference-pack or transitive framework binaries.");
        Assert.AreEqual("lib/net48/Capstone.NativeAuthority.dll", binaries[0].FullName);
        using var packagedStream = binaries[0].Open();
        using var packaged = new MemoryStream();
        packagedStream.CopyTo(packaged);
        CollectionAssert.AreEqual(File.ReadAllBytes(Path.Combine(root, "bin", "Release", "net48",
            "Capstone.NativeAuthority.dll")), packaged.ToArray(), "Package must contain the actual current server build.");
        Assert.IsFalse(package.Entries.Any(e => e.FullName.EndsWith(".pdb", StringComparison.OrdinalIgnoreCase)
            || e.FullName.EndsWith(".cs", StringComparison.OrdinalIgnoreCase)
            || e.FullName.EndsWith(".snk", StringComparison.OrdinalIgnoreCase)
            || e.FullName.EndsWith(".json", StringComparison.OrdinalIgnoreCase)),
            "No debug/source/key/configuration files belong in the deployment package.");
        var specification = package.Entries.Single(e => e.FullName.EndsWith(".nuspec", StringComparison.Ordinal));
        using var specificationStream = specification.Open();
        var document = XDocument.Load(specificationStream);
        Assert.IsFalse(document.Descendants().Any(e => e.Name.LocalName == "dependency"),
            "Dataverse package registration does not restore NuGet SDK dependencies.");
    }

    [TestMethod]
    public void FrameworkArtifactExposesExactlyTheThreePublicSdkPluginTypes()
    {
        var path = Path.Combine(ProjectDirectory(), "bin", "Release", "net48", "Capstone.NativeAuthority.dll");
        using var stream = File.OpenRead(path);
        Assert.IsTrue(stream.Length < 16 * 1024 * 1024, "Dataverse assembly limit is 16 MB.");
        using var pe = new PEReader(stream);
        Assert.IsTrue((pe.PEHeaders.CorHeader!.Flags & CorFlags.ILOnly) != 0, "Plug-in must be managed IL.");
        Assert.AreEqual(0, (int)(pe.PEHeaders.CorHeader.Flags & CorFlags.StrongNameSigned),
            "Unsigned artifact is prepared for the package route, not standalone signed registration.");
        var metadata = pe.GetMetadataReader();
        var plugins = metadata.TypeDefinitions.Select(handle => metadata.GetTypeDefinition(handle))
            .Where(type => type.GetInterfaceImplementations().Any(handle =>
            {
                var implementation = metadata.GetInterfaceImplementation(handle);
                if (implementation.Interface.Kind != HandleKind.TypeReference) return false;
                var reference = metadata.GetTypeReference((TypeReferenceHandle)implementation.Interface);
                return metadata.GetString(reference.Namespace) == "Microsoft.Xrm.Sdk"
                    && metadata.GetString(reference.Name) == "IPlugin";
            })).ToArray();
        CollectionAssert.AreEquivalent(new[] { "AuthorityPlugin", "AuthorityMutationGuard", "ReuseDecisionPlugin" },
            plugins.Select(type => metadata.GetString(type.Name)).ToArray());
        foreach (var type in plugins)
        {
            Assert.AreEqual(TypeAttributes.Public, type.Attributes & TypeAttributes.VisibilityMask);
            Assert.AreEqual("Capstone.NativeAuthority", metadata.GetString(type.Namespace));
            Assert.IsTrue(type.GetMethods().Select(handle => metadata.GetMethodDefinition(handle))
                .Any(method => metadata.GetString(method.Name) == ".ctor"
                    && (method.Attributes & MethodAttributes.MemberAccessMask) == MethodAttributes.Public));
        }
        var references = metadata.AssemblyReferences.Select(handle =>
            metadata.GetString(metadata.GetAssemblyReference(handle).Name)).ToArray();
        CollectionAssert.IsSubsetOf(references, new[] { "mscorlib", "System", "System.Core",
            "System.Xml", "System.Xml.Linq", "System.Runtime.Serialization", "System.ServiceModel",
            "Microsoft.Xrm.Sdk", "Microsoft.Crm.Sdk.Proxy" },
            "Unexpected runtime dependency needs explicit packaging review.");
        Assert.IsTrue(metadata.CustomAttributes.Select(handle => metadata.GetCustomAttribute(handle))
            .Any(attribute =>
            {
                if (attribute.Constructor.Kind != HandleKind.MemberReference) return false;
                var member = metadata.GetMemberReference((MemberReferenceHandle)attribute.Constructor);
                if (member.Parent.Kind != HandleKind.TypeReference) return false;
                var type = metadata.GetTypeReference((TypeReferenceHandle)member.Parent);
                if (metadata.GetString(type.Name) != "TargetFrameworkAttribute") return false;
                var blob = metadata.GetBlobReader(attribute.Value);
                return blob.ReadUInt16() == 1 && blob.ReadSerializedString() == ".NETFramework,Version=v4.8";
            }), "The deployed DLL must target Framework 4.8, not the linked-source net11 test target.");
    }
}
