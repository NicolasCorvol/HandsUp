using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Windows.Media;
using Microsoft.Win32;

namespace HandsUp;

/// Les couleurs, selon le thème clair ou sombre de Windows, et les quelques éléments communs.
static class Theme
{
    public static bool Dark { get; private set; }
    public static Brush Panel = null!, Edge = null!, Text = null!, Secondary = null!, Tertiary = null!, Line = null!, Fill = null!,
        Hover = null!, Alert = null!, AlertFill = null!, Accent = null!, Sleep = null!;
    public static readonly Brush Orange = Solid(0xD96F00), Indigo = Solid(0x5856D6), Red = Solid(0xE5484D), White = Solid(0xFFFFFF);
    static readonly FontFamily Icons = new("Segoe Fluent Icons, Segoe MDL2 Assets");
    static ResourceDictionary? menuStyle;

    static Theme() => Refresh();

    public static void Refresh()
    {
        Dark = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0;
        Panel = Solid(Dark ? 0x2B2B2D : 0xF7F7F8);
        Edge = Solid(Dark ? 0x48484B : 0xD6D6DA);
        Text = Solid(Dark ? 0xF2F2F4 : 0x1C1C1E);
        Secondary = Solid(Dark ? 0xACACB2 : 0x5F5F66);
        Tertiary = Solid(Dark ? 0x8C8C93 : 0x77777E);
        Line = Solid(Dark ? 0x444447 : 0xDCDCE0);
        Fill = Solid(Dark ? 0x3E3E42 : 0xE6E6EA);
        Hover = Solid(Dark ? 0x39393C : 0xEBEBEE);
        Alert = Solid(Dark ? 0xFF9F2E : 0xB85500);
        AlertFill = Solid(Dark ? 0x3D342A : 0xFBEFE2);
        Accent = Solid(Dark ? 0x4CA3FF : 0x0A74E0);
        Sleep = Solid(Dark ? 0x9C9AF5 : 0x5856D6);
        menuStyle = null;
    }

    public static Brush Solid(int rgb)
    {
        var brush = new SolidColorBrush(Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb));
        brush.Freeze();
        return brush;
    }

    public static TextBlock Label(string text, double size, Brush brush, bool bold = false) => new()
    {
        Text = text, FontSize = size, Foreground = brush, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center,
    };

    public static TextBlock Icon(string glyph, double size, Brush brush) => new()
    {
        Text = glyph, FontFamily = Icons, FontSize = size, Foreground = brush,
        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
    };

    /// Un bouton sans décor, qui s'éclaire au survol. `Tag` porte l'arrondi des coins.
    static readonly ControlTemplate Flat = (ControlTemplate)XamlReader.Parse("""
        <ControlTemplate TargetType="Button" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
          <Border Background="{TemplateBinding Background}" CornerRadius="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}">
            <Border x:Name="Over" Background="Transparent" CornerRadius="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            </Border>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Over" Property="Background" Value="#17808080"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="Over" Property="Background" Value="#33808080"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """);

    public static Button Button(UIElement content, Action click, string name, double radius = 6, Brush? fill = null)
    {
        var button = new Button
        {
            Template = Flat, Content = content, Background = fill ?? Brushes.Transparent, Tag = new CornerRadius(radius), Focusable = false,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetName(button, name);
        button.Click += (_, _) => click();
        return button;
    }

    /// L'infobulle de WPF reste blanche même en thème sombre.
    public static Style ToolTipStyle()
    {
        var style = new Style(typeof(ToolTip));
        style.Setters.Add(new Setter(Control.BackgroundProperty, Fill));
        style.Setters.Add(new Setter(Control.ForegroundProperty, Text));
        style.Setters.Add(new Setter(Control.BorderBrushProperty, Edge));
        return style;
    }

    /// Menus dans le style de Windows 11.
    public static ContextMenu Menu()
    {
        menuStyle ??= new ResourceDictionary
        {
            Source = new Uri($"pack://application:,,,/PresentationFramework.Fluent;component/Themes/Fluent.{(Dark ? "Dark" : "Light")}.xaml"),
        };
        var menu = new ContextMenu();
        menu.Resources.MergedDictionaries.Add(menuStyle);
        return menu;
    }

    public static MenuItem Add(this ItemsControl menu, string text, Action? click = null, bool? check = null, object? icon = null)
    {
        // Le style Fluent ne dessine pas la coche d'un élément non cochable : elle prend la place de l'icône.
        var item = new MenuItem { Header = text.Replace("_", "__"), IsChecked = check == true, Icon = check == true ? Icon("\uE73E", 12, Text) : icon };
        if (click != null) item.Click += (_, _) => click();
        menu.Items.Add(item);
        return item;
    }
}
