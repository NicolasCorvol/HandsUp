using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Threading;
using Screen = System.Windows.Forms.Screen;

namespace HandsUp;

enum ScreenEdge { Right, Left, Top, Bottom }

/// La petite fenêtre flottante. Dépliée, elle a une ligne par agent ; repliée, c'est une bande de
/// têtes contre le bord de l'écran le plus proche. Elle ne prend jamais le clavier, sauf pour écrire
/// un titre. Les places sont en pixels de l'écran, sans l'ombre, qui dépasse de `Shadow` tout autour.
sealed class PanelWindow : Window
{
    const double Shadow = 14, Overhang = 6, RowHeight = 40, TextMin = 150, TextMax = 230, DetailWidth = 290;
    const int hotKeyId = 1;
    static readonly TimeSpan ReadyDelay = TimeSpan.FromMilliseconds(600);

    readonly App app;
    /// `root` est redessiné à chaque changement ; les confettis tombent à côté, dans `frame`.
    readonly Grid root = new(), frame = new();
    readonly List<(TextBlock Text, Agent Agent, bool Brief)> durations = [];
    /// Le temps de pause qui reste, à côté de la lune.
    TextBlock? pauseLeft;
    bool tucked, showingUsage;
    ScreenEdge edge = ScreenEdge.Right;
    /// Conversation dont le titre est en cours de modification.
    string? renaming;
    /// La fenêtre dépliée, là où l'utilisateur l'a mise. Sa taille suit le contenu.
    Rect placed;
    /// Où était la bande avant de déplier, pour l'y remettre.
    Point? stripOrigin;
    Recap? recap;
    /// Ce qui fixe la place des lignes affichées, et quand cela a changé.
    string order = "";
    DateTimeOffset moved;
    bool hasHotKey;
    (Point Mouse, Point Window)? pressed;
    bool dragging;
    (string Id, long At) lastFold;
    (string Key, DispatcherTimer Timer)? pendingOpen;

    IntPtr Handle => new WindowInteropHelper(this).Handle;
    double PixelScale => VisualTreeHelper.GetDpi(this).DpiScaleX;

    public PanelWindow(App app)
    {
        this.app = app;
        Title = "HandsUp";
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        ShowActivated = false;
        WindowStartupLocation = WindowStartupLocation.Manual;
        FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        frame.Children.Add(root);
        Content = frame;
        var area = Screen.PrimaryScreen!.WorkingArea;
        placed = app.Preferences.Position is { Length: 4 } saved ? new Rect(saved[0], saved[1], Math.Max(1, saved[2]), Math.Max(1, saved[3]))
            : new Rect(area.Right - 524, area.Top + 24, 500, 200);

        PreviewMouseLeftButtonDown += Press;
        PreviewMouseMove += Drag;
        PreviewMouseLeftButtonUp += (_, release) => { if (dragging) release.Handled = true; EndDrag(); };
        LostMouseCapture += (_, _) => { if (dragging && Mouse.LeftButton == MouseButtonState.Released) EndDrag(); };
        Deactivated += (_, _) => EndRenaming(save: true);
        DpiChanged += (_, _) => Dispatcher.BeginInvoke(UpdateLayoutAndPlace);
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        const int exStyle = -20, noActivate = 0x08000000, toolWindow = 0x80;
        Native.SetWindowLong(Handle, exStyle, Native.GetWindowLong(Handle, exStyle) | noActivate | toolWindow);
        HwndSource.FromHwnd(Handle).AddHook(Message);
        TakeHotKey();
    }

    protected override void OnClosing(System.ComponentModel.CancelEventArgs e)
    {
        base.OnClosing(e);
        if (hasHotKey) Native.UnregisterHotKey(Handle, hotKeyId);
        hasHotKey = false;
    }

    /// Ctrl+Alt+H, ouvert à tout Windows. Faux si un autre programme l'a déjà ; réessayé à chaque menu.
    public bool TakeHotKey()
    {
        const uint alt = 1, control = 2, noRepeat = 0x4000;
        return hasHotKey |= !hasHotKey && Native.RegisterHotKey(Handle, hotKeyId, alt | control | noRepeat, 'H');
    }

    IntPtr Message(IntPtr window, int message, IntPtr wide, IntPtr low, ref bool handled)
    {
        const int hotKey = 0x312;
        if (message != hotKey || wide != hotKeyId) return IntPtr.Zero;
        handled = true;
        app.OpenLongestWaiting();
        return IntPtr.Zero;
    }

    // Ce qui change

    public void Toggle() { if (tucked) Unfold(); else Tuck(); }

    public void AgentsChanged(News news, bool isReminder)
    {
        var isNews = news.Any || isReminder;
        var isLow = !app.Preferences.IsPaused && NewLowAllowance();
        var party = news.AllDone && SystemParameters.ClientAreaAnimation;
        if (tucked && !dragging && (isNews || isLow)) Unfold();
        else
        {
            UpdateLayoutAndPlace();
            // Une nouveauté se voit aussi dans une fenêtre déjà ouverte. Les confettis suffisent à la montrer.
            if (isNews && !party) Blink();
        }
        if (!party) return;
        Confetti confetti = null!;
        confetti = new Confetti(() => frame.Children.Remove(confetti)) { Margin = new Thickness(Shadow + Overhang) };
        frame.Children.Add(confetti);
    }

    /// Le résumé d'une absence, ou null s'il n'y a rien à dire : l'ancien s'en va.
    public void Welcome(Recap? news)
    {
        if (news == null && recap == null) return;
        recap = news;
        if (news != null && tucked && !dragging && !app.Preferences.IsPaused) Unfold(); else UpdateLayoutAndPlace();
    }

    bool IsPointed
    {
        get
        {
            Native.GetWindowRect(Handle, out var rect);
            Native.GetCursorPos(out var mouse);
            return mouse.X >= rect.Left && mouse.X < rect.Right && mouse.Y >= rect.Top && mouse.Y < rect.Bottom;
        }
    }

    /// Changer l'ordre des lignes sous la souris ferait cliquer sur un autre agent.
    public bool HoldsOrder => IsPointed || dragging || renaming != null;

    /// Appelé deux fois par seconde : seules les durées ont pu changer.
    public void UpdateDurations()
    {
        if (dragging && Mouse.LeftButton == MouseButtonState.Released) EndDrag();
        var changed = false;
        foreach (var (text, agent, brief) in durations)
        {
            var line = agent.StatusLine(DateTimeOffset.Now, brief);
            if (text.Text == line) continue;
            text.Text = line;
            changed = true;
        }
        if (pauseLeft != null && PauseLeft() is { } left && pauseLeft.Text != left)
        {
            pauseLeft.Text = left;
            changed = true;
        }
        if (changed && !dragging) Place();
    }

    /// Vrai une seule fois pour chaque limite et chaque période qui atteint 80 %.
    bool NewLowAllowance()
    {
        var low = app.Limits.Where(limit => limit.Percent >= 80).Select(limit => $"{limit.Name} {limit.Resets}").ToList();
        if (low.All(app.Preferences.AlertedLimits.Contains)) return false;
        app.Preferences.AlertedLimits = [.. low];
        app.Preferences.Save();
        return true;
    }

    void Blink()
    {
        var animation = new DoubleAnimationUsingKeyFrames { FillBehavior = FillBehavior.Stop, Duration = TimeSpan.FromSeconds(1) };
        for (var step = 0; step < 4; step++)
            animation.KeyFrames.Add(new DiscreteDoubleKeyFrame(step % 2 == 0 ? 0.35 : 1, KeyTime.FromTimeSpan(TimeSpan.FromSeconds(step * 0.25))));
        BeginAnimation(OpacityProperty, animation);
    }

    // Place à l'écran

    public void UpdateLayoutAndPlace()
    {
        // Redessiner effacerait le titre en cours d'écriture, ou ce que la souris déplace.
        if (dragging || (renaming != null && renamingBox != null)) return;
        Render();
        Place();
    }

    System.Drawing.Rectangle Area => Screen.FromPoint(new System.Drawing.Point((int)(placed.X + placed.Width / 2), (int)placed.Y + 1)).WorkingArea;

    Size ContentSize()
    {
        root.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        return new Size(Math.Ceiling((root.DesiredSize.Width - 2 * Shadow) * PixelScale), Math.Ceiling((root.DesiredSize.Height - 2 * Shadow) * PixelScale));
    }

    void Place()
    {
        var size = ContentSize();
        if (tucked)
        {
            MoveTo(Attach(new Rect(VisibleOrigin, size), Area));
            return;
        }
        var area = Area;
        // Le haut reste en place, et le côté le plus proche du bord de l'écran aussi.
        var x = placed.X + placed.Width / 2 > area.X + area.Width / 2 ? placed.Right - size.Width : placed.X;
        var frame = Kept(new Rect(new Point(x, placed.Y), size), area);
        // La flèche montre où la fenêtre se repliera : là où était la bande, sinon au plus près.
        var previous = edge;
        if (stripOrigin == null) edge = Nearest(frame, area);
        if (edge != previous) Render();
        MoveTo(frame);
    }

    Point VisibleOrigin
    {
        get
        {
            Native.GetWindowRect(Handle, out var rect);
            return new Point(rect.Left + Math.Round(Shadow * PixelScale), rect.Top + Math.Round(Shadow * PixelScale));
        }
    }

    void MoveTo(Rect frame)
    {
        const uint noActivate = 0x10, noZOrder = 0x4;
        var shadow = (int)Math.Round(Shadow * PixelScale);
        Native.SetWindowPos(Handle, IntPtr.Zero, (int)frame.X - shadow, (int)frame.Y - shadow,
                            (int)frame.Width + 2 * shadow, (int)frame.Height + 2 * shadow, noActivate | noZOrder);
    }

    static Rect Kept(Rect rect, System.Drawing.Rectangle area)
    {
        rect.X = Math.Max(Math.Min(rect.X, area.Right - rect.Width), area.Left);
        rect.Y = Math.Max(Math.Min(rect.Y, area.Bottom - rect.Height), area.Top);
        return rect;
    }

    /// Le bord le plus proche. À distance égale, les côtés passent avant le haut et le bas.
    static ScreenEdge Nearest(Rect rect, System.Drawing.Rectangle area) => new (ScreenEdge Edge, double Gap)[]
    {
        (ScreenEdge.Right, area.Right - rect.Right), (ScreenEdge.Left, rect.X - area.Left),
        (ScreenEdge.Top, rect.Y - area.Top), (ScreenEdge.Bottom, area.Bottom - rect.Bottom),
    }.MinBy(side => side.Gap).Edge;

    /// Le rectangle poussé contre le bord choisi, sans sortir de l'écran.
    Rect Attach(Rect rect, System.Drawing.Rectangle area, double gap = 0)
    {
        switch (edge)
        {
            case ScreenEdge.Left: rect.X = area.Left + gap; break;
            case ScreenEdge.Right: rect.X = area.Right - rect.Width - gap; break;
            case ScreenEdge.Top: rect.Y = area.Top + gap; break;
            case ScreenEdge.Bottom: rect.Y = area.Bottom - rect.Height - gap; break;
        }
        return Kept(rect, area);
    }

    void Remember(Rect frame)
    {
        placed = frame;
        app.Preferences.Position = [(int)frame.X, (int)frame.Y, (int)frame.Width, (int)frame.Height];
        app.Preferences.Save();
    }

    void Unfold()
    {
        stripOrigin = VisibleOrigin;
        tucked = false;
        UpdateLayoutAndPlace();
    }

    void Tuck()
    {
        EndRenaming(save: true);
        var origin = stripOrigin ?? VisibleOrigin;
        tucked = true;
        Render();
        MoveTo(Attach(new Rect(origin, ContentSize()), Area));
    }

    /// Déplie sans replier : un deuxième double-clic sur HandsUp.exe doit montrer la fenêtre.
    public void Reveal() { if (tucked) Unfold(); else { UpdateLayoutAndPlace(); Blink(); } }

    // Déplacement à la souris, depuis n'importe où dans la fenêtre

    static Point MousePixels()
    {
        Native.GetCursorPos(out var point);
        return new Point(point.X, point.Y);
    }

    void Press(object sender, MouseButtonEventArgs e)
    {
        // Dans le titre en cours d'écriture, la souris choisit du texte ; dans une barre, elle fait défiler.
        for (var element = e.OriginalSource as DependencyObject; element is Visual; element = VisualTreeHelper.GetParent(element))
            if (element is TextBox or System.Windows.Controls.Primitives.ScrollBar) return;
        Native.GetWindowRect(Handle, out var rect);
        pressed = (MousePixels(), new Point(rect.Left, rect.Top));
    }

    void Drag(object sender, MouseEventArgs e)
    {
        if (pressed is not { } start) return;
        if (e.LeftButton != MouseButtonState.Pressed) { EndDrag(); return; }
        var move = MousePixels() - start.Mouse;
        if (!dragging)
        {
            if (move.Length < 5 * PixelScale) return;
            dragging = true;
            // Prendre la souris au bouton sous le pointeur annule son clic.
            Mouse.Capture(this);
        }
        const uint noSize = 0x1, noZOrder = 0x4, noActivate = 0x10;
        Native.SetWindowPos(Handle, IntPtr.Zero, (int)(start.Window.X + move.X), (int)(start.Window.Y + move.Y), 0, 0, noSize | noZOrder | noActivate);
    }

    void EndDrag()
    {
        pressed = null;
        if (!dragging) return;
        dragging = false;
        Mouse.Capture(null);
        var mouse = MousePixels();
        var area = Screen.FromPoint(new System.Drawing.Point((int)mouse.X, (int)mouse.Y)).WorkingArea;
        if (tucked)
        {
            edge = Nearest(new Rect(mouse, new Size(0, 0)), area);
            // La bande a pu tourner : elle est recentrée sur la souris.
            Render();
            var size = ContentSize();
            var strip = Attach(new Rect(new Point(mouse.X - size.Width / 2, mouse.Y - size.Height / 2), size), area);
            // Elle se dépliera juste à côté.
            Remember(Attach(strip, area, Math.Round(12 * PixelScale)));
            MoveTo(strip);
        }
        else
        {
            stripOrigin = null;
            Remember(Kept(new Rect(VisibleOrigin, ContentSize()), area));
            UpdateLayoutAndPlace();
        }
    }

    // Contenu

    void Render()
    {
        // Un clic déjà parti ne doit pas tomber sur les boutons d'une ligne qui vient d'arriver là.
        var recapText = recap?.Text(app.Agents);
        var now = string.Join('\n', app.Groups.SelectMany(group => group.Agents).Select(agent =>
            $"{agent.Key} {app.Preferences.IsHidden(agent)} {app.Preferences.IsFolded(agent)} {app.Approvals.Of(agent) != null}").Prepend($"{tucked} {recapText != null}"));
        if (now != order) (order, moved) = (now, DateTimeOffset.Now);
        durations.Clear();
        pauseLeft = null;
        renamingBox = null;
        root.Children.Clear();
        Resources[typeof(ToolTip)] = Theme.ToolTipStyle();
        var margin = new Thickness(Shadow);
        // L'ombre est sur un fond séparé : posée sur le texte, elle le rendrait flou.
        var card = new Border
        {
            CornerRadius = new CornerRadius(12), Background = Theme.Panel, BorderBrush = Theme.Edge, BorderThickness = new Thickness(1),
            Margin = tucked ? margin : new Thickness(Shadow + Overhang, Shadow + Overhang, Shadow + Overhang, Shadow),
            Effect = new DropShadowEffect { BlurRadius = 14, ShadowDepth = 2, Direction = 270, Opacity = Theme.Dark ? 0.5 : 0.28 },
        };
        root.Children.Add(card);
        var content = tucked ? Strip() : List(recapText);
        content.Margin = card.Margin;
        root.Children.Add(content);
        if (tucked) return;
        var arrow = edge switch { ScreenEdge.Left => "\uE76B", ScreenEdge.Right => "\uE76C", ScreenEdge.Top => "\uE70E", _ => "\uE70D" };
        root.Children.Add(Corner(arrow, "Replier", "Replier. La fenêtre revient quand un agent finit ou a besoin de vous.", Tuck, HorizontalAlignment.Left));
        root.Children.Add(Corner("\uE711", "Quitter HandsUp", "Quitter HandsUp", app.Shutdown, HorizontalAlignment.Right));
    }

    static Button Corner(string glyph, string name, string help, Action click, HorizontalAlignment side)
    {
        var button = Theme.Button(new Border
        {
            Width = 20, Height = 20, CornerRadius = new CornerRadius(10), BorderBrush = Theme.Edge, BorderThickness = new Thickness(1),
            Child = Theme.Icon(glyph, 8, Theme.Secondary),
        }, click, name, 10, Theme.Panel);
        button.ToolTip = help;
        button.HorizontalAlignment = side;
        button.VerticalAlignment = VerticalAlignment.Top;
        button.Margin = new Thickness(Shadow);
        return button;
    }

    FrameworkElement Strip()
    {
        var horizontal = edge is ScreenEdge.Top or ScreenEdge.Bottom;
        var stack = new StackPanel { Orientation = horizontal ? Orientation.Horizontal : Orientation.Vertical, Margin = new Thickness(6) };
        if (app.Agents.Count == 0) stack.Children.Add(new Face(Creature.All[0], AgentColor.All[0].Brush, AgentStatus.Idle));
        foreach (var group in app.Groups)
        {
            if (stack.Children.Count > 0)
                stack.Children.Add(new Border
                {
                    Background = Theme.Line, Width = horizontal ? 1 : 26, Height = horizontal ? 26 : 1, Margin = horizontal ? new Thickness(4, 0, 4, 0) : new Thickness(0, 4, 0, 4),
                });
            foreach (var agent in group.Agents)
            {
                var face = FaceOf(agent);
                face.Margin = horizontal ? new Thickness(1.5, 0, 1.5, 0) : new Thickness(0, 1.5, 0, 1.5);
                stack.Children.Add(face);
            }
        }
        var button = Theme.Button(stack, Unfold, "Afficher les agents", 12);
        button.MouseRightButtonUp += (_, e) => { e.Handled = true; Show(app.MainMenu()); };
        return button;
    }

    Face FaceOf(Agent agent) =>
        new(app.Preferences.CreatureOf(agent.Folder), AgentColor.All[app.Preferences.ColorOf(agent)].Brush, agent.State, agent.IsAwaitingTasks, since: agent.IsSnoozed ? null : agent.Since);

    FrameworkElement List(string? recapText)
    {
        var rows = new StackPanel { Margin = new Thickness(0, 4, 0, 0) };
        if (app.Agents.Count == 0)
            rows.Children.Add(new Border
            {
                Height = RowHeight, Margin = new Thickness(24, 10, 24, 0),
                Child = Theme.Label("Aucune conversation ouverte", 13, Theme.Secondary),
            });
        foreach (var group in app.Groups)
        {
            rows.Children.Add(Header(group));
            foreach (var agent in group.Agents.Where(agent => !app.Preferences.IsHidden(agent)))
                rows.Children.Add(app.Preferences.IsFolded(agent) ? FoldedRow(agent)
                    : app.Approvals.Of(agent) is { } approval ? Card(agent, approval) : Row(agent));
        }
        var panel = new DockPanel();
        var footer = Footer();
        DockPanel.SetDock(footer, Dock.Bottom);
        panel.Children.Add(footer);
        if (recapText != null)
        {
            var banner = Banner(recapText);
            DockPanel.SetDock(banner, Dock.Top);
            panel.Children.Add(banner);
        }
        panel.Children.Add(new ScrollViewer
        {
            Content = rows, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Focusable = false,
            MaxHeight = Math.Max(120, Area.Height / PixelScale - 230),
        });
        return panel;
    }

    /// Le résumé d'une absence. Un clic le ferme.
    Button Banner(string text)
    {
        const string title = "Pendant votre absence :";
        var texts = new StackPanel { Margin = new Thickness(10, 5, 10, 6) };
        texts.Children.Add(Theme.Label(title, 11, Theme.Secondary));
        texts.Children.Add(Theme.Label(text, 12.5, Theme.Text, bold: true));
        Button button = null!;
        button = Theme.Button(texts, () =>
        {
            recap = null;
            // Sa place reste vide un instant : le deuxième clic d'un double-clic tomberait sur la ligne du dessous.
            button.Visibility = Visibility.Hidden;
            After(TimeSpan.FromMilliseconds(Native.GetDoubleClickTime()), UpdateLayoutAndPlace);
        }, $"{title} {text}. Fermer", 8, Theme.Fill);
        button.ToolTip = "Cliquez pour fermer";
        button.Margin = new Thickness(8, 16, 8, 0);
        return button;
    }

    /// Un clic plie ou déplie le projet.
    Button Header(AgentGroup group)
    {
        var folded = app.Preferences.IsFolded(group);
        var line = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(9, 4, 28, 1) };
        var chevron = Theme.Icon(folded ? "\uE76C" : "\uE70D", 8, Theme.Secondary);
        chevron.Width = 14;
        line.Children.Add(chevron);
        var name = Theme.Label(group.Name, 11, Theme.Secondary, bold: true);
        name.MaxWidth = 190;
        line.Children.Add(name);
        if (app.Branches.GetValueOrDefault(group.Id) is { } branch)
        {
            var text = Theme.Label("⎇ " + branch, 11, Theme.Secondary);
            text.Margin = new Thickness(6, 0, 0, 0);
            text.MaxWidth = 90;
            line.Children.Add(text);
        }
        if (folded)
        {
            var text = Theme.Label(Summary(group), 11, Theme.Tertiary);
            text.Margin = new Thickness(6, 0, 0, 0);
            line.Children.Add(text);
        }
        var asleep = app.Preferences.ProjectSnoozeEnd(group.Folder);
        if (asleep != null)
        {
            var moon = Moon();
            moon.Margin = new Thickness(7, 1, 0, 0);
            line.Children.Add(moon);
        }
        var button = Theme.Button(line, () =>
        {
            // Le deuxième clic d'un double-clic annulerait le premier.
            if (lastFold.Id == group.Id && Environment.TickCount64 - lastFold.At < Native.GetDoubleClickTime()) return;
            lastFold = (group.Id, Environment.TickCount64);
            app.Preferences.ToggleFold(group);
            UpdateLayoutAndPlace();
        }, $"{(folded ? "Déplier" : "Plier")} {group.Name}{(asleep != null ? ", en sommeil" : "")}");
        button.ToolTip = asleep is { } end ? $"{group.Folder}\nProjet en sommeil jusqu'à {Quiet.Describe(end.LocalDateTime, DateTime.Now)}".Trim() : group.Folder;
        button.MouseRightButtonUp += (_, e) =>
        {
            e.Handled = true;
            var menu = Theme.Menu();
            AddCreatures(menu, group.Folder);
            menu.Items.Add(new Separator());
            app.AddSnoozes(menu.Add("Mettre le projet en sommeil"), group.Folder);
            Show(menu);
        };
        return button;
    }

    /// Ce qu'un projet plié dit de ses agents cachés, comme « 2 en cours, 1 terminé ».
    string Summary(AgentGroup group)
    {
        var hidden = group.Agents.Where(app.Preferences.IsHidden).ToList();
        string Count(Func<Agent, bool> match, string text) => hidden.Count(match) is > 0 and var count ? $"{count} {text}{(text.EndsWith('é') || text.EndsWith('t') ? count > 1 ? "s" : "" : "")}" : "";
        return string.Join(", ", new[]
        {
            Count(agent => agent.State == AgentStatus.NeedsApproval, "à autoriser"), Count(agent => agent.State == AgentStatus.Asking, "en question"),
            Count(agent => agent.State == AgentStatus.Working, "en cours"), Count(agent => agent.IsAwaitingTasks, "en attente de tâches"),
            Count(agent => agent.State == AgentStatus.Done && !agent.IsAwaitingTasks, "terminé"), Count(agent => agent.State == AgentStatus.Idle, "prêt"),
            Count(agent => agent.State == AgentStatus.Unknown, "à l'état inconnu"),
        }.Where(text => text.Length > 0));
    }

    TextBlock Status(Agent agent, bool brief)
    {
        var text = Theme.Label(agent.StatusLine(DateTimeOffset.Now, brief), 11, agent.NeedsYou ? Theme.Alert : Theme.Secondary);
        durations.Add((text, agent, brief));
        return text;
    }

    /// La flèche est à côté du bouton de la ligne, et non dedans, pour ne pas ouvrir la conversation.
    static Grid WithArrow(FrameworkElement row, string glyph, string name, Action click)
    {
        var grid = new Grid { Margin = new Thickness(3, 0, 3, 0) };
        grid.Children.Add(row);
        var arrow = Theme.Button(new Border { Width = 20, Height = 20, Child = Theme.Icon(glyph, 9, Theme.Tertiary) }, click, name);
        arrow.ToolTip = name;
        arrow.HorizontalAlignment = HorizontalAlignment.Right;
        arrow.VerticalAlignment = VerticalAlignment.Top;
        arrow.Margin = new Thickness(0, 1, 2, 0);
        grid.Children.Add(arrow);
        return grid;
    }

    Grid Row(Agent agent)
    {
        var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center, MinWidth = TextMin, MaxWidth = TextMax };
        var line = new StackPanel { Orientation = Orientation.Horizontal, Height = RowHeight, Margin = new Thickness(5, 0, 26, 0) };
        var face = FaceOf(agent);
        face.Margin = new Thickness(0, 0, 9, 0);
        line.Children.Add(face);
        line.Children.Add(texts);
        FrameworkElement row;
        if (renaming == agent.Key)
        {
            texts.Children.Add(TitleBox(agent));
            row = line;
        }
        else
        {
            texts.Children.Add(Theme.Label(app.Preferences.Title(agent), 13, Theme.Text));
            var button = Theme.Button(line, () => app.Open(agent), Opening(agent), 8);
            button.ToolTip = Help(agent);
            button.MouseRightButtonUp += (_, e) => { e.Handled = true; Show(AgentMenu(agent)); };
            row = button;
        }
        texts.Children.Add(Status(agent, brief: false));
        var grid = WithArrow(row, "\uE70D", "Plier", () => ToggleFold(agent));
        if (agent.IsSnoozed)
        {
            // Sous la flèche, là où la ligne est toujours vide.
            var moon = Moon();
            (moon.HorizontalAlignment, moon.VerticalAlignment, moon.Margin) = (HorizontalAlignment.Right, VerticalAlignment.Bottom, new Thickness(0, 0, 7, 6));
            grid.Children.Add(moon);
        }
        return grid;
    }

    /// Le signe d'un agent ou d'un projet en sommeil. Les clics passent au travers.
    static TextBlock Moon()
    {
        var moon = Theme.Icon("\uE708", 10, Theme.Sleep);
        moon.IsHitTestVisible = false;
        return moon;
    }

    string Opening(Agent agent) => $"Ouvrir {app.Preferences.Title(agent)}, {agent.Label}{(agent.IsSnoozed ? ", en sommeil" : "")}";

    string Help(Agent agent) => app.Preferences.Title(agent)
        + (agent.Link == null ? "\nCette conversation n'est pas dans l'application Claude : un clic ne peut pas l'ouvrir." : "")
        + (app.Preferences.SnoozeEnd(agent) is { } end ? $"\nEn sommeil jusqu'à {Quiet.Describe(end.LocalDateTime, DateTime.Now)}" : "");

    /// Un agent plié : titre et état sur une ligne, sans personnage. Un clic ouvre la conversation, un
    /// double-clic déplie.
    Grid FoldedRow(Agent agent)
    {
        var line = new DockPanel { Height = 24, Margin = new Thickness(21, 0, 28, 0) };
        var status = Status(agent, brief: true);
        status.Margin = new Thickness(12, 0, 0, 0);
        DockPanel.SetDock(status, Dock.Right);
        line.Children.Add(status);
        if (agent.IsSnoozed)
        {
            var moon = Moon();
            moon.Margin = new Thickness(10, 0, -6, 0);
            DockPanel.SetDock(moon, Dock.Right);
            line.Children.Add(moon);
        }
        var title = Theme.Label(app.Preferences.Title(agent), 11.5, Theme.Text);
        title.MaxWidth = 170;
        title.HorizontalAlignment = HorizontalAlignment.Left;
        line.Children.Add(title);
        var button = Theme.Button(line, () =>
        {
            // Ouvrir attend de savoir qu'aucun deuxième clic ne vient.
            var second = pendingOpen is { } pending && pending.Key == agent.Key;
            pendingOpen?.Timer.Stop();
            pendingOpen = null;
            if (second) { ToggleFold(agent); return; }
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(Native.GetDoubleClickTime()) };
            timer.Tick += (_, _) => { timer.Stop(); pendingOpen = null; app.Open(agent); };
            pendingOpen = (agent.Key, timer);
            timer.Start();
        }, Opening(agent));
        button.ToolTip = Help(agent);
        button.MouseRightButtonUp += (_, e) =>
        {
            e.Handled = true;
            var menu = Theme.Menu();
            menu.Add("Déplier", () => ToggleFold(agent));
            // Une ligne pliée n'a pas la place d'écrire.
            menu.Add("Renommer…", () => { app.Preferences.ToggleFold(agent); StartRenaming(agent); });
            app.AddSnoozes(menu.Add("Mettre en sommeil"), agent);
            Show(menu);
        };
        return WithArrow(button, "\uE76C", "Déplier", () => ToggleFold(agent));
    }

    void ToggleFold(Agent agent)
    {
        app.Preferences.ToggleFold(agent);
        UpdateLayoutAndPlace();
    }

    // Demandes d'autorisation et questions

    Border Card(Agent agent, PendingApproval approval)
    {
        var stack = new StackPanel();
        stack.Children.Add(Row(agent));
        var request = approval.Request;
        var bar = new DockPanel { Height = 24, Margin = new Thickness(8, 1, 8, 7) };
        // Des boutons qui viennent d'apparaître sous la souris ne doivent pas recevoir un clic destiné à autre chose.
        var since = approval.Received > moved ? approval.Received : moved;
        var ready = DateTimeOffset.Now - since >= ReadyDelay;
        if (!ready) After(ReadyDelay, UpdateLayoutAndPlace);
        if (request.Questions == null)
        {
            Button Choice(string text, bool allow, Brush fill, Brush ink)
            {
                var button = Theme.Button(Theme.Label(text, 11.5, ink, bold: true), () => app.Approvals.Answer(approval, new ApprovalDecision(allow)), $"{text} : {request.Tool}", 6, fill);
                button.Padding = new Thickness(11, 0, 11, 1);
                button.Margin = new Thickness(5, 0, 0, 0);
                button.IsEnabled = ready;
                DockPanel.SetDock(button, Dock.Right);
                return button;
            }
            bar.Children.Add(Choice("Autoriser", true, Theme.Orange, Theme.White));
            bar.Children.Add(Choice("Refuser", false, Theme.Fill, Theme.Text));
        }
        var toggle = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = request.Questions == null ? HorizontalAlignment.Left : HorizontalAlignment.Center };
        var chevron = Theme.Icon(approval.Expanded ? "\uE70D" : "\uE76C", 8, Theme.Text);
        chevron.Width = 16;
        toggle.Children.Add(chevron);
        var label = Theme.Label(request.Questions == null ? request.Tool : "Répondre…", 11.5, Theme.Text);
        label.MaxWidth = 100;
        toggle.Children.Add(label);
        var expand = Theme.Button(toggle, () => { approval.Expanded = !approval.Expanded; UpdateLayoutAndPlace(); },
                                  approval.Expanded ? "Masquer le détail" : "Voir le détail", 6, request.Questions == null ? null : Theme.Fill);
        expand.ToolTip = request.Questions == null ? "Voir tout ce que l'agent demande à faire" : null;
        bar.Children.Add(expand);
        stack.Children.Add(bar);
        if (approval.Expanded)
        {
            var detail = Detail(approval);
            detail.IsEnabled = ready;
            stack.Children.Add(new ScrollViewer
            {
                Content = detail, MaxHeight = 280, Width = DetailWidth, Margin = new Thickness(8, 0, 8, 8), Focusable = false,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            });
        }
        return new Border { Child = stack, Background = Theme.AlertFill, CornerRadius = new CornerRadius(9), Margin = new Thickness(4, 1, 4, 4) };
    }

    FrameworkElement Detail(PendingApproval approval)
    {
        var request = approval.Request;
        if (request.Questions is not { } questions)
            return new Border
            {
                Background = Theme.Fill, CornerRadius = new CornerRadius(6), Padding = new Thickness(7),
                Child = new TextBlock { Text = request.Text, FontFamily = new FontFamily("Cascadia Mono, Consolas"), FontSize = 11, Foreground = Theme.Text, TextWrapping = TextWrapping.Wrap },
            };
        TextBlock Wrapped(string text, double size, Brush brush) =>
            new() { Text = text, FontSize = size, Foreground = brush, TextWrapping = TextWrapping.Wrap };
        var stack = new StackPanel();
        for (var index = 0; index < questions.Count; index++)
        {
            var (question, chosen) = (questions[index], approval.Chosen[index]);
            var title = Wrapped(question.Text, 12, Theme.Text);
            title.Margin = new Thickness(1, index == 0 ? 0 : 8, 0, 3);
            stack.Children.Add(title);
            for (var option = 0; option < question.Options.Count; option++)
            {
                var (choice, position, selected) = (question.Options[option], option, chosen.Contains(option));
                var texts = new StackPanel { Margin = new Thickness(8, 4, 8, 5) };
                texts.Children.Add(Wrapped((selected ? "✓ " : "") + choice.Label, 12, selected ? Theme.White : Theme.Text));
                if (!string.IsNullOrEmpty(choice.Description)) texts.Children.Add(Wrapped(choice.Description, 11, selected ? Theme.White : Theme.Secondary));
                var button = Theme.Button(texts, () =>
                {
                    // Une seule question à une seule réponse part tout de suite ; sinon un bouton envoie le tout.
                    if (questions.Count == 1 && !question.MultiSelect) { app.Approvals.Answer(approval, new ApprovalDecision(true, [[position]])); return; }
                    if (!question.MultiSelect) chosen.Clear();
                    if (!chosen.Remove(position)) chosen.Add(position);
                    UpdateLayoutAndPlace();
                }, choice.Label + (selected ? ", choisi" : ""), 6, selected ? Theme.Orange : Theme.Fill);
                button.Margin = new Thickness(0, 0, 0, 3);
                stack.Children.Add(button);
            }
        }
        if (questions.Count > 1 || questions[0].MultiSelect)
        {
            var label = Theme.Label("Envoyer", 12, Theme.White, bold: true);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            var send = Theme.Button(label, () => app.Approvals.Answer(approval, new ApprovalDecision(true, [.. approval.Chosen.Select(set => set.Order().ToArray())])), "Envoyer", 6, Theme.Orange);
            send.Height = 26;
            send.Margin = new Thickness(0, 5, 0, 0);
            send.IsEnabled = approval.Chosen.All(set => set.Count > 0);
            stack.Children.Add(send);
        }
        return stack;
    }

    static void After(TimeSpan delay, Action action)
    {
        var timer = new DispatcherTimer { Interval = delay };
        timer.Tick += (_, _) => { timer.Stop(); action(); };
        timer.Start();
    }

    // Bas de la fenêtre : jauge et pause

    FrameworkElement Footer()
    {
        var limits = app.Limits;
        var panel = new StackPanel { Background = Brushes.Transparent };
        panel.MouseRightButtonUp += (_, e) => { e.Handled = true; Show(app.MainMenu()); };
        panel.Children.Add(new Border { Height = 1, Background = Theme.Line, Margin = new Thickness(10, 3, 10, 0) });
        var line = new DockPanel { Height = 30, Margin = new Thickness(10, 0, 9, 0) };
        var paused = app.Preferences.IsPaused;
        var moon = Theme.Button(new Border { Width = 22, Height = 22, Child = Theme.Icon("\uE708", 11, paused ? Theme.White : Theme.Secondary) },
                                () => { var menu = Theme.Menu(); app.AddPauses(menu); Show(menu); }, paused ? "En pause : reprendre ou changer" : "Mettre en pause les réapparitions", 11, paused ? Theme.Indigo : Theme.Fill);
        moon.ToolTip = paused ? $"En pause {(app.Preferences.PausedUntil is { } end ? $"jusqu'à {Quiet.Describe(end.LocalDateTime, DateTime.Now)}" : "jusqu'à ce que vous repreniez")} : la fenêtre ne revient plus d'elle-même." : "Mettre en pause les réapparitions";
        moon.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(moon, Dock.Right);
        line.Children.Add(moon);
        if (PauseLeft() is { } left)
        {
            pauseLeft = Theme.Label(left, 11, Theme.Secondary);
            pauseLeft.Margin = new Thickness(4, 0, 6, 0);
            DockPanel.SetDock(pauseLeft, Dock.Right);
            line.Children.Add(pauseLeft);
        }
        var gear = Theme.Button(new Border { Width = 22, Height = 22, Child = Theme.Icon("\uE712", 12, Theme.Secondary) }, () => Show(app.MainMenu()), "Options", 11);
        gear.ToolTip = "Options";
        gear.VerticalAlignment = VerticalAlignment.Center;
        gear.Margin = new Thickness(0, 0, 3, 0);
        DockPanel.SetDock(gear, Dock.Right);
        line.Children.Add(gear);
        if (limits.Count > 0)
        {
            // La première limite, sauf si une autre est presque épuisée.
            var fullest = limits.MaxBy(limit => limit.Percent)!;
            var headline = fullest.Percent >= 80 ? fullest : limits[0];
            var summary = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(4, 0, 6, 0), Height = 24 };
            summary.Children.Add(Wheel(headline.Percent));
            var text = Theme.Label($"{headline.Percent} % utilisés", 11, Theme.Secondary);
            text.Margin = new Thickness(7, 0, 6, 0);
            summary.Children.Add(text);
            summary.Children.Add(Theme.Icon(showingUsage ? "\uE70E" : "\uE70D", 8, Theme.Secondary));
            var button = Theme.Button(summary, () => { showingUsage = !showingUsage; UpdateLayoutAndPlace(); }, $"{headline.Name}, {headline.Percent} % utilisés");
            button.ToolTip = $"{headline.Name} : {headline.Percent} % utilisés";
            button.HorizontalAlignment = HorizontalAlignment.Left;
            button.VerticalAlignment = VerticalAlignment.Center;
            line.Children.Add(button);
        }
        else line.Children.Add(new Border());
        panel.Children.Add(line);
        if (showingUsage) foreach (var limit in limits) panel.Children.Add(Limit(limit));
        return panel;
    }

    string? PauseLeft() => app.Preferences.PausedUntil is { } end ? Quiet.Left(end, DateTimeOffset.Now) : app.Preferences.Paused ? "En pause" : null;

    static Brush LimitColor(int percent) => percent >= 95 ? Theme.Red : percent >= 80 ? Theme.Orange : Theme.Accent;

    static FrameworkElement Wheel(int percent)
    {
        const double radius = 5.5;
        var center = new Point(7, 7);
        var grid = new Grid { Width = 14, Height = 14, VerticalAlignment = VerticalAlignment.Center };
        System.Windows.Shapes.Path Ring(Geometry shape, Brush brush) => new() { Data = shape, Stroke = brush, StrokeThickness = 2.6 };
        grid.Children.Add(Ring(new EllipseGeometry(center, radius, radius), Theme.Line));
        if (percent >= 100) grid.Children.Add(Ring(new EllipseGeometry(center, radius, radius), LimitColor(percent)));
        else if (percent > 0)
        {
            var angle = 2 * Math.PI * percent / 100;
            var end = new Point(center.X + radius * Math.Sin(angle), center.Y - radius * Math.Cos(angle));
            var arc = new ArcSegment(end, new Size(radius, radius), 0, percent > 50, SweepDirection.Clockwise, true);
            grid.Children.Add(Ring(new PathGeometry([new PathFigure(new Point(center.X, center.Y - radius), [arc], false)]), LimitColor(percent)));
        }
        return grid;
    }

    static FrameworkElement Limit(UsageLimit limit)
    {
        var stack = new StackPanel { Margin = new Thickness(14, 0, 14, 8) };
        var line = new DockPanel();
        var percent = Theme.Label($"{limit.Percent} %", 11, Theme.Text);
        DockPanel.SetDock(percent, Dock.Right);
        line.Children.Add(percent);
        line.Children.Add(Theme.Label(limit.Name, 11, Theme.Text));
        stack.Children.Add(line);
        var bar = new Grid { Height = 4, Margin = new Thickness(0, 3, 0, 2) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(limit.Percent, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(100 - limit.Percent, GridUnitType.Star) });
        var track = new Border { Background = Theme.Line, CornerRadius = new CornerRadius(2) };
        Grid.SetColumnSpan(track, 2);
        bar.Children.Add(track);
        bar.Children.Add(new Border { Background = LimitColor(limit.Percent), CornerRadius = new CornerRadius(2) });
        stack.Children.Add(bar);
        if (limit.Resets != null) stack.Children.Add(Theme.Label("Remise à zéro : " + limit.Resets, 10.5, Theme.Secondary));
        return stack;
    }

    // Menus

    /// Le programme qui avait le clavier avant le dernier menu.
    public IntPtr BeforeMenu { get; private set; }

    /// Un menu ne se ferme sur un clic ailleurs que si sa fenêtre est au premier plan : elle y passe
    /// le temps du menu, puis rend la place.
    public void Show(ContextMenu menu)
    {
        var previous = Native.GetForegroundWindow();
        if (previous != Handle) BeforeMenu = previous;
        Native.SetForegroundWindow(Handle);
        menu.PlacementTarget = this;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.MousePoint;
        menu.Closed += (_, _) => Dispatcher.BeginInvoke(() =>
        {
            if (renaming == null && Native.GetForegroundWindow() == Handle) Native.SetForegroundWindow(previous);
        });
        menu.IsOpen = true;
    }

    ContextMenu AgentMenu(Agent agent)
    {
        var menu = Theme.Menu();
        menu.Add("Plier", () => ToggleFold(agent));
        menu.Add("Plier tous les agents terminés", app.FoldFinished);
        menu.Add("Renommer…", () => StartRenaming(agent));
        app.AddSnoozes(menu.Add("Mettre en sommeil"), agent);
        menu.Items.Add(new Separator());
        var colors = menu.Add("Couleur");
        var chosen = app.Preferences.Colors.TryGetValue(agent.Key, out var index) ? index : -1;
        colors.Add("Automatique", () => Choose(null), chosen < 0);
        for (var color = 0; color < AgentColor.All.Length; color++)
        {
            var position = color;
            colors.Add(AgentColor.All[color].Name, () => Choose(position), chosen == color, new System.Windows.Shapes.Ellipse { Width = 12, Height = 12, Fill = AgentColor.All[color].Brush });
        }
        AddCreatures(menu.Add("Personnage de tout le projet"), agent.Folder);
        return menu;

        void Choose(int? color)
        {
            app.Preferences.ChooseColor(agent, color);
            UpdateLayoutAndPlace();
        }
    }

    void AddCreatures(ItemsControl menu, string? folder)
    {
        void Choose(string? id)
        {
            app.Preferences.ChooseCreature(folder, id);
            UpdateLayoutAndPlace();
        }
        var current = app.Preferences.Creatures.GetValueOrDefault(folder ?? "");
        menu.Add("Automatique", () => Choose(null), current == null);
        foreach (var creature in Creature.All)
            menu.Add(creature.Name, () => Choose(creature.Id), current == creature.Id, new Face(creature, AgentColor.All[0].Brush, AgentStatus.Done, side: 21));
    }

    // Titre

    TextBox? renamingBox;
    Agent? renamed;
    IntPtr beforeRenaming;

    void StartRenaming(Agent agent)
    {
        EndRenaming(save: true);
        renaming = agent.Key;
        Render();
        Place();
        if (renamingBox == null) { renaming = null; return; }
        // Le clavier n'est pris que pour écrire le titre.
        beforeRenaming = Native.GetForegroundWindow();
        Dispatcher.BeginInvoke(DispatcherPriority.Input, () =>
        {
            Activate();
            renamingBox?.Focus();
            renamingBox?.SelectAll();
        });
    }

    TextBox TitleBox(Agent agent)
    {
        renamed = agent;
        renamingBox = new TextBox
        {
            Text = app.Preferences.Title(agent), FontSize = 13, MinWidth = TextMax, Background = Theme.Fill, Foreground = Theme.Text, CaretBrush = Theme.Text,
            BorderThickness = new Thickness(0), Padding = new Thickness(2, 0, 2, 0), MaxLength = 200,
        };
        AutomationProperties.SetName(renamingBox, "Nouveau titre");
        // Entrée ou un clic ailleurs garde le titre, Échap non.
        renamingBox.KeyDown += (_, e) =>
        {
            if (e.Key is Key.Enter or Key.Escape) { e.Handled = true; EndRenaming(save: e.Key == Key.Enter); }
        };
        return renamingBox;
    }

    void EndRenaming(bool save)
    {
        if (renaming == null) return;
        var (agent, box) = (renamed, renamingBox);
        renaming = null;
        renamingBox = null;
        if (save && agent != null && box != null) app.Preferences.Rename(agent, box.Text);
        UpdateLayoutAndPlace();
        if (Native.GetForegroundWindow() == Handle && beforeRenaming != Handle) Native.SetForegroundWindow(beforeRenaming);
    }
}
