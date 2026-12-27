using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace HandsUp;

/// Ce que l'utilisateur a choisi (titres, couleurs, personnages, plis, pause, place de la fenêtre).
/// Gardé par HandsUp seulement : la conversation elle-même n'est pas modifiée.
sealed class Preferences
{
    public Dictionary<string, string> Titles { get; set; } = [];
    public Dictionary<string, int> Colors { get; set; } = [];
    /// Dossier → identifiant du personnage.
    public Dictionary<string, string> Creatures { get; set; } = [];
    /// Agents pliés, avec leur état au moment du pli.
    public Dictionary<string, AgentStatus> FoldedAgents { get; set; } = [];
    /// Projets pliés, puis les agents qui y sont cachés, avec leur état à ce moment.
    public Dictionary<string, Dictionary<string, AgentStatus>> FoldedProjects { get; set; } = [];
    /// En pause jusqu'à ce que l'utilisateur reprenne.
    public bool Paused { get; set; }
    /// En pause jusqu'à ce moment.
    public DateTimeOffset? PausedUntil { get; set; }
    /// Agents, puis projets, en sommeil jusqu'à ce moment.
    public Dictionary<string, DateTimeOffset> SnoozedAgents { get; set; } = [];
    public Dictionary<string, DateTimeOffset> SnoozedProjects { get; set; } = [];
    public bool SleepAllowed { get; set; }
    /// Gauche, haut, largeur et hauteur de la fenêtre dépliée, en pixels.
    public int[]? Position { get; set; }
    /// Limites dont le passage à 80 % a déjà été signalé.
    public HashSet<string> AlertedLimits { get; set; } = [];

    static readonly JsonSerializerOptions Json = new() { WriteIndented = true, Converters = { new JsonStringEnumConverter() } };
    readonly Dictionary<string, string> automaticCreatures = [];
    readonly Dictionary<string, int> automaticColors = [];
    string path = "";

    public static Preferences Load(string path)
    {
        Preferences? loaded = null;
        try { loaded = JsonSerializer.Deserialize<Preferences>(File.ReadAllText(path), Json); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException) { }
        loaded ??= new Preferences();
        loaded.path = path;
        return loaded;
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path + ".new", JsonSerializer.Serialize(this, Json));
            File.Move(path + ".new", path, true);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }

    // Titres

    public string Title(Agent agent) => Titles.GetValueOrDefault(agent.Key) ?? agent.Title;

    /// Un titre vide rend le titre d'origine.
    public void Rename(Agent agent, string text)
    {
        text = text.Trim();
        if (text.Length == 0 || text == agent.Title) Titles.Remove(agent.Key); else Titles[agent.Key] = text;
        Save();
    }

    // Plis. Un agent se déplie de lui-même dès que son état change, aussi dans un projet plié, dont
    // les autres agents restent cachés.

    public bool IsFolded(Agent agent) => FoldedAgents.ContainsKey(agent.Key);
    public bool IsFolded(AgentGroup group) => FoldedProjects.ContainsKey(group.Id);
    public bool IsHidden(Agent agent) => FoldedProjects.GetValueOrDefault(agent.Folder ?? "")?.ContainsKey(agent.Key) == true;

    public void ToggleFold(Agent agent)
    {
        if (!FoldedAgents.Remove(agent.Key)) FoldedAgents[agent.Key] = agent.State;
        Save();
    }

    public void ToggleFold(AgentGroup group)
    {
        if (!FoldedProjects.Remove(group.Id)) FoldedProjects[group.Id] = group.Agents.ToDictionary(agent => agent.Key, agent => agent.State);
        Save();
    }

    public void FoldFinished(IEnumerable<Agent> agents)
    {
        foreach (var agent in agents)
            if (agent.State == AgentStatus.Done && !agent.IsAwaitingTasks) FoldedAgents[agent.Key] = agent.State;
        Save();
    }

    public void UnfoldChanged(IEnumerable<Agent> agents)
    {
        var changed = false;
        foreach (var agent in agents)
        {
            if (FoldedAgents.TryGetValue(agent.Key, out var state) && state != agent.State) changed |= FoldedAgents.Remove(agent.Key);
            if (FoldedProjects.GetValueOrDefault(agent.Folder ?? "") is { } hidden && hidden.TryGetValue(agent.Key, out state)
                && state != agent.State) changed |= hidden.Remove(agent.Key);
        }
        if (changed) Save();
    }

    // Pause et sommeil

    public bool IsPaused => Paused || PausedUntil != null;

    /// Sans heure de fin, la pause dure jusqu'à `Resume`.
    public void Pause(DateTimeOffset? until)
    {
        (Paused, PausedUntil) = (until == null, until);
        Save();
    }

    public void Resume()
    {
        (Paused, PausedUntil) = (false, null);
        Save();
    }

    /// Un agent dort de lui-même ou avec son projet : la fin la plus tardive compte.
    public DateTimeOffset? SnoozeEnd(Agent agent) => new[] { Find(SnoozedAgents, agent.Key), ProjectSnoozeEnd(agent.Folder) }.Max();
    public DateTimeOffset? ProjectSnoozeEnd(string? folder) => Find(SnoozedProjects, ProjectKey(folder));

    static DateTimeOffset? Find(Dictionary<string, DateTimeOffset> snoozed, string key) => snoozed.TryGetValue(key, out var end) ? end : null;

    /// Null réveille.
    public void Snooze(Agent agent, DateTimeOffset? until) => Set(SnoozedAgents, agent.Key, until);
    public void Snooze(string? folder, DateTimeOffset? until) => Set(SnoozedProjects, ProjectKey(folder), until);

    /// Windows confond « C:\Projet » et « c:\projet ».
    static string ProjectKey(string? folder) => (folder ?? "").ToLowerInvariant();

    void Set(Dictionary<string, DateTimeOffset> snoozed, string key, DateTimeOffset? until)
    {
        if (until is { } end) snoozed[key] = end; else snoozed.Remove(key);
        Save();
    }

    /// Met fin à ce qui est passé. Vrai si quelque chose vient de finir.
    public bool Expire(DateTimeOffset now)
    {
        var changed = PausedUntil <= now;
        if (changed) PausedUntil = null;
        foreach (var snoozed in new[] { SnoozedAgents, SnoozedProjects })
            foreach (var over in snoozed.Where(entry => entry.Value <= now).Select(entry => entry.Key).ToList()) changed |= snoozed.Remove(over);
        if (changed) Save();
        return changed;
    }

    // Personnages et couleurs

    public Creature CreatureOf(string? folder) =>
        Creature.Named(Creatures.GetValueOrDefault(folder ?? "")) ?? Creature.Named(automaticCreatures.GetValueOrDefault(folder ?? "")) ?? Creature.All[0];

    public int ColorOf(Agent agent) => ColorOf(agent.Key) ?? 0;

    int? ColorOf(string key) =>
        Colors.TryGetValue(key, out var chosen) && chosen >= 0 && chosen < AgentColor.All.Length ? chosen
            : automaticColors.TryGetValue(key, out var automatic) ? automatic : null;

    /// Null rend le choix automatique.
    public void ChooseColor(Agent agent, int? color)
    {
        if (color is { } index) Colors[agent.Key] = index; else Colors.Remove(agent.Key);
        Save();
    }

    /// Null rend le choix automatique.
    public void ChooseCreature(string? folder, string? creature)
    {
        if (creature != null) Creatures[folder ?? ""] = creature; else Creatures.Remove(folder ?? "");
        Save();
    }

    /// Un personnage par projet et une couleur par conversation, différents tant qu'il en reste. L'ordre
    /// reçu compte : il doit être toujours le même.
    public void Assign(List<AgentGroup> groups)
    {
        foreach (var gone in automaticCreatures.Keys.Where(id => groups.All(group => group.Id != id)).ToList()) automaticCreatures.Remove(gone);
        foreach (var group in groups.Where(group => !automaticCreatures.ContainsKey(group.Id)))
        {
            var used = groups.Select(other => Creatures.GetValueOrDefault(other.Id) ?? automaticCreatures.GetValueOrDefault(other.Id)).ToHashSet();
            automaticCreatures[group.Id] = Creature.All[Pick(group.Id, Creature.All.Length, index => !used.Contains(Creature.All[index].Id))].Id;
        }
        foreach (var gone in automaticColors.Keys.Where(key => !groups.Any(group => group.Agents.Any(agent => agent.Key == key))).ToList()) automaticColors.Remove(gone);
        foreach (var group in groups)
            foreach (var agent in group.Agents.Where(agent => !automaticColors.ContainsKey(agent.Key)))
            {
                var used = group.Agents.Select(other => ColorOf(other.Key)).ToHashSet();
                automaticColors[agent.Key] = Pick(agent.Key, AgentColor.All.Length, index => !used.Contains(index));
            }
    }

    /// Partir d'un nombre calculé sur la clé donne le même résultat à chaque lancement, sauf si la
    /// place est prise.
    static int Pick(string key, int count, Func<int, bool> isFree)
    {
        var hash = 5381u;
        foreach (var value in System.Text.Encoding.UTF8.GetBytes(key)) hash = unchecked(hash * 33 + value);
        var start = (int)(hash % (uint)count);
        return Enumerable.Range(0, count).Select(step => (start + step) % count).Where(isFree).DefaultIfEmpty(start).First();
    }
}
