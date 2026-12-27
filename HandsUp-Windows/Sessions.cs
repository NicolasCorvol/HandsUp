using System.IO;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace HandsUp;

enum AgentStatus { NeedsApproval, Asking, Working, Done, Idle, Unknown }

/// Une conversation Claude Code ouverte, telle qu'elle est affichée.
/// `Key` identifie la conversation dans la durée ; `SessionId` est l'identifiant que voient les hooks.
sealed record Agent(string Key, string SessionId, string? HostId, string Title, string? Folder, AgentStatus State,
                    double Since, int Pid, int Background = 0, int BackgroundAgents = 0, bool Busy = false, bool IsSnoozed = false)
{
    public bool NeedsYou => State is AgentStatus.NeedsApproval or AgentStatus.Asking;
    /// Vous attend, sans être en sommeil.
    public bool CallsYou => NeedsYou && !IsSnoozed;
    /// L'agent a répondu, mais reprendra à la fin d'une tâche.
    public bool IsAwaitingTasks => State == AgentStatus.Done && Background > 0;
    public bool IsFinished => State == AgentStatus.Done && !IsAwaitingTasks;
    public bool IsActive => State == AgentStatus.Working || Busy;

    /// Le lien que l'application Claude donne elle-même à une conversation. L'identifiant vient d'un
    /// fichier : rien d'autre que sa forme exacte n'est accepté.
    public string? Link => HostId != null && Regex.IsMatch(HostId, @"\Alocal_[0-9a-fA-F-]{36}\z")
        ? "claude://claude.ai/epitaxy/" + HostId : null;

    public string Label => IsAwaitingTasks ? Replied : State switch
    {
        AgentStatus.NeedsApproval => "Attend votre accord",
        AgentStatus.Asking => "Pose une question",
        AgentStatus.Working => "Travaille",
        AgentStatus.Done => "Terminé",
        AgentStatus.Idle => "Prêt",
        _ => "État inconnu",
    };

    public string ShortLabel => State switch
    {
        AgentStatus.NeedsApproval => "Accord",
        AgentStatus.Asking => "Question",
        _ => Label,
    };

    /// Par exemple « A répondu · 1 agent · 2 tâches ».
    string Replied
    {
        get
        {
            var agents = Math.Clamp(BackgroundAgents, 0, Background);
            var tasks = Background - agents;
            return "A répondu" + (agents > 0 ? $" · {agents} agent{(agents > 1 ? "s" : "")}" : "")
                + (tasks > 0 ? $" · {tasks} tâche{(tasks > 1 ? "s" : "")}" : "");
        }
    }

    /// « 4 min » ou « 2 h 05 ». Rien sous une minute, ni quand il n'y a rien à mesurer.
    public string? Duration(DateTimeOffset now)
    {
        if (State is AgentStatus.Idle or AgentStatus.Unknown || Since <= 0) return null;
        var minutes = (int)(now.ToUnixTimeMilliseconds() / 1000.0 - Since) / 60;
        return minutes < 1 ? null : minutes < 60 ? $"{minutes} min" : $"{minutes / 60} h {minutes % 60:00}";
    }

    public string StatusLine(DateTimeOffset now, bool brief = false) =>
        (brief ? ShortLabel : Label) + (Duration(now) is { } duration ? " · " + duration : "");
}

/// Les conversations d'un même dossier.
sealed record AgentGroup(string? Folder, List<Agent> Agents)
{
    public string Id => Folder ?? "";
    public string Name => Folder == null ? "Autres" : SessionReader.FolderName(Folder);

    public static List<AgentGroup> From(IEnumerable<Agent> agents) =>
        [.. agents.GroupBy(agent => agent.Folder)
            .Select(group => new AgentGroup(group.Key, [.. group]))
            .OrderBy(group => group.Name, StringComparer.CurrentCultureIgnoreCase).ThenBy(group => group.Id, StringComparer.Ordinal)];

    /// Du plus urgent au moins urgent : qui vous attend depuis le plus longtemps, puis tous les autres.
    static double Rank(Agent agent) => !agent.CallsYou ? double.PositiveInfinity : agent.Since > 0 ? agent.Since : double.MaxValue;

    /// Les urgences en haut, le reste dans l'ordre reçu. Avec `held`, l'ordre déjà affiché est gardé et
    /// les nouveaux vont à la fin : rien ne doit changer de place sous la souris.
    public static List<AgentGroup> Arrange(List<AgentGroup> groups, List<AgentGroup>? held = null)
    {
        if (held == null)
            return [.. groups.Select(group => group with { Agents = [.. group.Agents.OrderBy(Rank)] }).OrderBy(group => group.Agents.Min(Rank))];
        static int Place(int index) => index < 0 ? int.MaxValue : index;
        var agents = held.SelectMany(group => group.Agents).Select(agent => agent.Key).ToList();
        return [.. groups.Select(group => group with { Agents = [.. group.Agents.OrderBy(agent => Place(agents.IndexOf(agent.Key)))] })
            .OrderBy(group => Place(held.FindIndex(old => old.Id == group.Id)))];
    }

    /// La conversation que le raccourci ouvre : celle qui attend depuis le plus longtemps, si un lien y mène.
    public static Agent? LongestWaiting(IEnumerable<Agent> agents) =>
        agents.Where(agent => agent.CallsYou && agent.Link != null).MinBy(Rank);
}

/// Lit la liste que Claude Code tient de ses propres sessions, sans rien y écrire. Ce format n'est
/// pas documenté : tout, sauf les identifiants, est facultatif.
sealed class SessionReader(string sessions, BackgroundTasks tasks, string probe)
{
    sealed record Session(int Pid, string? SessionId, string? HostSessionId, string? Cwd, string? Kind, string? Name,
                          double? StartedAt, string? ProcStart, string? Status, double? StatusUpdatedAt,
                          string? WaitingFor, double? PromptedAt);

    static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    Dictionary<string, Session> previous = [];

    /// Dans un ordre fixe, pour que les lignes ne bougent pas sous la souris.
    public List<Agent> Read()
    {
        var current = new Dictionary<string, Session>();
        // Seulement *.json : à côté, les fichiers .key contiennent des jetons.
        foreach (var file in Directory.Exists(sessions) ? Directory.GetFiles(sessions, "*.json") : [])
        {
            // Un fichier en cours d'écriture garde sa dernière valeur lue.
            if ((Parse(file) ?? previous.GetValueOrDefault(file)) is { } session) current[file] = session;
        }
        previous = current;

        var agents = new Dictionary<string, Agent>();
        foreach (var session in current.Values)
        {
            if (session.Kind is not (null or "interactive")) continue;
            // La jauge d'utilisation interroge Claude Code depuis ce dossier : ce n'est pas un agent.
            if (string.Equals(session.Cwd, probe, StringComparison.OrdinalIgnoreCase)) continue;
            if (Native.ProcessStarted(session.Pid) is not { } started) continue;
            if (long.TryParse(session.ProcStart, out var expected) && expected != started) continue;
            var agent = ToAgent(session);
            // Une conversation peut tourner deux fois : la dernière qui a changé compte.
            if (!agents.TryGetValue(agent.Key, out var other) || other.Since < agent.Since) agents[agent.Key] = agent;
        }
        // Windows ne distingue pas les majuscules : « C:\Projet » et « c:\projet » sont un seul dossier.
        var folders = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var folder in agents.Values.Select(agent => agent.Folder).OfType<string>().Order(StringComparer.Ordinal)) folders.TryAdd(folder, folder);
        return [.. agents.Values.Select(agent => agent.Folder == null ? agent : agent with { Folder = folders[agent.Folder] })
            .OrderBy(agent => agent.Key, StringComparer.Ordinal)];
    }

    static Session? Parse(string file)
    {
        try
        {
            // Le partage complet évite de gêner Claude Code quand il remplace le fichier.
            using var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var session = JsonSerializer.Deserialize<Session>(stream, Json);
            return session is { Pid: > 0, SessionId.Length: > 0 } ? session : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException) { return null; }
    }

    Agent ToAgent(Session session)
    {
        var changed = session.StatusUpdatedAt ?? session.StartedAt ?? 0;
        var state = Status(session.Status, session.WaitingFor, session.PromptedAt != null);
        // Pendant qu'un sous-agent travaille, Claude Code reste « busy » alors que l'agent a répondu :
        // seul un relevé écrit pendant cette période le dit.
        var from = state == AgentStatus.Working ? changed : session.StartedAt ?? 0;
        var report = state is AgentStatus.Working or AgentStatus.Done ? tasks.Report(session.SessionId!, from) : null;
        var busy = state == AgentStatus.Working && report != null;
        if (busy) (state, changed) = (AgentStatus.Done, report!.Value.Written);
        var name = session.Name is { Length: > 0 } text ? text[..Math.Min(text.Length, 200)] : null;
        return new Agent(session.HostSessionId ?? session.SessionId!, session.SessionId!, session.HostSessionId,
                         name ?? (session.Cwd == null ? "Claude Code" : FolderName(session.Cwd)), session.Cwd, state,
                         Math.Round(changed / 1000), session.Pid, report?.Count ?? 0, report?.Agents ?? 0, busy);
    }

    public static AgentStatus Status(string? status, string? waitingFor, bool prompted) => status switch
    {
        "busy" => AgentStatus.Working,
        "waiting" => waitingFor is "permission prompt" or "sandbox request" or "worker request"
            ? AgentStatus.NeedsApproval : AgentStatus.Asking,
        "idle" => prompted ? AgentStatus.Done : AgentStatus.Idle,
        _ => AgentStatus.Unknown,
    };

    public static string FolderName(string folder) =>
        Path.GetFileName(Path.TrimEndingDirectorySeparator(folder)) is { Length: > 0 } name ? name : folder;
}

/// Combien de tâches tournaient encore quand un agent a fini de répondre. Le hook Stop l'écrit,
/// UserPromptSubmit l'efface, le lecteur de sessions le relit. Deux nombres seulement : toutes les
/// tâches, et les agents parmi elles.
sealed class BackgroundTasks(string directory)
{
    /// Claude Code ne prévient pas toujours quand une tâche disparaît : un vieux relevé ne compte plus.
    public static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(30);
    static readonly HashSet<string> AgentTypes = ["subagent", "workflow", "teammate", "cloud session"];

    string? FileOf(string session) =>
        Regex.IsMatch(session, @"\A[0-9A-Za-z_-]{1,100}\z") ? Path.Combine(directory, session + ".txt") : null;

    /// L'entrée de l'un ou l'autre hook.
    public void Record(byte[] input)
    {
        using var document = JsonDocument.Parse(input);
        var root = document.RootElement;
        var name = root.GetProperty("hook_event_name").GetString();
        if (name is not ("Stop" or "UserPromptSubmit") || FileOf(root.GetProperty("session_id").GetString()!) is not { } file) return;
        var running = name == "Stop" && root.TryGetProperty("background_tasks", out var list) && list.ValueKind == JsonValueKind.Array
            ? list.EnumerateArray().ToList() : [];
        if (running.Count == 0)
        {
            if (File.Exists(file)) File.Delete(file);
            return;
        }
        var agents = running.Count(task => task.ValueKind == JsonValueKind.Object && task.TryGetProperty("type", out var type)
                                           && type.ValueKind == JsonValueKind.String && AgentTypes.Contains(type.GetString()!));
        Directory.CreateDirectory(directory);
        File.WriteAllText(file, $"{running.Count} {agents}");
    }

    /// Null s'il n'y a rien. Un nombre écrit avant `since` (ms Unix) concerne un tour précédent.
    public (int Count, int Agents, double Written)? Report(string session, double since)
    {
        try
        {
            if (FileOf(session) is not { } file || !File.Exists(file)) return null;
            var written = new DateTimeOffset(File.GetLastWriteTimeUtc(file)).ToUnixTimeMilliseconds();
            var numbers = File.ReadAllText(file).Split(' ');
            return written >= since && DateTimeOffset.Now.ToUnixTimeMilliseconds() - written < Lifetime.TotalMilliseconds && numbers.Length == 2 && int.TryParse(numbers[0], out var count) && count > 0
                && int.TryParse(numbers[1], out var agents) ? (count, agents, written) : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }
}

static class Git
{
    /// La branche d'un dossier, ou le début du commit s'il est détaché. Ne lit que .git.
    public static string? Branch(string? folder)
    {
        try
        {
            for (var directory = folder == null ? null : new DirectoryInfo(folder); directory != null; directory = directory.Parent)
            {
                var git = Path.Combine(directory.FullName, ".git");
                if (File.Exists(git))
                {
                    // Dans un « worktree », .git est un fichier qui dit où est le vrai dossier.
                    var link = File.ReadAllText(git).Trim();
                    if (!link.StartsWith("gitdir: ")) return null;
                    git = Path.Combine(directory.FullName, link[8..]);
                }
                else if (!Directory.Exists(git)) continue;
                var head = File.ReadAllText(Path.Combine(git, "HEAD")).Trim();
                return head.StartsWith("ref: refs/heads/") ? head[16..] : head.Length > 0 ? head[..Math.Min(7, head.Length)] : null;
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or System.Security.SecurityException) { }
        return null;
    }
}
