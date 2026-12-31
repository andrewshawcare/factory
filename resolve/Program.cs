using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using NuGet.Common;
using NuGet.Packaging.Core;
using NuGet.Resolver;
using NuGet.Versioning;

const string output = "catalog.lock.json";
var json = new JsonSerializerOptions(JsonSerializerDefaults.Web) {
    WriteIndented = true, AllowDuplicateProperties = false,
    UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
    DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
};
try
{
    if (args is not ([] or ["--check"]))
        throw new InvalidDataException("Use dotnet run --project resolve [-- --check] from the repository root.");

    var input = File.ReadAllText("catalog.json").ReplaceLineEndings("\n");
    var catalog = JsonSerializer.Deserialize<Catalog>(input, json)!;
    var plan = new {
        sourceSha256 = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(input))),
        packages = Resolve(catalog)
    };
    var result = JsonSerializer.Serialize(plan, json).ReplaceLineEndings("\n") + "\n";
    if (args.Length == 0)
        File.WriteAllText(output, result);
    else if (!File.Exists(output) || File.ReadAllText(output).ReplaceLineEndings("\n") != result)
        throw new InvalidDataException("Stale catalog.lock.json. Run dotnet run --project resolve and review the diff.");
    Console.WriteLine($"Resolved {plan.packages.Length} packages across {catalog.Profiles.Count} profiles.");
    return 0;
}
catch (Exception error)
{
    Console.Error.WriteLine(error.Message);
    return 1;
}

static Node[] Resolve(Catalog catalog)
{
    var (profiles, packages) = catalog;
    packages ??= [];
    if (profiles.Values.Any(ids => ids is not { Length: > 0 }))
        throw new InvalidDataException("Each profile must name at least one package.");

    // Only profile entries can introduce a WinGet app. Keep dependency references strict.
    var roots = profiles.Values.SelectMany(ids => ids).Distinct().ToArray();
    foreach (var id in roots)
    {
        if (id != null && packages.ContainsKey(id)) continue;
        if (id == null || !id.Contains('.'))
            throw new InvalidDataException($"Expected a WinGet package ID or a declared package, got '{id}'.");
        packages.Add(id, new());
    }
    foreach (var ids in new[] { profiles.Keys.ToArray(), packages.Keys.ToArray() })
        if (ids.Length == 0 || ids.Distinct(StringComparer.OrdinalIgnoreCase).Count() != ids.Length ||
            ids.Any(id => !Regex.IsMatch(id, @"\A[a-zA-Z0-9][a-zA-Z0-9._+-]*\z")))
            throw new InvalidDataException("Use unique profile names and package IDs.");

    var available = new Dictionary<PackageIdentity, Node>(PackageIdentity.Comparer);
    var preferred = new List<PackageIdentity>();
    var candidates = new List<ResolverPackage>();
    foreach (var (id, p) in packages)
    {
        if (p.Via != null && (p.Installer != null || !packages.TryGetValue(p.Via, out var provider) ||
            provider.Installer != "visualStudio"))
            throw new InvalidDataException($"Invalid installer for {id} via {p.Via}.");
        if (p.Installer is not (null or "winget" or "codex" or "wsl" or "visualStudio"))
            throw new InvalidDataException($"Unknown installer for {id}.");
        if (p.Options != null && (p.Version != null || p.Components != null || p.Options.Length == 0 ||
            p.Options.Count(v => v.Preferred) > 1))
            throw new InvalidDataException($"Invalid alternatives for {id}.");

        foreach (var option in p.Options ?? [new Option(p.Version, p.Components)])
        {
            var rolling = p.Via == null && p.Installer is null or "winget" or "codex";
            if (rolling != (option.Version == null) || (p.Via != null) != (option.Components is { Length: > 0 }))
                throw new InvalidDataException($"Check version and components for {id}. Ordinary WinGet apps and Codex CLI are unversioned.");

            var requirements = new Dictionary<string, string>(p.Requires ?? []);
            if (p.Via != null) requirements.TryAdd(p.Via, "*");
            var edges = new List<PackageDependency>();
            foreach (var (dependency, range) in requirements)
            {
                if (!packages.TryGetValue(dependency, out var target))
                    throw new InvalidDataException($"{id} requires unknown package {dependency}.");
                if (range != "*" && target.Version == null && target.Options == null)
                    throw new InvalidDataException($"{id} cannot constrain unversioned {dependency}.");
                edges.Add(new(dependency, range == "*" ? VersionRange.All : VersionRange.Parse(range)));
            }

            // NuGet needs an identity even for unversioned apps. Never publish that placeholder.
            var candidate = new ResolverPackage(id, NuGetVersion.Parse(option.Version ?? "0.0.0"), edges, true, false);
            candidates.Add(candidate);
            if (option.Preferred) preferred.Add(candidate);
            available.Add(candidate, new Node(id, p.Installer, option.Version, p.Via, option.Components,
                requirements.Count == 0 ? null : requirements.Keys.ToArray(), p.Note));
        }
    }

    var context = new PackageResolverContext(DependencyBehavior.Highest, roots, [], [], preferred,
        candidates, [], NullLogger.Instance);
    var resolved = new PackageResolver().Resolve(context, CancellationToken.None).Select(p => available[p]).ToArray();

    // Components share one installer invocation. Its prerequisites must include
    // those of the selected components, even if the base app doesn't need them.
    var owner = resolved.ToDictionary(p => p.Id, p => p.Via ?? p.Id);
    var groups = resolved.ToLookup(p => owner[p.Id]);
    var steps = groups.Select(group => new ResolverPackage(group.Key, new NuGetVersion(0, 0, 0),
        group.SelectMany(p => p.Requires ?? []).Select(id => owner[id]).Distinct()
            .Where(id => id != group.Key).Select(id => new PackageDependency(id)), true, false)).ToArray();
    if (ResolverUtility.FindFirstCircularDependency(steps).Any())
        throw new InvalidDataException("Grouping components creates a cycle between installers.");
    return ResolverUtility.TopologicalSort(steps).SelectMany(step => groups[step.Id]).ToArray();
}

record Catalog(Dictionary<string, string[]> Profiles, Dictionary<string, Package>? Packages);
record Package(string? Installer = null, string? Version = null, string? Via = null, string[]? Components = null,
    Dictionary<string, string>? Requires = null, string? Note = null, Option[]? Options = null);
record Option(string? Version, string[]? Components, bool Preferred = false);
record Node(string Id, string? Installer, string? Version, string? Via, string[]? Components, string[]? Requires, string? Note);
