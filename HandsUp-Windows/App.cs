using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace HandsUp;

/// Les dossiers et les noms utilisés par HandsUp. Rien dans AppData : l'application Claude y est
/// isolée, et ce que ses hooks y écriraient resterait invisible de la fenêtre.
static class Places
{
    static readonly string Home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    public static readonly string Data = Environment.GetEnvironmentVariable("HANDSUP_DIR") ?? Path.Combine(Home, ".handsup");
    public static readonly string Claude = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR") ?? Path.Combine(Home, ".claude");
    public static readonly string Preferences = Path.Combine(Data, "preferences.json"), Probe = Path.Combine(Data, "probe"),
        Sessions = Path.Combine(Claude, "sessions"), ClaudeSettings = Path.Combine(Claude, "settings.json");
    public static readonly BackgroundTasks Background = new(Path.Combine(Data, "background"));
    public static readonly string Program = Environment.ProcessPath!;
    /// Propre à l'utilisateur et au dossier de données : verrou d'instance unique et canal des demandes.
    public static readonly string Instance = "HandsUp-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Data.ToLowerInvariant())))[..16];
}

/// L'application : relit l'état deux fois par seconde et prévient la fenêtre quand il change.
sealed class App : Application
{
    static readonly TimeSpan ReminderEvery = TimeSpan.FromMinutes(5);

    public Preferences Preferences { get; } = Preferences.Load(Places.Preferences);
    public List<Agent> Agents { get; private set; } = [];
    public List<AgentGroup> Groups { get; private set; } = [];
    public List<UsageLimit> Limits { get; private set; } = [];
    public Dictionary<string, string?> Branches { get; private set; } = [];
    public HashSet<string> Overdue { get; private set; } = [];
    public Approvals Approvals { get; } = new(Places.Instance);

    readonly SessionReader reader = new(Places.Sessions, Places.Background, Places.Probe);
    readonly UsageProbe usage = new(Places.Probe);
    readonly ClaudeSettings settings = new(Places.ClaudeSettings, Places.Program);
    readonly CancellationTokenSource stop = new();
    readonly EventWaitHandle reveal;
    PanelWindow panel = null!;
    Forms.NotifyIcon tray = null!;
    System.Drawing.Icon calm = null!, waiting = null!, asleep = null!;
    bool asking;

    public App(EventWaitHandle reveal)
    {
        this.reveal = reveal;
        ShutdownMode = ShutdownMode.OnExplicitShutdown;
    }

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        panel = new PanelWindow(this);
        calm = TrayIcon(AgentStatus.Working);
        waiting = TrayIcon(AgentStatus.NeedsApproval);
        asleep = TrayIcon(AgentStatus.Idle);
        tray = new Forms.NotifyIcon { Icon = calm, Text = "HandsUp", Visible = true };
        tray.MouseUp += (_, click) =>
        {
            if (click.Button == Forms.MouseButtons.Left) panel.Toggle();
            else if (click.Button == Forms.MouseButtons.Right) panel.Show(MainMenu());
        };
        Refresh(force: true);
        panel.Show();
        panel.UpdateLayoutAndPlace();
        Approvals.Changed = Changed;
        _ = Approvals.Listen(stop.Token);
        new DispatcherTimer(TimeSpan.FromSeconds(0.5), DispatcherPriority.Background, (_, _) => Refresh(), Dispatcher).Start();
        // Un deuxième lancement ne fait que montrer la fenêtre du premier.
        ThreadPool.RegisterWaitForSingleObject(reveal, (_, _) => Dispatcher.BeginInvoke(panel.Reveal), null, -1, false);
        SystemEvents.UserPreferenceChanged += PreferenceChanged;
        SystemEvents.DisplaySettingsChanged += DisplayChanged;
    }

    protected override void OnExit(ExitEventArgs e)
    {
        SystemEvents.UserPreferenceChanged -= PreferenceChanged;
        SystemEvents.DisplaySettingsChanged -= DisplayChanged;
        stop.Cancel();
        tray.Dispose();
        base.OnExit(e);
    }

    void DisplayChanged(object? sender, EventArgs e) => Dispatcher.BeginInvoke(panel.UpdateLayoutAndPlace);

    void PreferenceChanged(object sender, UserPreferenceChangedEventArgs e) => Dispatcher.BeginInvoke(() =>
    {
        var dark = Theme.Dark;
        Theme.Refresh();
        if (dark != Theme.Dark) panel.UpdateLayoutAndPlace();
    });

    void Refresh(bool force = false)
    {
        var now = DateTimeOffset.Now;
        force |= Preferences.Expire(now);
        List<Agent> agents = [.. reader.Read().Select(agent => agent with { IsSnoozed = Preferences.SnoozeEnd(agent) != null })];
        usage.RefreshIfDue(agents);
        var limits = usage.Limits;
        var branches = agents.Select(agent => agent.Folder).OfType<string>().Distinct().ToDictionary(folder => folder, Git.Branch);
        var overdue = Reminders(agents, now);
        var dropped = Approvals.Update(agents, now);
        if (!force && !dropped && agents.SequenceEqual(Agents) && limits.SequenceEqual(Limits) && overdue.SetEquals(Overdue)
            && branches.Count == Branches.Count && !branches.Except(Branches).Any())
        {
            panel.UpdateDurations();
            return;
        }
        (Agents, Limits, Branches, Overdue) = (agents, limits, branches, overdue);
        Groups = AgentGroup.From(agents);
        Preferences.Assign(Groups);
        Preferences.UnfoldChanged(Agents);
        Changed();
    }

    void Changed()
    {
        UpdateTray();
        // Windows ne se met pas en veille de lui-même pendant qu'un agent travaille.
        const uint continuous = 0x80000000, systemRequired = 1;
        Native.SetThreadExecutionState(continuous | (!Preferences.SleepAllowed && Agents.Any(agent => agent.IsActive) ? systemRequired : 0));
        panel.AgentsChanged();
    }

    /// Une entrée par agent qui attend depuis trop longtemps, et une nouvelle chaque fois que le délai
    /// passe encore. C'est une entrée nouvelle qui ramène la fenêtre.
    public static HashSet<string> Reminders(List<Agent> agents, DateTimeOffset now) =>
        [.. agents.Where(agent => agent.CallsYou && agent.Since > 0)
            .Select(agent => (agent, Times: (int)((now.ToUnixTimeSeconds() - agent.Since) / ReminderEvery.TotalSeconds)))
            .Where(late => late.Times >= 1).Select(late => $"{late.agent.Key} {late.agent.Since} {late.Times}")];

    public void Open(Agent agent)
    {
        if (agent.Link is not { } link) return;
        try
        {
            // Le clic donne à HandsUp le droit de passer devant ; il le cède à l'application Claude.
            Native.AllowSetForegroundWindow(-1);
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(link) { UseShellExecute = true })?.Dispose();
        }
        catch (Exception error) when (error is System.ComponentModel.Win32Exception or InvalidOperationException)
        {
            tray.ShowBalloonTip(5000, "HandsUp", "L'application Claude n'a pas pu ouvrir cette conversation.", Forms.ToolTipIcon.Warning);
        }
    }

    /// Null : jusqu'à ce que l'utilisateur reprenne.
    void Pause(DateTimeOffset? until)
    {
        Preferences.Pause(until);
        Refresh(force: true);
    }

    void Resume()
    {
        Preferences.Resume();
        Refresh(force: true);
    }

    /// Null réveille.
    void Snooze(Agent agent, DateTimeOffset? until)
    {
        Preferences.Snooze(agent, until);
        Refresh(force: true);
    }

    void Snooze(string? folder, DateTimeOffset? until)
    {
        Preferences.Snooze(folder, until);
        Refresh(force: true);
    }

    public void FoldFinished()
    {
        Preferences.FoldFinished(Agents);
        panel.UpdateLayoutAndPlace();
    }

    void UpdateTray()
    {
        var count = Agents.Count(agent => agent.CallsYou);
        tray.Icon = count > 0 ? waiting : Preferences.IsPaused ? asleep : calm;
        tray.Text = "HandsUp" + (count > 1 ? $" : {count} agents vous attendent" : count == 1 ? " : un agent vous attend" : Preferences.IsPaused ? " (en pause)" : "");
    }

    static System.Drawing.Icon TrayIcon(AgentStatus status)
    {
        var face = new Face(Creature.All[1], AgentColor.All[0].Brush, status, side: 28);
        face.Measure(new Size(28, 28));
        face.Arrange(new Rect(0, 0, 28, 28));
        var image = new RenderTargetBitmap(28, 28, 96, 96, PixelFormats.Pbgra32);
        image.Render(face);
        var encoder = new PngBitmapEncoder { Frames = { BitmapFrame.Create(image) } };
        using var stream = new MemoryStream();
        encoder.Save(stream);
        using var bitmap = new System.Drawing.Bitmap(stream);
        var handle = bitmap.GetHicon();
        try { return (System.Drawing.Icon)System.Drawing.Icon.FromHandle(handle).Clone(); }
        finally { Native.DestroyIcon(handle); }
    }

    // Menus de la pause et du sommeil

    public void AddPauses(ItemsControl menu)
    {
        if (Preferences.IsPaused)
        {
            menu.Add("Reprendre", Resume);
            menu.Items.Add(new Separator());
        }
        menu.Add("Pendant 30 minutes", () => Pause(DateTimeOffset.Now.AddMinutes(30)));
        menu.Add("Pendant 1 heure", () => Pause(DateTimeOffset.Now.AddHours(1)));
        menu.Add("Pendant 2 heures", () => Pause(DateTimeOffset.Now.AddHours(2)));
        menu.Add("Jusqu'à 9 h", () => Pause(Quiet.NextNine(DateTime.Now)));
        menu.Add("Jusqu'à…", () =>
        {
            asking = true;
            try { if (Quiet.AskTime() is { } until) Pause(until); }
            finally { asking = false; }
            Native.SetForegroundWindow(panel.BeforeMenu);
        }).IsEnabled = !asking;
        menu.Add("Jusqu'à ce que je reprenne", () => Pause(null));
    }

    public void AddSnoozes(ItemsControl menu, Agent agent)
    {
        if (Preferences.ProjectSnoozeEnd(agent.Folder) is { } end)
            menu.Add($"En sommeil avec le projet jusqu'à {Quiet.Describe(end.LocalDateTime, DateTime.Now)}").IsEnabled = false;
        AddNaps(menu, Preferences.SnoozedAgents.ContainsKey(agent.Key), until => Snooze(agent, until));
    }

    public void AddSnoozes(ItemsControl menu, string? folder) =>
        AddNaps(menu, Preferences.ProjectSnoozeEnd(folder) != null, until => Snooze(folder, until));

    static void AddNaps(ItemsControl menu, bool isSnoozed, Action<DateTimeOffset?> snooze)
    {
        if (isSnoozed) menu.Add("Réveiller", () => snooze(null));
        if (menu.Items.Count > 0) menu.Items.Add(new Separator());
        foreach (var (name, end) in Quiet.Naps) menu.Add(name, () => snooze(end(DateTimeOffset.Now)));
    }

    // Menu des options

    public ContextMenu MainMenu()
    {
        var menu = Theme.Menu();
        menu.Add("Plier les agents terminés", FoldFinished);
        menu.Items.Add(new Separator());
        AddPauses(menu.Add("Pause : ne plus réapparaître" + (Preferences.PausedUntil is { } end ? $" (encore {Quiet.Left(end, DateTimeOffset.Now)})" : ""), check: Preferences.IsPaused));
        menu.Add("Empêcher la mise en veille pendant le travail", () =>
        {
            Preferences.SleepAllowed = !Preferences.SleepAllowed;
            Preferences.Save();
            Changed();
        }, !Preferences.SleepAllowed);
        menu.Items.Add(new Separator());
        AddFeature(menu, HookFeature.Approve, "Répondre aux demandes depuis HandsUp",
            "HandsUp montrera ce que les agents demandent, avec des boutons Autoriser et Refuser, et les réponses à leurs questions.\n\n" +
            "Un clic sur « Autoriser » laisse l'agent agir, exactement comme dans l'application Claude. HandsUp n'autorise jamais rien de lui-même.");
        AddFeature(menu, HookFeature.Background, "Suivre les tâches de fond",
            "HandsUp distinguera un agent qui a terminé d'un agent qui a répondu mais dont des tâches tournent encore.");
        AddFeature(menu, HookFeature.Launch, "Ouvrir HandsUp avec Claude Code",
            "HandsUp s'ouvrira quand une conversation Claude Code commence, ou quand vous y envoyez un message.");
        menu.Items.Add(new Separator());
        menu.Add("Quitter HandsUp", Shutdown);
        return menu;
    }

    void AddFeature(ContextMenu menu, HookFeature feature, string title, string explanation)
    {
        var installed = settings.IsInstalled(feature);
        menu.Add(title + (installed ? "" : "…"), () =>
        {
            if (!installed && MessageBox.Show(
                    $"{explanation}\n\nCette option s'ajoute aux réglages de Claude Code, pour tous vos projets :\n{Places.ClaudeSettings}\n\n" +
                    "Ce fichier sera d'abord copié à côté. Vous pourrez retirer l'option par le même menu.\n\nActiver ?",
                    title, MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            try
            {
                var backup = settings.Set(feature, !installed);
                MessageBox.Show((installed ? "Option retirée." : "Option activée. Elle vaut pour les conversations ouvertes à partir de maintenant.")
                    + (backup == null ? "" : $"\n\nAnciens réglages gardés dans :\n{backup}"), title, MessageBoxButton.OK, MessageBoxImage.Information);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Text.Json.JsonException or InvalidOperationException or ArgumentException)
            {
                MessageBox.Show($"Les réglages de Claude Code n'ont pas été modifiés.\n\n{error.Message}", title, MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        }, installed);
    }
}
