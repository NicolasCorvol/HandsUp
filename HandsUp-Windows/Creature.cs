using System.Windows;
using System.Windows.Media;
using System.Windows.Threading;

namespace HandsUp;

/// Les personnages : un par projet. La plante sur leur tête suit l'état de l'agent. Chacun est une
/// tête et un corps, sur une grille de 14 × 14 cases ; `Face` ajoute les bras, les yeux et la bouche.
/// Pour en ajouter un, garder pleines les colonnes 3 à 10 des lignes 5 à 9 (la place du visage) et
/// vide le coin en haut à gauche (la place de « ! » et « ? »).
///
/// `#` la couleur de l'agent, `H` la même en plus clair, `L` feuille, `R` pétale, `Y` cœur de fleur,
/// `K` crème, `B` brun, `T` terre cuite, `.` rien. Les accessoires de saison ajoutent `W` blanc,
/// `C` rouge et `N` bleu marine. L'ombre du bord droit et du bas s'ajoute toute seule.
/// `Swaying`, `Bud` et `Opening` ne servent qu'aux animations. `Bud` laisse sa première ligne vide : la
/// place du saut de joie.
sealed record Creature(string Id, string Name, Creature.Plant Head, string[] Body)
{
    public sealed record Plant(string[] Growing, string[] Flowering, string[] Wilted, string[] Swaying, string[] Bud, string[] Opening)
    {
        /// La même plante entre deux oreilles. En bouton, la première ligne reste vide : les oreilles se tassent pour le saut.
        public Plant Between(params string[] ears)
        {
            string[] Add(string[] rows) => [.. rows.Zip(ears, (row, ear) => string.Concat(row.Zip(ear, (plant, cell) => cell == '.' ? plant : cell)))];
            return new(Add(Growing), Add(Flowering), Add(Wilted), Add(Swaying), [Bud[0], .. Add(Bud)[1..]], Add(Opening));
        }
    }

    static readonly Plant Sprout = new(
        ["......LLL.....", ".....LL.......", "......L......."],
        ["......RR......", ".....RYYR.....", "......RR......"],
        ["..............", "....LLL.......", "...L..L......."],
        ["....LLL.......", "......LL......", "......L......."],
        ["..............", "......RR......", "......LL......"],
        ["......RR......", ".....RYYR.....", "......LL......"]);

    static readonly Plant Leaves = new(
        ["....L.LL.L....", "...LL.LL.LL...", "....LLLLLL...."],
        ["......RR......", "...L.RYYR.L...", "....LLRRLL...."],
        ["..............", "...LL....LL...", "...LLLLLLLL..."],
        ["...L.LL.L.....", "...LL.LL.LL...", "....LLLLLL...."],
        ["..............", "...L..RR..L...", "....LLLLLL...."],
        ["......RR......", "...L.RYYR.L...", "....LLLLLL...."]);

    static readonly Plant Seedling = new(
        ["..LLL....LLL..", "...LLL..LLL...", "......LL......"],
        ["......RR......", "...LLRYYRLL...", "....LLRRLL...."],
        ["..............", "....LLLLLL....", "...LL.LL.LL..."],
        ["...LLL..LLL...", "..LLL.LL.LLL..", "......LL......"],
        ["..............", "...LL.RR.LL...", "....LLLLLL...."],
        ["......RR......", "...LLRYYRLL...", "....LLLLLL...."]);

    public static readonly Creature[] All =
    [
        new("Sprout Ghost", "Fantôme", Sprout, [
            "....######....", "...#HH#####...", "..#HH#######..", "..#H########..", "..##########..", "..##########..",
            "..##########..", "..##########..", "..##########..", "..##########..", "..#.###.##.#.."]),
        new("Sprout", "Pousse", Seedling, [
            "....######....", "...#HH#####...", "..#HH#######..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..##########..", "..##########..", "...########...", "...##....##..."]),
        new("Plant Spirit", "Esprit des plantes", Sprout, [
            ".....####.....", "....#HH###....", "...#HH#####...", "..##########..", "..##########..", "..##########..",
            "..##########..", "..L########L..", "...LL####LL...", "....######....", ".......###...."]),
        new("Jelly", "Gelée", Sprout, [
            ".....####.....", "...##HH####...", "..#HHH######..", "..#H########..", "..##########..", "..##########..",
            "..##########..", ".########HH##.", ".########H###.", "##############", ".############."]),
        new("Turnip", "Navet", Leaves, [
            "...########...", "..#HH#######..", "..#H########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "...########...", "....######....", ".....KKKK.....", "......KK......"]),
        new("Mushroom", "Champignon", Sprout, [
            "....######....", "..#KK####KK#..", "..#KK##K##K#..", "..##########..", "...KKKKKKKK...", "...KKKKKKKK...",
            "...KKKKKKKK...", "...KKKKKKKK...", "....KKKKKK....", "....KKKKKK....", "...KKKKKKKK..."]),
        new("Octopus", "Poulpe", Sprout, [
            "...########...", "..#HH#######..", "..#HH#######..", "..##########..", "..##########..", "..##########..",
            "..##########..", "...########...", "..##########..", ".###.####.###.", "##..##..##..##"]),
        new("Cactus", "Cactus en pot", Sprout, [
            "....######....", "...#H##H##H...", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "...H##H##H#...", "...########...", "..TTTTTTTTTT..", "...TTTTTTTT..."]),
        new("Cat", "Chat", Sprout.Between("..............", "...#......#...", "..#K#....#K#.."), [
            "..##########..", "..#HH#######..", "..##########..", "..##########..", "..##########..", "..##########..",
            "..###KKKK###..", "...##KKKK##...", "....######....", "...########..#", "...##.##.####."]),
        new("Rabbit", "Lapin", Sprout.Between("...##....##...", "...#K....K#...", "...#K....K#..."), [
            "...########...", "..#HH#######..", "..##########..", "..##########..", "..##########..", "..##########..",
            "..###KKKK###..", "...##KKKK##...", "...########...", "...###KK###...", "..####..####.."]),
        new("Acorn", "Gland", Sprout, [
            "...BBBBBBBB...", "..BBBBBBBBBB..", "..#HH#######..", "..#H########..", "..##########..", "..##########..",
            "..##########..", "...########...", "...########...", "....######....", "......##......"]),
        new("Bee", "Abeille", Sprout.Between("..............", "...B......B...", "....B....B...."), [
            "....######....", "...BBBBBBBB...", "..#HH#######..", "..#H########..", "..##########..", "..##########..",
            "..##########..", "..BBBB##BBBB..", "..##########..", "...BBBBBBBB...", "......BB......"]),
        new("Strawberry", "Fraise", Leaves, [
            "..#L##LL##L#..", "..#H#K##K###..", "..#H########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "...#K####K#...", "...########...", "....##K###....", "......##......"]),
        new("Sunflower", "Tournesol", Sprout, [
            "...YY.YY.YY...", "..YYYYYYYYYY..", "..Y########Y..", "..##########..", "..Y########Y..", "..##########..",
            "..Y########Y..", "..YY######YY..", "...Y######Y...", "...YY.LL.YY...", "....LLLLLL...."]),
    ];

    /// Un accessoire par saison, porté sous le visage : hiver, printemps, été, automne.
    static readonly string[][] Accessories =
    [
        ["CCWCCWCCWCCWCC", "........CC...."], // une écharpe
        ["LRYRLRYRLRYRLR"],                   // un collier de fleurs
        ["NNWWNNWWNNWWNN"],                   // une bouée
        ["BYBBYBBYBBYBBY"],                   // une guirlande de feuilles mortes
    ];

    /// Le personnage avec l'accessoire de la saison. Il fait partie du corps : il en suit la forme et les gestes.
    public Creature Dressed(DateTime date)
    {
        const int row = 11 - 3;
        var accessory = Accessories[date.Month % 12 / 3];
        return this with
        {
            Body = [.. Body.Select((cells, y) => y - row is >= 0 and var index && index < accessory.Length
                ? string.Concat(cells.Zip(accessory[index], (cell, worn) => cell is '#' or 'K' && worn != '.' ? worn : cell)) : cells)],
        };
    }

    public static Creature? Named(string? id) => All.FirstOrDefault(creature => creature.Id == id);

    public string[] Pixels(AgentStatus status) =>
        [.. status switch
        {
            AgentStatus.Done => Head.Flowering,
            AgentStatus.Idle or AgentStatus.Unknown => Head.Wilted,
            _ => Head.Growing,
        }, .. Body];
}

/// Les couleurs qui distinguent les conversations d'un projet. Pas d'orange : il veut dire « on vous attend ».
static class AgentColor
{
    public static readonly (string Name, Brush Brush)[] All =
    [
        ("Turquoise", Theme.Solid(0x5CB8AD)), ("Violet", Theme.Solid(0x948CE6)), ("Rose", Theme.Solid(0xED8FB3)),
        ("Bleu", Theme.Solid(0x6BA8EB)), ("Sable", Theme.Solid(0xE6CC80)), ("Gris", Theme.Solid(0xADB3BF)),
    ];
}

/// Une image d'une animation : l'état de la plante, puis ce qui se dessine par-dessus le corps.
sealed record Frame(Func<Creature.Plant, string[]> Plant, string[][] Overlays, bool Airborne = false)
{
    /// En l'air, tout est une case plus haut.
    public string[][] Layers(Creature creature)
    {
        string[][] layers = [[.. Plant(creature.Head), .. creature.Body], .. Overlays];
        return Airborne ? [.. layers.Select(layer => layer[1..])] : layers;
    }
}

/// Les gestes, les mêmes pour tous les personnages. Seul bouge ce qui a un sens : l'agent travaille,
/// vous attend, ou vient de terminer.
static class Animation
{
    public const int StepMilliseconds = 250, LoopSteps = 16, JoySteps = 11;

    static string[] At(int row, params string[] rows) => [.. Enumerable.Repeat("", row), .. rows];

    static readonly string[]
        // Travaille
        Resting = At(7, ".#..........#.", "#............#"),
        LeftUp = At(6, "#.............", ".#..........#.", ".............#"),
        RightUp = At(6, ".............#", ".#..........#.", "#............."),
        Open = At(7, "....o....o....", "....o....o....", "...R..oo..R..."),
        Shut = At(8, "....o....o....", "...R..oo..R..."),
        LookingUp = At(6, "....o....o....", "....o....o....", "", "...R..oo..R..."),
        // Vous attend
        WaveOut = At(3, ".............#", ".............#", "............##"),
        WaveIn = At(2, "............#.", "............#.", "............#.", "............#."),
        Exclamation = At(0, "M.............", "M.............", "M.............", "", "M............."),
        Wide = At(6, "....oo..oo....", "....oo..oo...."),
        Shouting = At(8, "...R......R...", "......oo......", "......oo......"),
        Question = At(0, "MM............", "..M...........", ".M............", "", "M............."),
        Ahead = At(5, ".........o....", "....o....o....", "....o.........", "...R......R..."),
        Aside = At(5, "........o.....", "...o....o.....", "...o..........", "...R......R..."),
        Mouth = At(9, "......oo......"),
        // Vient de terminer
        ArmsUp = At(3, "#............#", "#............#", "##..........##"),
        Joy = At(6, "....o....o....", "...o.o..o.o...", "...R......R...", ".....oooo.....", "......RR......"),
        // Repos
        Dangling = At(8, ".#..........#.", "#............#"),
        Asleep = At(8, "...ooo..ooo..."),
        OneHand = At(3, ".............#", ".............#", "............##", "", "", ".#............", "#.............");

    /// La pose fixe. `awaiting` : a répondu, des tâches tournent encore. Une main levée.
    public static string[][] Still(AgentStatus status, bool awaiting) => awaiting ? [OneHand, Open] : status switch
    {
        AgentStatus.Working => [Resting, Open],
        AgentStatus.NeedsApproval => [WaveOut, Wide, Shouting, Exclamation],
        AgentStatus.Asking => [WaveOut, Ahead, Mouth, Question],
        AgentStatus.Done => [ArmsUp, Joy],
        _ => [Dangling, Asleep],
    };

    /// L'image à montrer, ou `null` si rien ne bouge. Elle ne dépend que de l'heure : la fenêtre recrée
    /// ses personnages à tout moment, et le geste en cours doit continuer.
    public static int? Step(AgentStatus status, bool awaiting, double since, DateTimeOffset now)
    {
        var milliseconds = now.ToUnixTimeMilliseconds();
        if (status is AgentStatus.Working or AgentStatus.NeedsApproval or AgentStatus.Asking)
            return (int)(milliseconds / StepMilliseconds % LoopSteps);
        if (status != AgentStatus.Done || awaiting || since <= 0) return null;
        // `since` est arrondi à la seconde : il peut être un peu en avance sur l'heure.
        var elapsed = milliseconds - since * 1000;
        return elapsed is >= -1000 and < JoySteps * StepMilliseconds ? (int)Math.Max(0, elapsed / StepMilliseconds) : null;
    }

    public static Frame Of(AgentStatus status, int step) => status switch
    {
        // Il tape au clavier, cligne des yeux, puis s'arrête un instant pour réfléchir, les yeux en l'air.
        AgentStatus.Working => new(step / 2 % 2 == 0 ? plant => plant.Growing : plant => plant.Swaying,
        [
            step >= 12 ? Resting : step % 2 == 0 ? LeftUp : RightUp,
            step >= 12 ? LookingUp : step == 5 ? Shut : Open,
        ]),
        // Il agite la main et appelle.
        AgentStatus.NeedsApproval => new(plant => plant.Growing,
            [step % 2 == 0 ? WaveOut : WaveIn, Wide, step % 4 < 2 ? Shouting : Mouth, .. step % 4 < 3 ? [Exclamation] : Array.Empty<string[]>()]),
        // La même main, deux fois plus lente, et des regards de côté.
        AgentStatus.Asking => new(plant => plant.Growing, [step / 2 % 2 == 0 ? WaveOut : WaveIn, Question, step / 4 % 2 == 0 ? Ahead : Aside, Mouth]),
        // Trois petits sauts, puis la fleur s'ouvre.
        _ => new(step < 7 ? plant => plant.Bud : step < 9 ? plant => plant.Opening : plant => plant.Flowering,
            [step < 6 && step % 2 == 0 ? Resting : ArmsUp, Joy], Airborne: step < 6 && step % 2 == 1),
    };
}

/// Un personnage dans la pose qui correspond à l'état de l'agent, animé si on lui dit depuis quand.
sealed class Face : FrameworkElement
{
    public const double Side = 35;
    static readonly Brush Leaf = Theme.Solid(0x66B34D), Petal = Theme.Solid(0xF0617A), Heart = Theme.Solid(0xFFD44D),
        Ink = Theme.Solid(0x1F1F1F), Mark = Theme.Solid(0xFF9500), Crimson = Theme.Solid(0xC43B45), Navy = Theme.Solid(0x2F4F8F), Brown = Theme.Solid(0x8A5230),
        Cream = Theme.Solid(0xF2E3C6), Terracotta = Theme.Solid(0xC9744B);

    static readonly Brush Shade = Shadow();

    static Brush Shadow()
    {
        var shade = new SolidColorBrush(Color.FromArgb(48, 0, 0, 0));
        shade.Freeze();
        return shade;
    }

    /// Les personnages visibles qui bougent. Un seul minuteur pour tous, arrêté quand il n'y en a plus.
    static readonly List<Face> moving = [];
    static readonly DispatcherTimer clock = Clock();
    public static bool IsClockRunning => clock.IsEnabled;

    readonly string[][] still;
    readonly Func<int?> step;
    readonly Func<int, string[][]> frame;
    readonly Brush color, light;
    readonly double side;

    /// `awaiting` : a répondu, des tâches tournent encore. Une main levée. Sans `since`, le dessin est fixe.
    public Face(Creature creature, Brush color, AgentStatus status, bool awaiting = false, double side = Side, double? since = null)
    {
        (this.color, light) = (color, Lighter(color));
        this.side = side;
        still = [creature.Pixels(awaiting ? AgentStatus.Working : status), .. Animation.Still(status, awaiting)];
        step = () => since is { } start && SystemParameters.ClientAreaAnimation ? Animation.Step(status, awaiting, start, DateTimeOffset.Now) : null;
        frame = index => Animation.Of(status, index).Layers(creature);
        Width = Height = side;
        Opacity = status is AgentStatus.Idle or AgentStatus.Unknown ? 0.55 : 1;
        IsHitTestVisible = false;
        RenderOptions.SetEdgeMode(this, EdgeMode.Aliased);
        if (since != null) IsVisibleChanged += (_, _) => Follow();
    }

    void Follow()
    {
        moving.Remove(this);
        if (IsVisible && step() != null) moving.Add(this);
        if (moving.Count == 0) clock.Stop();
        else if (!clock.IsEnabled)
        {
            clock.Interval = UntilNextStep();
            clock.Start();
        }
    }

    static DispatcherTimer Clock()
    {
        // Priorité du dessin : pendant que la fenêtre clignote, un minuteur ordinaire prendrait du retard.
        var timer = new DispatcherTimer(DispatcherPriority.Render);
        timer.Tick += (_, _) =>
        {
            timer.Interval = UntilNextStep();
            foreach (var face in moving.ToList())
            {
                face.InvalidateVisual();
                face.Follow();
            }
        };
        return timer;
    }

    /// Recalé sur l'heure à chaque fois : un minuteur régulier finirait par sauter des images.
    static TimeSpan UntilNextStep() =>
        TimeSpan.FromMilliseconds(Animation.StepMilliseconds - DateTimeOffset.Now.ToUnixTimeMilliseconds() % Animation.StepMilliseconds + 5);

    protected override void OnRender(DrawingContext context)
    {
        // Des cases d'un nombre entier de pixels, pour qu'elles aient toutes la même taille.
        var scale = VisualTreeHelper.GetDpi(this).DpiScaleX;
        var cell = Math.Max(1, Math.Floor(side * scale / 14)) / scale;
        var margin = Math.Round((side - 14 * cell) / 2 * scale) / scale;
        var layers = step() is { } index ? frame(index) : still;
        foreach (var layer in layers)
            for (var y = 0; y < layer.Length; y++)
                for (var x = 0; x < layer[y].Length; x++)
                {
                    if (BrushOf(layer[y][x]) is not { } brush) continue;
                    var square = new Rect(margin + x * cell, margin + y * cell, cell, cell);
                    context.DrawRectangle(brush, null, square);
                    if (layer == layers[0] && IsShaded(layer, x, y)) context.DrawRectangle(Shade, null, square);
                }
    }

    /// La lumière vient d'en haut à gauche : le bord droit et le dessous du corps sont dans l'ombre.
    static bool IsShaded(string[] body, int x, int y) =>
        y > 3 && (x == 13 || body[y][x + 1] == '.' || y == body.Length - 1 || body[y + 1][x] == '.');

    static Brush Lighter(Brush brush)
    {
        var lighter = new SolidColorBrush(((SolidColorBrush)brush).Color * 0.6f + Colors.White * 0.4f);
        lighter.Freeze();
        return lighter;
    }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi) => InvalidateVisual();

    Brush? BrushOf(char character) => character switch
    {
        '#' => color, 'L' => Leaf, 'R' => Petal, 'Y' => Heart, 'o' => Ink, 'M' => Mark,
        'W' => Theme.White, 'C' => Crimson, 'N' => Navy, 'B' => Brown, 'K' => Cream, 'T' => Terracotta, 'H' => light, _ => null,
    };
}
