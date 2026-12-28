using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using NuGet.Common;
using NuGet.Packaging.Core;
using NuGet.Resolver;
using NuGet.Versioning;

if (args is not ([] or ["--check"]))
    throw new ArgumentException("Run from the Factory root with dotnet run --project resolve [-- --check].");

const string output = "dependencies.lock.json";
var json = new JsonSerializerOptions(JsonSerializerDefaults.Web) {
    WriteIndented = true, UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow
};
var input = File.ReadAllText("dependencies.json").ReplaceLineEndings("\n");
var catalog = JsonSerializer.Deserialize<Catalog>(input, json)!;
var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(input)));

var targets = catalog.Targets.Select(t => new Package(t.Key, "1.0", t.Value)).ToArray();
var packages = catalog.Packages.Concat(targets).ToDictionary(p => p.Identity, PackageIdentity.Comparer);
var candidates = packages.Values.Select(p => p.Candidate()).ToArray();
var preferred = catalog.Packages.Where(p => p.Preferred).Select(p => p.Identity).ToArray();

// Resolve shared prerequisites together. Subsets can then only select locked versions.
PackageIdentity[] selected;
try
{
    selected = Solve(catalog.Targets.Keys, candidates, preferred);
}
catch (NuGetResolverConstraintException conflict)
{
    Console.Error.WriteLine(conflict.Message);
    return 1;
}
var locked = candidates.Where(p => selected.Contains(p, PackageIdentity.Comparer)).ToArray();
var plans = new SortedDictionary<string, object>(StringComparer.Ordinal);
foreach (var target in catalog.Targets.Keys)
{
    var dependencies = Solve([target], locked, []).Where(p => p.Id != target).Select(p => packages[p]).ToArray();
    plans.Add(target, new {
        versions = dependencies.OrderBy(p => p.Id, StringComparer.Ordinal).ToDictionary(p => p.Id, p => p.Version),
        components = dependencies.SelectMany(p => p.Components ?? []).Distinct().Order(StringComparer.Ordinal)
    });
}

var result = (JsonSerializer.Serialize(new { sourceSha256 = hash, targets = plans }, json) + "\n").ReplaceLineEndings("\n");
if (args.Length == 0)
    File.WriteAllText(output, result);
else if (!File.Exists(output) || File.ReadAllText(output).ReplaceLineEndings("\n") != result)
{
    Console.Error.WriteLine("Stale dependencies.lock.json. Run dotnet run --project resolve and review the diff.");
    return 1;
}
Console.WriteLine(result);
return 0;

static PackageIdentity[] Solve(IEnumerable<string> roots, ResolverPackage[] candidates, PackageIdentity[] preferred)
{
    var context = new PackageResolverContext(DependencyBehavior.Highest, roots, [], [], preferred,
        candidates, [], NullLogger.Instance);
    return new PackageResolver().Resolve(context, CancellationToken.None).ToArray();
}

record Catalog(Dictionary<string, Dictionary<string, string>> Targets, Package[] Packages);

record Package(string Id, string Version, Dictionary<string, string>? Requires = null,
    string[]? Components = null, bool Preferred = false)
{
    public PackageIdentity Identity => new(Id, NuGetVersion.Parse(Version));
    public ResolverPackage Candidate() => new(Id, Identity.Version,
        (Requires ?? []).Select(d => new PackageDependency(d.Key, VersionRange.Parse(d.Value))),
        listed: true, absent: false);
}
