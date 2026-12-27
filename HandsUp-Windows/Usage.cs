using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace HandsUp;

sealed record UsageLimit(string Name, int Percent, string? Resets);

/// Demande à Claude Code les limites de l'abonnement, comme le fait `/usage`. Aucun modèle n'est
/// appelé, et HandsUp ne touche jamais aux identifiants du compte.
sealed class UsageProbe(string folder)
{
    static readonly TimeSpan Interval = TimeSpan.FromMinutes(3), Lifetime = TimeSpan.FromHours(5);
    List<UsageLimit> limits = [];
    DateTimeOffset updated, due;
    bool wasWorking;

    public List<UsageLimit> Limits => DateTimeOffset.Now - updated < Lifetime ? limits : [];

    /// Les chiffres ne bougent que pendant qu'un agent travaille : demander alors, puis une fois à la fin.
    public async void RefreshIfDue(List<Agent> agents)
    {
        var working = agents.Any(agent => agent.IsActive);
        var justStopped = wasWorking && !working;
        wasWorking = working;
        if (!justStopped && !(working && DateTimeOffset.Now >= due)) return;
        due = DateTimeOffset.Now + Interval;
        var installed = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @".local\bin\claude.exe");
        // Sinon, le programme d'une des conversations ouvertes.
        var claude = File.Exists(installed) ? installed : agents.Select(agent => Native.ProcessPath(agent.Pid))
            .FirstOrDefault(path => path?.EndsWith(@"\claude.exe", StringComparison.OrdinalIgnoreCase) == true);
        if (claude == null || await Task.Run(() => Ask(claude)) is not { } text) return;
        limits = Parse(text);
        updated = DateTimeOffset.Now;
    }

    async Task<string?> Ask(string claude)
    {
        try
        {
            Directory.CreateDirectory(folder);
            // Sans les hooks, extensions et serveurs de l'utilisateur, et sans enregistrer de conversation.
            var start = new ProcessStartInfo(claude, ["-p", "/usage", "--safe-mode", "--strict-mcp-config", "--no-session-persistence", "--no-chrome"])
            {
                WorkingDirectory = folder, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true,
                RedirectStandardError = true, StandardOutputEncoding = Encoding.UTF8,
            };
            using var process = Process.Start(start)!;
            process.StandardInput.Close();
            _ = process.StandardError.ReadToEndAsync();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            try
            {
                var text = await process.StandardOutput.ReadToEndAsync(timeout.Token);
                await process.WaitForExitAsync(timeout.Token);
                return process.ExitCode == 0 ? text : null;
            }
            catch (OperationCanceledException)
            {
                process.Kill(); // seulement le programme lancé ci-dessus
                return null;
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception or InvalidOperationException) { return null; }
    }

    /// Des lignes comme « Current session: 21% used · 1h 43m of 5h · resets Dec 24 at 4:30am (Europe/Paris) ».
    public static List<UsageLimit> Parse(string text) =>
        [.. text.Split('\n').Select(line => Regex.Match(line.Trim(), @"^Current (.+?): (\d+)% used(?:.*resets (.+?)(?: \([^)]*\))?$)?"))
            .Where(match => match.Success && int.TryParse(match.Groups[2].Value, out _))
            .Select(match => new UsageLimit(French(match.Groups[1].Value), Math.Min(int.Parse(match.Groups[2].Value), 100),
                                            match.Groups[3].Success ? FrenchDate(match.Groups[3].Value) : null))];

    static string French(string name) => name switch
    {
        "session" => "Session",
        "week (all models)" => "Semaine (tous les modèles)",
        _ when name.StartsWith("week (") => "Semaine" + name[4..],
        _ => char.ToUpper(name[0]) + name[1..],
    };

    /// « Dec 24 at 4:30am » → « 24 déc. à 04:30 ». Une forme inconnue est montrée telle quelle.
    static string FrenchDate(string text)
    {
        // Sans année, la date est lue dans une année bissextile pour accepter le 29 février.
        string[] formats = ["yyyy MMM d 'at' h:mmtt", "yyyy MMM d 'at' htt"];
        if (DateTime.TryParseExact("2028 " + text, formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var date))
            return date.ToString("d MMM 'à' HH:mm", CultureInfo.GetCultureInfo("fr-FR"));
        return DateTime.TryParseExact(text, ["h:mmtt", "htt"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var time)
            ? time.ToString("HH:mm", CultureInfo.InvariantCulture) : text;
    }
}
