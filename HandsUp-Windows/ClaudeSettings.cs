using System.IO;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace HandsUp;

/// Une option de HandsUp qui passe par des hooks dans les réglages de Claude Code.
sealed record HookFeature(string Mode, string[] Events, int Timeout, bool Async = false)
{
    public static readonly HookFeature Approve = new("permission", ["PermissionRequest"], 600);
    public static readonly HookFeature Background = new("stop", ["Stop", "UserPromptSubmit"], 5);
    public static readonly HookFeature Launch = new("launch", ["SessionStart", "UserPromptSubmit"], 5, Async: true);
}

/// Ajoute ou retire les hooks de HandsUp dans settings.json, sans toucher au reste. Le fichier est
/// d'abord copié à côté. Un fichier illisible arrête tout, sans modification.
sealed class ClaudeSettings(string path, string program)
{
    static readonly JsonSerializerOptions Output = new() { WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    /// Vrai si l'option est installée pour ce programme-ci, à l'endroit où il est maintenant.
    public bool IsInstalled(HookFeature feature)
    {
        try
        {
            var hooks = Read(File.Exists(path) ? File.ReadAllText(path) : "")["hooks"] as JsonObject;
            return feature.Events.All(name => (hooks?[name] as JsonArray ?? []).Any(group =>
                (group?["hooks"] as JsonArray ?? []).Any(hook => IsOurs(hook, feature)
                    && string.Equals(Text(hook!["command"]), program, StringComparison.OrdinalIgnoreCase))));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or InvalidOperationException or ArgumentException) { return false; }
    }

    /// Rend le chemin de la copie de sauvegarde, ou null s'il n'y avait rien à changer ou à copier.
    public string? Set(HookFeature feature, bool install)
    {
        var target = File.Exists(path) ? File.ResolveLinkTarget(path, true)?.FullName ?? path : path;
        var before = File.Exists(target) ? File.ReadAllText(target) : null;
        var settings = Read(before ?? "");
        var original = settings.ToJsonString();
        var hooks = settings["hooks"] == null ? [] : settings["hooks"]!.AsObject();

        foreach (var name in feature.Events)
        {
            var groups = hooks[name] == null ? [] : hooks[name]!.AsArray();
            foreach (var group in groups.ToList())
            {
                if (group?["hooks"] is not JsonArray list || list.Count == 0) continue;
                foreach (var hook in list.Where(hook => IsOurs(hook, feature)).ToList()) list.Remove(hook);
                if (list.Count == 0) groups.Remove(group);
            }
            if (install)
            {
                var hook = new JsonObject
                {
                    ["type"] = "command",
                    ["command"] = program,
                    ["args"] = new JsonArray("--hook", feature.Mode),
                    ["timeout"] = feature.Timeout,
                };
                if (feature.Async) hook["async"] = true;
                groups.Add((JsonNode)new JsonObject { ["hooks"] = new JsonArray(hook) });
            }
            if (groups.Count == 0) hooks.Remove(name);
            else if (groups.Parent == null) hooks[name] = groups;
        }
        if (hooks.Count == 0) settings.Remove("hooks");
        else if (hooks.Parent == null) settings["hooks"] = hooks;

        if (settings.ToJsonString() == original) return null;
        Directory.CreateDirectory(Path.GetDirectoryName(target)!);
        string? backup = null;
        if (before != null)
        {
            backup = $"{target}.handsup-sauvegarde-{DateTime.Now:yyyyMMdd-HHmmss-fff}";
            File.Copy(target, backup);
        }
        File.WriteAllText(target + ".handsup-new", settings.ToJsonString(Output) + "\n");
        // Claude Code écrit aussi dans ce fichier.
        if (before != null && File.ReadAllText(target) != before)
        {
            File.Delete(target + ".handsup-new");
            throw new IOException("Le fichier de réglages vient d'être modifié par un autre programme. Réessayez.");
        }
        File.Move(target + ".handsup-new", target, true);
        return backup;
    }

    static JsonObject Read(string text) => string.IsNullOrWhiteSpace(text) ? [] : JsonNode.Parse(text)!.AsObject();

    /// Reconnaît aussi un HandsUp qui était dans un autre dossier.
    static bool IsOurs(JsonNode? hook, HookFeature feature) =>
        hook is JsonObject && string.Equals(Path.GetFileName(Text(hook["command"])), "HandsUp.exe", StringComparison.OrdinalIgnoreCase)
        && hook["args"] is JsonArray { Count: 2 } args && Text(args[0]) == "--hook" && Text(args[1]) == feature.Mode;

    static string? Text(JsonNode? node) => node is JsonValue value && value.TryGetValue(out string? text) ? text : null;
}
