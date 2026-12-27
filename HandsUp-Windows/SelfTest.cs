using System.IO;
using System.Text;
using System.Text.Json.Nodes;

namespace HandsUp;

/// `HandsUp.exe --self-test` : vérifie la lecture des sessions, les demandes et la modification des
/// réglages, sur des fichiers fictifs dans un dossier temporaire. Ne lit ni n'écrit rien de réel.
static class SelfTest
{
    static readonly StringBuilder report = new();
    static int failures;

    static void Check(bool passed, string what)
    {
        if (!passed) failures++;
        report.AppendLine((passed ? "  ok     " : "  ÉCHEC  ") + what);
    }

    static void Section(string name, Action test)
    {
        report.AppendLine(name);
        try { test(); }
        catch (Exception error) { Check(false, error.ToString()); }
    }

    public static int Run()
    {
        var folder = Directory.CreateTempSubdirectory("handsup-test-").FullName;
        try
        {
            Section("Sessions", () => Sessions(Path.Combine(folder, "sessions")));
            Section("Tâches de fond", () => Background(Path.Combine(folder, "tasks")));
            Section("Agents et préférences", () => Agents(folder));
            Section("Nouvelles", Novelties);
            Section("Pause et sommeil", () => Silence(Path.Combine(folder, "silence.json")));
            Section("Absence et récapitulatif", Absences);
            Section("Ordre et raccourci", Order);
            Section("Demandes", Requests);
            Section("Canal des demandes", () => Channel().GetAwaiter().GetResult());
            Section("Réglages de Claude Code", () => Settings(Path.Combine(folder, "settings")));
            Section("Jauge", Usage);
            Section("Branche git", () => Branch(Path.Combine(folder, "git")));
            Section("Personnages", Creatures);
        }
        finally { Directory.Delete(folder, true); }
        report.AppendLine(failures == 0 ? "Tout est bon." : $"{failures} échec(s).");
        Native.AttachConsole(-1);
        using var output = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false));
        output.Write(report);
        return failures == 0 ? 0 : 1;
    }

    const string Host = "local_00000000-0000-0000-0000-000000000001";

    static void Sessions(string folder)
    {
        Directory.CreateDirectory(folder);
        var pid = Environment.ProcessId;
        var started = Native.ProcessStarted(pid)!.Value;
        void Write(string file, string json) => File.WriteAllText(Path.Combine(folder, file), json);
        string Session(string id, string host, string more, long? start = null, int? process = null) =>
            $$"""{"pid":{{process ?? pid}},"sessionId":"{{id}}","hostSessionId":"{{host}}","cwd":"C:\\Projet","kind":"interactive","procStart":"{{start ?? started}}","startedAt":1000000,"statusUpdatedAt":2000000,{{more}}}""";
        Write("1.json", Session("s1", Host, """ "name":"Écrire l'été","status":"busy","inconnu":[1] """));
        Write("2.json", Session("s2", "h2", """ "status":"waiting","waitingFor":"permission prompt" """));
        Write("3.json", Session("s3", "h3", """ "status":"waiting","waitingFor":"input needed" """));
        Write("4.json", Session("s4", "h4", """ "status":"idle","promptedAt":5 """));
        Write("5.json", Session("s5", "h5", """ "status":"idle" """));
        Write("6.json", Session("s6", "h6", """ "status":"nouveau" """));
        Write("reutilise.json", Session("x1", "x1", """ "status":"busy" """, start: started + 1));
        Write("termine.json", Session("x2", "x2", """ "status":"busy" """, process: int.MaxValue - 3));
        Write("autre.json", Session("x3", "x3", """ "status":"busy" """).Replace("interactive", "background"));
        Write("sonde.json", Session("x4", "x4", """ "status":"busy" """).Replace(@"C:\\Projet", @"C:\\sonde"));
        Write("casse.json", "{ \"pid\": 12");
        Write("vide.json", "");
        Write("1.key", "ne doit pas être lu");

        var reader = new SessionReader(folder, new BackgroundTasks(Path.Combine(folder, "aucune")), @"C:\sonde");
        var agents = reader.Read();
        Agent? Of(string session) => agents.FirstOrDefault(agent => agent.SessionId == session);
        Check(agents.Count == 6, $"les processus finis ou réutilisés, la sonde et les fichiers illisibles sont écartés ({agents.Count} agents)");
        Check(Of("s1") is { State: AgentStatus.Working, Title: "Écrire l'été", Folder: @"C:\Projet", Since: 2000, Key: Host }, "busy = travaille, avec titre, dossier et date");
        Check(Of("s2")?.State == AgentStatus.NeedsApproval, "permission prompt = attend votre accord");
        Check(Of("s3")?.State == AgentStatus.Asking, "autre attente = pose une question");
        Check(Of("s4")?.State == AgentStatus.Done && Of("s5")?.State == AgentStatus.Idle, "idle = terminé, ou prêt si rien n'a été demandé");
        Check(Of("s6")?.State == AgentStatus.Unknown, "état nouveau = inconnu");
        Check(Of("s2")?.Title == "Projet", "sans titre, le nom du dossier");
        Check(Of("s1")?.Link == "claude://claude.ai/epitaxy/" + Host, "lien de la conversation");
        Check(Of("s2")?.Link == null && (Of("s1")! with { HostId = Host + "/../x" }).Link == null, "identifiant d'une autre forme = aucun lien");
        Write("1.json", "{ \"pid\"");
        Check(reader.Read().Count == 6, "un fichier en cours d'écriture garde sa dernière valeur");
        File.Delete(Path.Combine(folder, "1.json"));
        Check(reader.Read().Count == 5, "une conversation fermée disparaît");
        Check(new SessionReader(Path.Combine(folder, "absent"), new BackgroundTasks(folder), "").Read().Count == 0, "dossier absent = aucune conversation");
    }

    static void Background(string folder)
    {
        var tasks = new BackgroundTasks(folder);
        void Record(string json) => tasks.Record(Encoding.UTF8.GetBytes(json));
        Record("""{"hook_event_name":"Stop","session_id":"abc","background_tasks":[{"type":"subagent"},{"type":"shell"},{"type":"shell"}]}""");
        Check(tasks.Report("abc", 0) is { Count: 3, Agents: 1 }, "Stop note le nombre de tâches et d'agents");
        Check(tasks.Report("abc", DateTimeOffset.Now.AddMinutes(1).ToUnixTimeMilliseconds()) == null, "un relevé d'un tour précédent est ignoré");
        var file = Path.Combine(folder, "abc.txt");
        File.SetLastWriteTimeUtc(file, DateTime.UtcNow - BackgroundTasks.Lifetime + TimeSpan.FromMinutes(1));
        Check(tasks.Report("abc", 0) != null, "un relevé de 29 minutes compte encore");
        File.SetLastWriteTimeUtc(file, DateTime.UtcNow - BackgroundTasks.Lifetime);
        Check(tasks.Report("abc", 0) == null, "un relevé de 30 minutes est oublié");
        Record("""{"hook_event_name":"UserPromptSubmit","session_id":"abc"}""");
        Check(tasks.Report("abc", 0) == null, "un nouveau message efface le relevé");
        Record("""{"hook_event_name":"Stop","session_id":"..\\..\\x","background_tasks":[{"type":"shell"}]}""");
        Check(Directory.GetFiles(folder).Length == 0, "un identifiant qui sort du dossier est refusé");
    }

    static Agent Fake(string key, AgentStatus state, double since = 0, int background = 0, int agents = 0) =>
        new(key, key, null, "Titre", @"C:\p", state, since, 1, background, agents);

    static void Agents(string folder)
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(100_000);
        Check(Fake("a", AgentStatus.Working, 100_000 - 30).Duration(now) == null, "rien sous une minute");
        Check(Fake("a", AgentStatus.Working, 100_000 - 250).StatusLine(now) == "Travaille · 4 min", "minutes");
        Check(Fake("a", AgentStatus.Done, 100_000 - 7500).StatusLine(now) == "Terminé · 2 h 05", "heures");
        Check(Fake("a", AgentStatus.Done, 0, 3, 1).Label == "A répondu · 1 agent · 2 tâches", "tâches encore en cours");
        List<Agent> late = [Fake("a", AgentStatus.Asking, 100_000 - 299), Fake("b", AgentStatus.Asking, 100_000 - 601), Fake("c", AgentStatus.Done, 5)];
        Check(App.Reminders(late, now).SequenceEqual(["b 99399 2"]), "rappel toutes les cinq minutes, seulement si on vous attend");

        var path = Path.Combine(folder, "preferences.json");
        var preferences = Preferences.Load(path);
        List<Agent> agents = [Fake("a", AgentStatus.Done), Fake("b", AgentStatus.Working)];
        var group = AgentGroup.From(agents).Single();
        preferences.Assign([group]);
        Check(preferences.ColorOf(agents[0]) != preferences.ColorOf(agents[1]), "deux couleurs dans un projet");
        preferences.Rename(agents[0], "  Nouveau ");
        preferences.FoldFinished(agents);
        preferences.ToggleFold(group);
        preferences = Preferences.Load(path);
        Check(preferences.Title(agents[0]) == "Nouveau", "le titre choisi est gardé");
        Check(preferences.IsFolded(agents[0]) && !preferences.IsFolded(agents[1]) && preferences.IsHidden(agents[1]), "les plis sont gardés");
        preferences.UnfoldChanged([Fake("a", AgentStatus.Working), Fake("b", AgentStatus.Working)]);
        Check(!preferences.IsFolded(agents[0]) && !preferences.IsHidden(agents[0]) && preferences.IsHidden(agents[1]), "un agent se déplie quand son état change");
        preferences.Rename(agents[0], " ");
        Check(preferences.Title(agents[0]) == "Titre", "un titre vide rend le titre d'origine");

        File.WriteAllText(path, """{"Titles":{"a":"Ancien"},"Colors":{"a":3},"Creatures":{"C:\\p":"Jelly"},"Paused":true,"SleepAllowed":true,"Silent":true,"Position":[1,2,3,4]}""");
        preferences = Preferences.Load(path);
        Check(preferences.IsPaused && preferences.PausedUntil == null && preferences.SleepAllowed && preferences.Title(agents[0]) == "Ancien" && preferences.ColorOf(agents[0]) == 3
            && preferences.CreatureOf(@"C:\p").Id == "Jelly" && preferences.Position is [1, 2, 3, 4], "d'anciennes préférences sont relues sans perte");
    }

    static void Novelties()
    {
        Agent A(AgentStatus state, double since, int background = 0) => Fake("a", state, since, background);
        Agent B(AgentStatus state, double since, int background = 0) => Fake("b", state, since, background);
        const AgentStatus working = AgentStatus.Working, done = AgentStatus.Done, asking = AgentStatus.Asking;
        // Déroule des listes successives et rend la dernière nouvelle.
        News Play(params List<Agent>[] lists) => lists.Aggregate((News?)null, News.After)!;

        Check(!Play([A(done, 1), B(asking, 2)]).Any, "rien n'est nouveau au lancement");
        Check(Play([A(working, 1)], [A(done, 2)]) is { Any: true, Finished.Count: 1, Waiting.Count: 0 }, "a terminé");
        Check(Play([A(working, 1)], [A(asking, 2)]) is { Any: true, Finished.Count: 0, Waiting.Count: 1 }, "vous attend");
        Check(Play([A(asking, 1)], [A(asking, 5)]).Waiting.Count == 1, "une deuxième question du même agent est une nouvelle");
        Check(!Play([A(working, 1)], [A(done, 2)], [A(done, 2)]).Any, "la même nouvelle ne compte pas deux fois");
        Check(Play([A(working, 1)], [A(done, 2, 1)]) is { Any: true, Finished.Count: 0, Replied.Count: 1, AllDone: false }, "« a répondu » n'est pas « a terminé »");
        Check(Play([A(asking, 2)], [A(done, 2)]).Finished.Count == 1, "terminé dans la seconde de sa question");

        Check(Play([A(working, 1), B(working, 1)], [A(done, 2), B(working, 1)]) is { AllDone: false }, "pas de fête tant que l'un travaille");
        Check(Play([A(working, 1), B(working, 1)], [A(done, 2), B(working, 1)], [A(done, 2), B(done, 3)]).AllDone, "fête quand le dernier termine");
        Check(Play([A(working, 1), B(working, 1)], [A(done, 2), B(done, 2)]).AllDone, "fête quand ils terminent ensemble");
        Check(!Play([A(working, 1), B(working, 1)], [A(done, 2), B(done, 2)], [A(done, 2), B(done, 2)]).AllDone, "une seule fête");
        Check(!Play([A(done, 1), B(working, 1)], [A(done, 1), B(done, 2)]).AllDone, "pas de fête pour un seul agent qui répond");
        Check(!Play([A(working, 1), B(working, 1)], [A(done, 2), B(done, 3)], [A(done, 2), B(working, 4)], [A(done, 2), B(done, 5)]).AllDone, "ni pour la réponse suivante");
        Check(!Play([A(working, 1), B(working, 1), Fake("c", working)], [A(done, 2), B(done, 2), Fake("c", working)], [A(done, 2), B(done, 2)]).AllDone, "fermer une conversation ne la déclenche pas");
        Check(!Play([A(working, 1), B(working, 1)], [A(done, 2, 1), B(done, 2)]).AllDone && !Play([A(working, 1), B(working, 1)], [A(done, 2), B(asking, 2)]).AllDone
            && !Play([A(working, 1), B(working, 1), Fake("c", AgentStatus.Unknown)], [A(done, 2), B(done, 2), Fake("c", AgentStatus.Unknown)]).AllDone, "ni avec une tâche de fond, une question ou un état inconnu");

        Check(Play([A(working, 1), B(working, 1)], [B(working, 1)], [B(working, 1), A(done, 2)], [A(done, 2), B(done, 3)]) is { AllDone: false }, "ni pour un agent qui sort de son sommeil");

        // Une pause : les listes reçues pendant, puis celle de la reprise.
        News Pause(List<Agent> before, List<Agent>[] during, List<Agent> after) => News.After(during.Aggregate(Play(before), News.Held), after);
        Check(News.Held(Play([A(working, 1), B(working, 1)]), [A(done, 2), B(asking, 3)]) is { Any: false, AllDone: false }, "pendant une pause, rien n'est annoncé");
        Check(Pause([A(working, 1), B(working, 1)], [[A(done, 2), B(working, 1)], [A(done, 2), B(asking, 3)]], [A(done, 2), B(asking, 3)]) is { Finished.Count: 1, Waiting.Count: 1, AllDone: false }, "à la fin, tout ce qui est arrivé est montré");
        Check(!Pause([A(working, 1), B(working, 1)], [[A(done, 2), B(done, 3)]], [A(done, 2), B(done, 3)]).AllDone, "sans fête en retard");
        Check(!Pause([A(done, 1), B(working, 1)], [[A(done, 1), B(asking, 2)], [A(done, 1), B(working, 3)]], [A(done, 1), B(working, 3)]).Any, "ni ce qui était déjà vu ou a eu sa réponse");
        Check(!News.After(News.Held(null, [A(done, 1)]), [A(done, 1)]).Any, "HandsUp ouvert pendant une pause : ce qui était là n'est pas une nouvelle");
        Check(Play([A(asking, 1)], [], [A(asking, 1)]).Waiting.Count == 1, "au réveil, un agent qui attend toujours est une nouvelle");
    }

    static void Silence(string path)
    {
        var now = new DateTimeOffset(new DateTime(2026, 12, 24, 10, 0, 0));
        Agent agent = Fake("a", AgentStatus.Asking, 1), other = Fake("b", AgentStatus.Asking, 2);
        var preferences = Preferences.Load(path);
        preferences.Pause(now.AddMinutes(30));
        preferences.Snooze(agent, now.AddMinutes(10));
        preferences = Preferences.Load(path);
        Check(preferences.IsPaused && preferences.PausedUntil == now.AddMinutes(30) && preferences.SnoozeEnd(agent) == now.AddMinutes(10) && preferences.SnoozeEnd(other) == null, "pause et sommeil survivent à un redémarrage");
        Check(!preferences.Expire(now.AddMinutes(9)) && preferences.Expire(now.AddMinutes(10)) && preferences.SnoozeEnd(agent) == null && preferences.IsPaused, "un agent se réveille à l'heure");
        Check(preferences.Expire(now.AddMinutes(30)) && !preferences.IsPaused && !Preferences.Load(path).IsPaused && !preferences.Expire(now.AddDays(1)), "la pause finit à l'heure, une seule fois");
        preferences.Pause(null);
        Check(!preferences.Expire(now.AddYears(1)) && preferences.IsPaused && Preferences.Load(path).IsPaused, "sans heure de fin, elle dure jusqu'à la reprise");
        preferences.Pause(now.AddHours(1));
        preferences.Resume();
        Check(!preferences.IsPaused, "reprendre met fin à toute pause");
        preferences.Snooze(agent.Folder, now.AddHours(1));
        preferences.Snooze(agent, now.AddHours(2));
        Check(preferences.SnoozeEnd(other) == now.AddHours(1) && preferences.SnoozeEnd(agent) == now.AddHours(2), "un projet endort tous ses agents, la fin la plus tardive compte");
        Check(preferences.ProjectSnoozeEnd(agent.Folder?.ToUpperInvariant()) == now.AddHours(1), "le même dossier en majuscules dort aussi");
        preferences.Snooze(agent, null);
        Check(preferences.SnoozeEnd(agent) == now.AddHours(1), "réveiller l'agent ne réveille pas le projet");
        preferences.Snooze(agent.Folder, null);
        Check(preferences.SnoozeEnd(agent) == null, "réveiller le projet");

        List<Agent> asleep = [agent with { IsSnoozed = true, HostId = Host }, other];
        Check(App.Reminders(asleep, now).All(late => late.StartsWith("b ")) && AgentGroup.LongestWaiting(asleep) == null
            && AgentGroup.Arrange(AgentGroup.From(asleep))[0].Agents[0].Key == "b", "un agent en sommeil n'est ni rappelé, ni ouvert par le raccourci, ni mis en haut");

        DateTime At(int day, int hour, int minute = 0) => new(2026, 12, day, hour, minute, 0);
        Check(Quiet.NextNine(At(24, 23, 30)) == At(25, 9) && Quiet.NextNine(At(24, 1, 41)) == At(24, 9) && Quiet.NextNine(At(24, 9)) == At(25, 9), "9 h : ce matin ou demain");
        foreach (var (text, hour, minute) in new[] { ("14h30", 14, 30), ("14:30", 14, 30), ("14.30", 14, 30), ("1430", 14, 30), ("14H30min", 14, 30), (" 14 h 5 ", 14, 5), ("14", 14, 0), ("14h", 14, 0), ("930", 9, 30), ("0h", 0, 0) })
            Check(Quiet.NextTime(text, At(23, 23, 59)) == At(24, hour, minute), $"« {text} » est une heure");
        Check(new[] { "", " ", "24", "24:00", "14:60", "14h61", "abc", "9am", "1:2:3", ":30", "12345", "-5", "١٤" }.All(text => Quiet.NextTime(text, At(24, 10)) == null), "le reste n'en est pas une");
        Check(Quiet.NextTime("14h30", At(24, 10)) == At(24, 14, 30) && Quiet.NextTime("14h30", At(24, 16)) == At(25, 14, 30) && Quiet.NextTime("14h30", At(24, 14, 30)) == At(25, 14, 30), "aujourd'hui si elle est à venir, sinon demain");
        Check(Quiet.Left(At(24, 10, 24), At(24, 10)) == "24 min" && Quiet.Left(At(24, 11, 5), At(24, 10)) == "1 h 05" && Quiet.Left(At(24, 10), At(24, 10)) == "1 min" && Quiet.Left(At(24, 11), At(24, 10).AddSeconds(1)) == "1 h 00", "temps restant");
        Check(Quiet.Describe(At(24, 14, 30), At(24, 10)) == "14:30" && Quiet.Describe(At(25, 9), At(24, 10)) == "demain à 09:00" && Quiet.Describe(At(26, 9), At(24, 10)) == "26/12 à 09:00", "heure de fin en toutes lettres");
    }

    static void Absences()
    {
        var start = DateTimeOffset.FromUnixTimeSeconds(100_000);
        // Chaque geste : le compteur de Windows, la session verrouillée ou non, l'heure en secondes. Rend le dernier résultat.
        DateTimeOffset? Play(params (uint Input, bool Locked, double At)[] steps)
        {
            var absence = new Absence();
            DateTimeOffset? last = null;
            foreach (var (input, locked, at) in steps) last = absence.Ended(input, locked, start.AddSeconds(at));
            return last;
        }
        Check(Play((7, false, 0)) == null && Play((7, false, 0), (8, false, 299)) == null, "ni au lancement, ni avant cinq minutes");
        Check(Play((7, false, 0), (7, false, 400)) == null, "rien tant que personne n'a bougé");
        Check(Play((7, false, 0), (8, false, 10), (8, false, 320), (9, false, 321)) == start.AddSeconds(10), "le premier geste donne le début de l'absence");
        Check(Play((7, false, 0), (9, false, 321), (10, false, 322)) == null, "une seule fois");
        Check(Play((uint.MaxValue - 5, false, 0), (3, false, 320)) == start && Play((uint.MaxValue - 5, false, 0), (3, false, 1)) == null, "le compteur de Windows peut repartir de zéro");
        Check(Play((7, false, 0), (3_600_000, false, 3600)) == start, "retour de veille, sans aucun relevé entre-temps");
        Check(Play((7, false, 0), (8, true, 20), (8, true, 30)) == null && Play((7, false, 0), (8, true, 20), (8, false, 40)) == start, "session verrouillée, puis rouverte");

        var left = start;
        string? Text(params List<Agent> agents) => Recap.Of(agents, left)?.Text(agents);
        Agent Done(string key, double at, int background = 0) => Fake(key, AgentStatus.Done, 100_000 + at, background);
        Agent Asking(string key, double at) => Fake(key, AgentStatus.Asking, 100_000 + at);
        Check(Text(Done("a", 5), Done("b", 6), Done("c", 7), Asking("d", 8)) == "3 ont terminé, 1 vous attend", "terminés et en attente");
        Check(Text(Done("a", 5)) == "1 a terminé" && Text(Asking("a", 5), Asking("b", -50)) == "2 vous attendent", "singulier et pluriel");
        Check(Text() == null && Text(Done("a", -5), Asking("b", -5), Done("c", 5, 1), Fake("d", AgentStatus.Working, 100_005)) == null, "rien de nouveau pendant l'absence : pas de bandeau");
        var recap = Recap.Of([Asking("a", 5), Asking("b", 6)], left)!;
        Check(recap.Text([Asking("a", 5), Fake("b", AgentStatus.Working)]) == "1 vous attend" && recap.Text([Asking("a", 9)]) == null, "une réponse donnée ne compte plus");
    }

    static void Order()
    {
        Agent In(string folder, string key, AgentStatus state, double since = 0) => Fake(key, state, since) with { Folder = folder };
        string Keys(List<AgentGroup> groups) => string.Join(' ', groups.SelectMany(group => group.Agents).Select(agent => agent.Key));
        List<Agent> agents = [In("x", "a", AgentStatus.Working), In("x", "b", AgentStatus.Done, 5), In("y", "c", AgentStatus.Asking, 30), In("y", "d", AgentStatus.Working), In("y", "e", AgentStatus.NeedsApproval, 20), In("z", "f", AgentStatus.Asking, 10)];
        var stable = AgentGroup.From(agents);
        Check(Keys(stable) == "a b c d e f", "l'ordre fixe ne dépend pas des états");
        var sorted = AgentGroup.Arrange(stable);
        Check(Keys(sorted) == "f e c d a b", "les plus anciennes attentes en haut, projets compris ; le reste sans changement");
        Check(Keys(AgentGroup.Arrange(AgentGroup.From([.. agents.Select(agent => agent with { State = AgentStatus.Working })]))) == "a b c d e f", "sans urgence, l'ordre fixe revient");
        List<Agent> changed = [In("x", "0", AgentStatus.Asking, 1), In("w", "g", AgentStatus.Asking, 2), .. agents.Select(agent => agent.Key == "a" ? agent with { State = AgentStatus.Asking, Since = 1 } : agent).Where(agent => agent.Key != "c")];
        Check(Keys(AgentGroup.Arrange(AgentGroup.From(changed), sorted)) == "f e d a b 0 g", "sous la souris, rien ne change de place et les nouveaux vont à la fin");
        Check(Keys(AgentGroup.Arrange(AgentGroup.From([In("x", "a", AgentStatus.Asking, 0), In("x", "b", AgentStatus.Asking, 9)]))) == "b a", "une attente sans date passe après les autres");

        Agent Linked(string number, AgentStatus state, double since) => Fake(number, state, since) with { HostId = Host[..^1] + number };
        Check(AgentGroup.LongestWaiting([Linked("1", AgentStatus.Asking, 30), Linked("2", AgentStatus.NeedsApproval, 20), Fake("3", AgentStatus.Asking, 10), Linked("4", AgentStatus.Done, 1)])?.Key == "2", "le raccourci ouvre la plus ancienne attente qui a un lien");
        Check(AgentGroup.LongestWaiting([Linked("1", AgentStatus.Done, 30), Fake("3", AgentStatus.Asking, 10)]) == null, "sinon, aucune");
    }

    static byte[] Input(string tool, string fields, string more = "") =>
        Encoding.UTF8.GetBytes($$"""{"session_id":"s1","hook_event_name":"PermissionRequest","tool_name":"{{tool}}","tool_input":{{fields}}{{more}}}""");

    static readonly byte[] Command = Input("Bash", """{"description":"Liste","command":"dir"}""");
    static readonly byte[] Asked = Input("AskUserQuestion",
        """{"questions":[{"question":"Quoi ?","options":[{"label":"Un","description":"x"},{"label":"Deux"}],"multiSelect":true},{"question":"Où ?","options":[{"label":"Ici"}]}]}""");

    static JsonNode? Decision(string? output) => output == null ? null : JsonNode.Parse(output)!["hookSpecificOutput"]!["decision"];

    static void Requests()
    {
        Check(ApprovalHook.Request(Command) is { SessionId: "s1", Tool: "Bash", Text: "dir\ndescription: Liste" }, "tout est montré, la commande d'abord");
        Check(ApprovalHook.Request(Input("ExitPlanMode", """{"plan":"x"}""")) == null, "un plan reste dans Claude");
        Check(ApprovalHook.Request(Input("Bash", """{"command":"dir"}""", ""","agent_id":"a" """)) == null, "la demande d'un sous-agent reste dans Claude");
        Check(ApprovalHook.Request(Input("Write", $$"""{"content":"{{new string('a', 40_000)}}"}""")) == null, "une demande trop longue reste dans Claude");
        Check(ApprovalHook.Visible("a\u202Eb\u200Bc\r\nd\te") == "a\\u{202e}b\\u{200b}c\nd    e", "les caractères cachés sont écrits en toutes lettres");
        Check(ApprovalHook.Request(Asked) is { Questions: [{ MultiSelect: true, Options.Count: 2 }, { MultiSelect: false }] }, "questions et choix");
        Check(ApprovalHook.Request(Input("AskUserQuestion", """{"questions":[{"question":"Quoi ?","options":[{"label":"Un"}]},{"question":"Où ?"}]}""")) == null, "une question illisible les laisse toutes dans Claude");

        Check((string?)Decision(ApprovalHook.Output(new ApprovalDecision(true), Command))?["behavior"] == "allow", "autoriser");
        Check((string?)Decision(ApprovalHook.Output(new ApprovalDecision(false), Command))?["behavior"] == "deny", "refuser");
        Check(ApprovalHook.Output(new ApprovalDecision(true), Asked) == null, "un simple accord ne répond pas à une question");
        Check(ApprovalHook.Output(new ApprovalDecision(true, [[0]]), Command) == null, "un choix ne répond pas à une demande d'accord");
        var input = Decision(ApprovalHook.Output(new ApprovalDecision(true, [[0, 1], [0]]), Asked))?["updatedInput"];
        Check((string?)input?["answers"]?["Quoi ?"] == "Un, Deux" && (string?)input["answers"]!["Où ?"] == "Ici" && input["questions"]!.AsArray().Count == 2, "réponses, avec l'entrée d'origine");
        Check(ApprovalHook.Output(new ApprovalDecision(true, [[0], [4]]), Asked) == null && ApprovalHook.Output(new ApprovalDecision(true, [[0], []]), Asked) == null, "un choix absent est refusé");

        var approvals = new Approvals("");
        var now = DateTimeOffset.Now;
        approvals.Pending.Add(new PendingApproval(new ApprovalRequest("a", "Bash", "x"), null, now));
        Check(!approvals.Update([Fake("a", AgentStatus.Working)], now.AddSeconds(1)), "la demande attend que l'agent soit vu en attente");
        Check(!approvals.Update([Fake("a", AgentStatus.NeedsApproval)], now.AddSeconds(60)), "elle reste tant que l'agent attend");
        Check(approvals.Update([Fake("a", AgentStatus.Working)], now.AddSeconds(61)) && approvals.Pending.Count == 0, "elle part quand la réponse a été donnée ailleurs");
    }

    static async Task Channel()
    {
        var name = "HandsUp-test-" + Guid.NewGuid();
        var program = Environment.ProcessPath!;
        using var stop = new CancellationTokenSource();
        var approvals = new Approvals(name);
        var received = new SemaphoreSlim(0);
        approvals.Changed = () => received.Release();
        Task<string?> Ask(byte[] input, string from) => Task.Run(() => ApprovalHook.Answer(input, name, from));
        async Task<PendingApproval> Next()
        {
            while (approvals.Pending.Count == 0) if (!await received.WaitAsync(5000)) throw new TimeoutException("aucune demande reçue");
            return approvals.Pending[0];
        }

        string? closed = "x";
        try { closed = await Ask(Command, program); } catch (TimeoutException) { closed = null; }
        Check(closed == null, "HandsUp fermé : aucune réponse, sans attendre");

        _ = Task.Run(() => approvals.Listen(stop.Token));
        var answer = Ask(Command, program);
        approvals.Answer(await Next(), new ApprovalDecision(true));
        Check((string?)Decision(await answer.WaitAsync(TimeSpan.FromSeconds(5)))?["behavior"] == "allow", "l'accord fait l'aller-retour");

        answer = Ask(Asked, program);
        approvals.Answer(await Next(), new ApprovalDecision(true, [[1], [0]]));
        Check((string?)Decision(await answer.WaitAsync(TimeSpan.FromSeconds(5)))?["updatedInput"]?["answers"]?["Quoi ?"] == "Deux", "une réponse fait l'aller-retour");

        answer = Ask(Command, program);
        await Next();
        approvals.Update([], DateTimeOffset.Now.AddSeconds(10));
        Check(await answer.WaitAsync(TimeSpan.FromSeconds(5)) == null, "une demande retirée libère le hook sans réponse");

        Check(await Ask(Command, @"C:\autre\HandsUp.exe").WaitAsync(TimeSpan.FromSeconds(5)) == null, "la réponse d'un autre programme ne compte pas");
        stop.Cancel();
    }

    static void Settings(string folder)
    {
        Directory.CreateDirectory(folder);
        var path = Path.Combine(folder, "settings.json");
        const string program = @"C:\Mon dossier\HandsUp.exe";
        const string original = """
            {
              "model": "opus",
              "accent": "é <b>",
              "hooks": {
                "Stop": [ { "matcher": "x", "hooks": [ { "type": "command", "command": "autre.exe" } ] } ],
                "UserPromptSubmit": []
              },
              "fin": 1
            }
            """;
        File.WriteAllText(path, original);
        var settings = new ClaudeSettings(path, program);
        JsonNode Now() => JsonNode.Parse(File.ReadAllText(path))!;

        Check(!settings.IsInstalled(HookFeature.Background), "rien d'installé au départ");
        var backup = settings.Set(HookFeature.Background, true);
        Check(backup != null && File.ReadAllText(backup) == original, "l'ancien fichier est copié à l'identique");
        Check(settings.IsInstalled(HookFeature.Background) && !settings.IsInstalled(HookFeature.Launch), "une option à la fois");
        Check(Now()["hooks"]!["Stop"]!.AsArray().Count == 2 && (string?)Now()["model"] == "opus" && File.ReadAllText(path).Contains("é <b>"), "le reste est gardé");
        Check((string?)Now()["hooks"]!["Stop"]![1]!["hooks"]![0]!["args"]![1] == "stop", "forme du hook");
        Check(settings.Set(HookFeature.Background, true) == null, "installer deux fois ne change rien");
        settings.Set(HookFeature.Launch, true);
        settings.Set(HookFeature.Approve, true);
        var moved = new ClaudeSettings(path, @"D:\ailleurs\HandsUp.exe");
        Check(!moved.IsInstalled(HookFeature.Approve), "un HandsUp déplacé se voit comme non installé");
        moved.Set(HookFeature.Approve, true);
        Check(Now()["hooks"]!["PermissionRequest"]!.AsArray().Count == 1, "réinstaller remplace l'ancien emplacement");
        foreach (var feature in new[] { HookFeature.Background, HookFeature.Launch, HookFeature.Approve }) settings.Set(feature, false);
        var expected = JsonNode.Parse(original)!;
        expected["hooks"]!.AsObject().Remove("UserPromptSubmit"); // liste vide, sans effet
        Check(JsonNode.DeepEquals(Now(), expected), "tout retirer rend les réglages d'origine");

        File.WriteAllText(path, "{ // commentaire\n}");
        var refused = false;
        try { settings.Set(HookFeature.Approve, true); } catch (System.Text.Json.JsonException) { refused = true; }
        Check(refused && File.ReadAllText(path) == "{ // commentaire\n}", "un fichier illisible n'est pas touché");
        File.Delete(path);
        settings.Set(HookFeature.Approve, true);
        Check(settings.IsInstalled(HookFeature.Approve), "sans fichier de réglages, il est créé");
    }

    static void Usage()
    {
        var limits = UsageProbe.Parse("""
            You are currently using your subscription
            Current session: 21% used · 1h 43m of 5h · resets Dec 24 at 4:30am (Europe/Paris)
            Current week (all models): 4% used · day 7 of 7 · resets Dec 24 at 4pm (Europe/Paris)
            Current week (Opus): 130% used
            """.Replace("\n", "\r\n"));
        Check(limits.SequenceEqual([new("Session", 21, "24 déc. à 04:30"), new("Semaine (tous les modèles)", 4, "24 déc. à 16:00"), new("Semaine (Opus)", 100, null)]), "lignes de /usage");
        Check(UsageProbe.Parse("Not logged in · Please run /login").Count == 0, "sans connexion, pas de jauge");
    }

    static void Branch(string folder)
    {
        var inside = Directory.CreateDirectory(Path.Combine(folder, "a", "b")).FullName;
        Directory.CreateDirectory(Path.Combine(folder, ".git", "worktrees", "w"));
        File.WriteAllText(Path.Combine(folder, ".git", "HEAD"), "ref: refs/heads/essai/un\n");
        Check(Git.Branch(inside) == "essai/un", "branche, depuis un sous-dossier");
        File.WriteAllText(Path.Combine(folder, "a", ".git"), "gitdir: ../.git/worktrees/w\n");
        File.WriteAllText(Path.Combine(folder, ".git", "worktrees", "w", "HEAD"), "0123456789abcdef\n");
        Check(Git.Branch(inside) == "0123456", "worktree détaché");
    }

    static void Creatures()
    {
        var statuses = Enum.GetValues<AgentStatus>();
        Check(Creature.All.All(creature => statuses.All(status => creature.Pixels(status) is { Length: 14 } rows
            && rows.All(row => row.Length == 14 && row.All(".#LRY".Contains)) && rows[5..10].All(row => row[3..11] == "########"))), "chaque personnage tient dans la grille");

        // Une image est bonne si rien n'en sort, saut compris, et si le visage est toujours sur le corps.
        static bool Fits(Creature creature, Frame frame)
        {
            var (grounded, drawn) = ((frame with { Airborne = false }).Layers(creature), frame.Layers(creature));
            return grounded[0] is { Length: 14 } body && body.All(row => row.Length == 14 && row.All(".#LRY".Contains))
                && (!frame.Airborne || grounded.All(layer => layer[0].All(cell => cell == '.')))
                && drawn.All(layer => layer.Length <= 14)
                && grounded[1..].All(layer => layer.Length <= 14 && layer.Index().All(row => (row.Item.Length is 0 or 14) && row.Item.All(".#oRM".Contains)
                    && row.Item.Index().All(cell => cell.Item switch { 'o' or 'R' => body[row.Index][cell.Index] == '#', '#' or 'M' => body[row.Index][cell.Index] == '.', _ => true })));
        }
        (AgentStatus Status, int Steps)[] animations = [(AgentStatus.Working, Animation.LoopSteps), (AgentStatus.NeedsApproval, Animation.LoopSteps),
            (AgentStatus.Asking, Animation.LoopSteps), (AgentStatus.Done, Animation.JoySteps)];
        foreach (var (status, steps) in animations)
            Check(Creature.All.All(creature => Enumerable.Range(0, steps).All(step => Fits(creature, Animation.Of(status, step)))), $"animation {status} : {steps} images entières pour chaque personnage");

        var now = DateTimeOffset.FromUnixTimeSeconds(2_000_000_000);
        int? Joy(double since, double later = 0) => Animation.Step(AgentStatus.Done, false, since, now.AddSeconds(later));
        Check(Joy(2_000_000_000) == 0 && Joy(2_000_000_000, 1) == 4 && Joy(2_000_000_000, 2.74) == 10, "le saut de joie suit l'heure");
        Check(Joy(2_000_000_000, 2.75) == null && Joy(1_999_990_000) == null && Joy(0) == null, "saut fini, ancien ou sans date : dessin fixe");
        Check(Joy(2_000_000_001) == 0 && Joy(2_000_000_060) == null, "date un peu en avance : le saut commence ; loin dans le futur : dessin fixe");
        Check(new[] { AgentStatus.Working, AgentStatus.NeedsApproval, AgentStatus.Asking }.All(status => new double[] { 0, 1, 2_000_000_060 }.All(since =>
            Animation.Step(status, false, since, now.AddMilliseconds(1250)) == 5 && Animation.Step(status, false, since, now.AddSeconds(4)) == 0)), "les boucles ne dépendent que de l'heure");
        Check(Animation.Step(AgentStatus.Done, true, 2_000_000_000, now) == null && Animation.Step(AgentStatus.Idle, false, 2_000_000_000, now) == null
            && Animation.Step(AgentStatus.Unknown, false, 2_000_000_000, now) == null, "prêt, inconnu et tâches en cours restent immobiles");

        // Un support de dessin sans fenêtre à l'écran suffit pour savoir ce que WPF tient pour visible.
        var panel = new System.Windows.Controls.StackPanel();
        using var source = new System.Windows.Interop.HwndSource(new System.Windows.Interop.HwndSourceParameters("essai") { WindowStyle = 0 }) { RootVisual = panel };
        void Add(AgentStatus status, double? since) => panel.Children.Add(new Face(Creature.All[0], AgentColor.All[0].Brush, status, since: since));
        var allowed = System.Windows.SystemParameters.ClientAreaAnimation;
        Add(AgentStatus.Working, null);
        Add(AgentStatus.Idle, 1);
        Add(AgentStatus.Done, 1);
        Check(!Face.IsClockRunning, "aucun minuteur pour des dessins fixes");
        Add(AgentStatus.Working, 0);
        Check(Face.IsClockRunning == allowed, "un minuteur dès qu'un personnage bouge, si Windows permet les animations");
        panel.Visibility = System.Windows.Visibility.Hidden;
        Check(!Face.IsClockRunning, "aucun minuteur quand tout est caché");
        panel.Visibility = System.Windows.Visibility.Visible;
        var resumed = Face.IsClockRunning == allowed;
        panel.Children.Clear();
        Check(resumed && !Face.IsClockRunning, "il reprend avec la fenêtre, et s'arrête avec le dernier personnage");
    }
}
