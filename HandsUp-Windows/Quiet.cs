using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;

namespace HandsUp;

/// Les heures de fin d'une pause ou d'un sommeil, sans fenêtre ni horloge. Les heures sont celles du
/// PC, sur 24 heures.
static class Quiet
{
    /// Les durées proposées pour mettre un agent ou un projet en sommeil. Une durée reste juste la nuit du changement d'heure.
    public static readonly (string Name, Func<DateTimeOffset, DateTimeOffset> End)[] Naps =
    [
        ("10 minutes", now => now.AddMinutes(10)), ("30 minutes", now => now.AddMinutes(30)),
        ("1 heure", now => now.AddHours(1)), ("2 heures", now => now.AddHours(2)), ("Jusqu'à 9 h", now => NextNine(now.LocalDateTime)),
    ];

    /// Aujourd'hui si l'heure est encore à venir, sinon demain.
    static DateTime Next(int hour, int minute, DateTime now)
    {
        var today = now.Date.AddHours(hour).AddMinutes(minute);
        return today > now ? today : today.AddDays(1);
    }

    public static DateTime NextNine(DateTime now) => Next(9, 0, now);

    /// La prochaine heure tapée : « 14 », « 14h », « 14h30 », « 14:30 », « 14.30 » ou « 1430 ». Null si ce n'en est pas une.
    public static DateTime? NextTime(string text, DateTime now)
    {
        var match = Regex.Match(Regex.Replace(text, @"\s", "").ToLowerInvariant(),
            @"\A(?:(?<h>[0-9]{1,2})(?:[h:.](?<m>[0-9]{0,2})(?:min|mn|m)?)?|(?<h>[0-9]{1,2})(?<m>[0-9]{2}))\z");
        if (!match.Success) return null;
        var hour = int.Parse(match.Groups["h"].Value);
        var minute = match.Groups["m"].Value is { Length: > 0 } typed ? int.Parse(typed) : 0;
        return hour < 24 && minute < 60 ? Next(hour, minute, now) : null;
    }

    /// « 14:30 », « demain à 09:00 » ou « 25/12 à 09:00 ».
    public static string Describe(DateTime end, DateTime now) =>
        (end.Date == now.Date ? "" : end.Date == now.Date.AddDays(1) ? "demain à " : $"{end:dd/MM} à ") + end.ToString("HH':'mm");

    /// Le temps qui reste : « 24 min » ou « 1 h 05 ».
    public static string Left(DateTimeOffset end, DateTimeOffset now)
    {
        var minutes = Math.Max(1, (int)Math.Ceiling((end - now).TotalMinutes));
        return minutes < 60 ? $"{minutes} min" : $"{minutes / 60} h {minutes % 60:00}";
    }

    /// Demande une heure. Null si l'utilisateur renonce.
    public static DateTime? AskTime()
    {
        DateTime? end = null;
        var window = new Window
        {
            Title = "HandsUp : pause", WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, SizeToContent = SizeToContent.WidthAndHeight,
            AllowsTransparency = true, Background = System.Windows.Media.Brushes.Transparent, Topmost = true, WindowStartupLocation = WindowStartupLocation.CenterScreen,
        };
        var box = new TextBox
        {
            FontSize = 15, Width = 110, Padding = new Thickness(4), MaxLength = 12, HorizontalAlignment = HorizontalAlignment.Left,
            Background = Theme.Fill, Foreground = Theme.Text, CaretBrush = Theme.Text, BorderBrush = Theme.Edge, Margin = new Thickness(0, 10, 0, 6),
        };
        AutomationProperties.SetName(box, "Heure de fin de la pause");
        var preview = Theme.Label("", 12, Theme.Secondary);
        var accept = Theme.Button(Theme.Label("Mettre en pause", 12.5, Theme.White, bold: true), () => Accept(), "Mettre en pause", 6, Theme.Indigo);
        var cancel = Theme.Button(Theme.Label("Annuler", 12.5, Theme.Text), () => Close(), "Annuler", 6, Theme.Fill);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 14, 0, 0) };
        foreach (var button in new[] { cancel, accept })
        {
            (button.Padding, button.Margin, button.Focusable) = (new Thickness(14, 5, 14, 6), new Thickness(8, 0, 0, 0), true);
            buttons.Children.Add(button);
        }
        var stack = new StackPanel { Margin = new Thickness(18, 14, 18, 16), Width = 300 };
        stack.Children.Add(Theme.Label("Pause jusqu'à quelle heure ?", 14, Theme.Text, bold: true));
        stack.Children.Add(box);
        stack.Children.Add(preview);
        stack.Children.Add(buttons);
        window.Content = new Border { Child = stack, Background = Theme.Panel, BorderBrush = Theme.Edge, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10) };
        void Close() => window.Close();
        void Update()
        {
            var next = NextTime(box.Text, DateTime.Now);
            preview.Text = next is { } time ? $"En pause jusqu'à {Describe(time, DateTime.Now)}"
                : box.Text.Trim().Length == 0 ? "Par exemple 14h30" : "Ce n'est pas une heure. Essayez 14h30";
            preview.Foreground = next == null && box.Text.Trim().Length > 0 ? Theme.Alert : Theme.Secondary;
            accept.IsEnabled = next != null;
        }
        void Accept()
        {
            // Relue maintenant : l'heure tapée a pu passer pendant que la fenêtre était ouverte.
            if (NextTime(box.Text, DateTime.Now) is not { } time) return;
            end = time;
            Close();
        }
        box.TextChanged += (_, _) => Update();
        box.KeyDown += (_, e) => { if (e.Key == Key.Enter) { e.Handled = true; Accept(); } };
        window.KeyDown += (_, e) => { if (e.Key == Key.Escape) { e.Handled = true; Close(); } };
        window.Loaded += (_, _) => { window.Activate(); box.Focus(); };
        Update();
        window.ShowDialog();
        return end;
    }
}
