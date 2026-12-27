using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace HandsUp;

/// Une pluie de confettis de deux secondes, par-dessus la fenêtre. Elle laisse passer les clics et
/// n'a pas de minuteur : l'animation de WPF s'arrête d'elle-même, puis `finished` retire l'élément.
sealed class Confetti : FrameworkElement
{
    static readonly DependencyProperty ProgressProperty = DependencyProperty.Register("Progress", typeof(double), typeof(Confetti),
        new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender));

    readonly List<(double X, double Delay, double Sway, double Turns, double Size, Brush Brush)> pieces = [];

    public Confetti(Action finished)
    {
        IsHitTestVisible = false;
        ClipToBounds = true;
        for (var index = 0; index < 70; index++)
            pieces.Add((Random.Shared.NextDouble(), Random.Shared.NextDouble() * 0.4, Random.Shared.NextDouble() * 24 - 12, Random.Shared.NextDouble() * 4 - 2,
                        4 + Random.Shared.NextDouble() * 3, AgentColor.All[index % AgentColor.All.Length].Brush));
        var fall = new DoubleAnimation(0, 1, TimeSpan.FromSeconds(2));
        Timeline.SetDesiredFrameRate(fall, 30);
        fall.Completed += (_, _) => finished();
        Loaded += (_, _) => BeginAnimation(ProgressProperty, fall);
    }

    protected override void OnRender(DrawingContext context)
    {
        var progress = (double)GetValue(ProgressProperty);
        foreach (var (x, delay, sway, turns, size, brush) in pieces)
        {
            var fall = (progress - delay) / 0.6;
            if (fall is <= 0 or >= 1) continue;
            var center = new Point(x * ActualWidth + sway * Math.Sin(fall * 2 * Math.PI), fall * (ActualHeight + size) - size / 2);
            context.PushTransform(new RotateTransform(turns * 360 * fall, center.X, center.Y));
            context.DrawRectangle(brush, null, new Rect(center.X - size / 2, center.Y - size / 3, size, size / 1.5));
            context.Pop();
        }
    }
}
