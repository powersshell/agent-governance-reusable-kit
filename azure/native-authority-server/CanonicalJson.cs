using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Runtime.Serialization.Json;
using System.Security.Cryptography;
using System.Text;
using System.Xml;
using System.Xml.Linq;

namespace Capstone.NativeAuthority
{
    public static class CanonicalJson
    {
        public static XElement Parse(string text)
        {
            Require.That(text != null && text.Length <= 32000, "json-size");
            try
            {
                using (var reader = JsonReaderWriterFactory.CreateJsonReader(
                    Encoding.UTF8.GetBytes(text!), new XmlDictionaryReaderQuotas
                    { MaxDepth = 12, MaxStringContentLength = 32000, MaxArrayLength = 100 }))
                {
                    var root = XElement.Load(reader);
                    Canonical(root);
                    return root;
                }
            }
            catch (HoldException) { throw; }
            catch (Exception error) when (error is XmlException || error is ArgumentException
                || error is System.Runtime.Serialization.SerializationException)
            {
                throw new HoldException("invalid-json");
            }
        }

        public static string Kind(XElement value) => (string?)value.Attribute("type") ?? "";

        public static string Canonical(XElement value)
        {
            switch (Kind(value))
            {
                case "object":
                    var properties = value.Elements().ToArray();
                    Require.That(properties.All(p => p.Name.NamespaceName == "")
                        && properties.Select(p => p.Name.LocalName).Distinct().Count() == properties.Length,
                        "duplicate-or-unsupported-json-property");
                    return "{" + string.Join(",", properties.OrderBy(p => p.Name.LocalName,
                        StringComparer.Ordinal).Select(p => Quote(p.Name.LocalName) + ":" + Canonical(p))) + "}";
                case "array":
                    return "[" + string.Join(",", value.Elements().Select(Canonical)) + "]";
                case "string": return Quote(value.Value);
                case "null": return "null";
                case "boolean":
                    Require.That(value.Value == "true" || value.Value == "false", "invalid-json-boolean");
                    return value.Value;
                case "number":
                    long number;
                    Require.That(long.TryParse(value.Value, NumberStyles.AllowLeadingSign,
                        CultureInfo.InvariantCulture, out number)
                        && number.ToString(CultureInfo.InvariantCulture) == value.Value,
                        "only-canonical-json-integers");
                    return value.Value;
                default: throw new HoldException("unsupported-json-kind");
            }
        }

        public static void Properties(XElement value, params string[] names)
        {
            Require.That(Kind(value) == "object"
                && new HashSet<string>(value.Elements().Select(e => e.Name.LocalName)).SetEquals(names),
                "json-properties");
        }

        public static string Text(XElement parent, string name)
        {
            var value = parent.Element(name);
            Require.That(value != null && Kind(value) == "string", "json-string-required");
            return value!.Value;
        }

        public static string Hash(string value)
        {
            using (var sha = SHA256.Create())
                return string.Concat(sha.ComputeHash(Encoding.UTF8.GetBytes(value))
                    .Select(b => b.ToString("x2", CultureInfo.InvariantCulture)));
        }

        public static string Object(IEnumerable<KeyValuePair<string, string>> properties)
            => "{" + string.Join(",", properties.OrderBy(p => p.Key, StringComparer.Ordinal)
                .Select(p => Quote(p.Key) + ":" + Quote(p.Value))) + "}";

        public static string Quote(string text)
        {
            var result = new StringBuilder("\"");
            foreach (var c in text)
            {
                switch (c)
                {
                    case '"': result.Append("\\\""); break;
                    case '\\': result.Append("\\\\"); break;
                    case '\b': result.Append("\\b"); break;
                    case '\f': result.Append("\\f"); break;
                    case '\n': result.Append("\\n"); break;
                    case '\r': result.Append("\\r"); break;
                    case '\t': result.Append("\\t"); break;
                    default:
                        if (c < 32 || c > 126) result.Append("\\u").Append(((int)c).ToString("x4"));
                        else result.Append(c);
                        break;
                }
            }
            return result.Append('"').ToString();
        }
    }
}
