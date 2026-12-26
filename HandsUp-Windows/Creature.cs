using System.Windows;
using System.Windows.Media;

namespace HandsUp;

/// Les personnages : un par projet. La plante sur leur tête suit l'état de l'agent. Chacun est une
/// tête et un corps, sur une grille de 14 × 14 cases ; `Face` ajoute les bras, les yeux et la bouche.
/// Pour en ajouter un, garder pleines les colonnes 3 à 10 des lignes 5 à 9 (la place du visage) et
/// vide le coin en haut à gauche (la place de « ! » et « ? »).
///
/// `#` la couleur de l'agent, `L` feuille, `R` pétale, `Y` cœur de fleur, `.` rien.
sealed record Creature(string Id, string Name, Creature.Plant Head, string[] Body)
{
    public sealed record Plant(string[] Growing, string[] Flowering, string[] Wilted);

    static readonly Plant Sprout = new(
        ["......LL......", ".....LL.......", "......L......."],
        [".....R.R......", "......Y.......", ".....RLR......"],
        ["..............", ".....LLL......", "......L.L....."]);

    static readonly Plant Leaves = new(
        ["....L..L..L...", "....LL.L.LL...", ".....LLLL....."],
        ["...R.R..R.R...", "....Y.LL.Y....", "...RLRLLRLR..."],
        ["..............", "...LL....LL...", "....LLLLLL...."]);

    public static readonly Creature[] All =
    [
        new("Sprout Ghost", "Fantôme", Sprout, [
            "....######....", "...########...", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..##########..", "..##########..", "..##.####.##..", "..#...##...#.."]),
        new("Sprout", "Pousse", Sprout, [
            "...########...", "..##########..", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..##########..", "...########...", "...##....##...", ".............."]),
        new("Plant Spirit", "Esprit des plantes", Sprout, [
            "....######....", "...########...", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..#########...", "...#######....", ".....####.....", ".......##....."]),
        new("Jelly", "Gelée", Sprout, [
            "....######....", "...########...", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..##########..", ".############.", ".############.", ".............."]),
        new("Turnip", "Navet", Leaves, [
            "...########...", "..##########..", "..##########..", "..##########..", "..##########..", "..##########..",
            "...########...", "....######....", ".....####.....", "......##......", "......#......."]),
    ];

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

/// Un personnage dans la pose qui correspond à l'état de l'agent.
sealed class Face : FrameworkElement
{
    public const double Side = 35;
    static readonly Brush Leaf = Theme.Solid(0x66B34D), Petal = Theme.Solid(0xF0617A), Heart = Theme.Solid(0xFFD44D),
        Ink = Theme.Solid(0x1F1F1F), Mark = Theme.Solid(0xFF9500);

    readonly string[][] layers;
    readonly Brush color;
    readonly double side;

    /// `awaiting` : a répondu, des tâches tournent encore. Une main levée.
    public Face(Creature creature, Brush color, AgentStatus status, bool awaiting = false, double side = Side)
    {
        this.color = color;
        this.side = side;
        layers = [creature.Pixels(awaiting ? AgentStatus.Working : status), Pose(status, awaiting)];
        Width = Height = side;
        Opacity = status is AgentStatus.Idle or AgentStatus.Unknown ? 0.55 : 1;
        IsHitTestVisible = false;
        RenderOptions.SetEdgeMode(this, EdgeMode.Aliased);
    }

    protected override void OnRender(DrawingContext context)
    {
        // Des cases d'un nombre entier de pixels, pour qu'elles aient toutes la même taille.
        var scale = VisualTreeHelper.GetDpi(this).DpiScaleX;
        var cell = Math.Max(1, Math.Floor(side * scale / 14)) / scale;
        var margin = Math.Round((side - 14 * cell) / 2 * scale) / scale;
        foreach (var layer in layers)
            for (var y = 0; y < layer.Length; y++)
                for (var x = 0; x < layer[y].Length; x++)
                    if (BrushOf(layer[y][x]) is { } brush)
                        context.DrawRectangle(brush, null, new Rect(margin + x * cell, margin + y * cell, cell, cell));
    }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi) => InvalidateVisual();

    Brush? BrushOf(char character) => character switch
    {
        '#' => color, 'L' => Leaf, 'R' => Petal, 'Y' => Heart, 'o' => Ink, 'M' => Mark, _ => null,
    };

    /// Bras (`#`), yeux et bouche (`o`), joues (`R`) et signe (`M`), dessinés par-dessus le corps.
    static string[] Pose(AgentStatus status, bool awaiting) => awaiting
        ?
        [
            "", "", "",
            ".............#",
            ".............#",
            "............##",
            "....o....o....",
            "....o....o....",
            ".#............",
            "#....o..o.....",
            "......oo......",
        ]
        : status switch
        {
            AgentStatus.Working =>
            [
                "", "", "", "", "", "", "",
                ".#..o....o..#.",
                "#...o....o...#",
            ],
            AgentStatus.NeedsApproval =>
            [
                "M.............",
                "M.............",
                "M.............",
                ".............#",
                "M............#",
                "............##",
                "....oo..oo....",
                "....oo..oo....",
                "",
                "......oo......",
                "......oo......",
            ],
            AgentStatus.Asking =>
            [
                "MM............",
                "..M...........",
                ".M............",
                ".............#",
                "M............#",
                ".........o..##",
                "....o....o....",
                "....o.........",
                "",
                "......oo......",
            ],
            AgentStatus.Done =>
            [
                "", "", "",
                "#............#",
                "#............#",
                "##..........##",
                "....o....o....",
                "...o.o..o.o...",
                "...R......R...",
                ".....oooo.....",
                "......oo......",
            ],
            _ =>
            [
                "", "", "", "", "", "", "",
                "...ooo..ooo...",
                ".#..........#.",
                "#............#",
            ],
        };
}
