using System.Diagnostics;
using System.IO;

namespace HandsUp;

static class Program
{
    /// Sans argument, la fenêtre. Avec `--hook`, un court passage lancé par Claude Code ; avec
    /// `--self-test`, les vérifications sur des fichiers fictifs.
    [STAThread]
    static int Main(string[] arguments)
    {
        if (arguments is ["--hook", var mode]) { Hook(mode); return 0; }
        if (arguments is ["--self-test"]) return SelfTest.Run();

        using var single = new Mutex(true, Places.Instance, out var isFirst);
        using var reveal = new EventWaitHandle(false, EventResetMode.AutoReset, Places.Instance + "-reveal");
        if (!isFirst) { reveal.Set(); return 0; }
        return new App(reveal).Run();
    }

    /// Réussit toujours : une erreur ici ne doit ni bloquer ni gêner une conversation. Sans réponse,
    /// Claude Code garde sa propre demande.
    static void Hook(string mode)
    {
        try
        {
            var input = new MemoryStream();
            Console.OpenStandardInput().CopyTo(input);
            switch (mode)
            {
                case "permission":
                    if (ApprovalHook.Answer(input.ToArray(), Places.Instance, Places.Program) is { } answer)
                        Console.OpenStandardOutput().Write(System.Text.Encoding.UTF8.GetBytes(answer + "\n"));
                    break;
                case "stop":
                    Places.Background.Record(input.ToArray());
                    break;
                case "launch":
                    if (Mutex.TryOpenExisting(Places.Instance, out var running)) { running.Dispose(); break; }
                    // Par l'Explorateur, HandsUp ne dépend pas de l'application Claude et ne se ferme pas avec elle.
                    Process.Start(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), $"\"{Places.Program}\"")?.Dispose();
                    break;
            }
        }
        catch (Exception error) { Trace.WriteLine(error); }
    }
}
