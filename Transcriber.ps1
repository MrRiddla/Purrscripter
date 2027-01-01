# Drag-and-drop window for worker.py. Files dropped on the shortcut arrive in $args.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type @'
using System.ComponentModel;
namespace Transcriber {
    public class Row : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        string status = "Waiting", captures = "", tip = "";
        void Changed(string name) { if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(name)); }
        public string Name { get; set; }
        public string FilePath { get; set; }
        public object Review { get; set; }
        public string ListLog { get; set; }
        public string Job { get; set; }
        public string Output { get; set; }
        public string Status { get { return status; } set { status = value; Changed("Status"); Move(value); } }
        // How full this file's bar is, in pixels out of 126. "Stopped" keeps the point it reached.
        public double Fill { get; private set; }
        // Being worked on right now, and being gone over a second time. Both change how the bar looks.
        public bool Busy { get; private set; }
        public bool Again { get; private set; }
        void Move(string value) {
            Again = value.StartsWith("Re-reading");
            Busy = Again || value == "Starting" || value == "Checking" || value.StartsWith("Reading") || value.EndsWith("%");
            Changed("Busy"); Changed("Again");
            double percent;
            if (value == "Done" || value == "Failed") percent = 100;
            else if (value == "Waiting" || value == "Starting") percent = 0;
            else if (!value.EndsWith("%") || !double.TryParse(value.TrimEnd('%').Substring(value.LastIndexOf(' ') + 1), out percent)) return;
            Fill = System.Math.Max(0, System.Math.Min(100, percent)) * 1.26;
            Changed("Fill");
        }
        public bool ShotsOnly { get; set; }
        public bool IsDocument { get; set; }
        public int Drop { get; set; }          // files dropped together share a number
        public bool WantSrt { get; set; }
        public int Added { get; set; }
        public double Bytes { get; set; }
        public double Seconds { get; set; }
        public string Folder { get; set; }
        public string Details { get; set; }
        public string Captures { get { return captures; } set { captures = value; Changed("Captures"); } }
        public string Tip { get { return tip; } set { tip = value; Changed("Tip"); } }
    }
}
'@

# Colors and control styles shared by the main window and the naming window.
$styles = @'
<SolidColorBrush x:Key="Canvas" Color="#181E42"/>
<SolidColorBrush x:Key="Surface" Color="#202854"/>
<SolidColorBrush x:Key="Line" Color="#343D6E"/>
<SolidColorBrush x:Key="Cream" Color="#FCE3B6"/>
<SolidColorBrush x:Key="Ink" Color="#F4F6FF"/>
<SolidColorBrush x:Key="Muted" Color="#AAB0CC"/>

<Style TargetType="ToolTip">
  <Setter Property="Background" Value="#202854"/><Setter Property="Foreground" Value="#F4F6FF"/><Setter Property="BorderBrush" Value="#343D6E"/>
</Style>
<Style TargetType="ScrollBar">
  <Setter Property="Width" Value="8"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="ScrollBar">
        <Track x:Name="PART_Track" IsDirectionReversed="True">
          <Track.Thumb>
            <Thumb>
              <Thumb.Template>
                <ControlTemplate TargetType="Thumb"><Border Background="#66B87A56" CornerRadius="4"/></ControlTemplate>
              </Thumb.Template>
            </Thumb>
          </Track.Thumb>
        </Track>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style TargetType="TextBox">
  <Setter Property="Foreground" Value="#F4F6FF"/><Setter Property="CaretBrush" Value="#FCE3B6"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="TextBox">
        <Border Background="#181E42" BorderBrush="#4A548A" BorderThickness="1" CornerRadius="12" Padding="8,0">
          <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center"/>
        </Border>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>

<Style x:Key="Card" TargetType="Border">
  <Setter Property="Background" Value="{StaticResource Surface}"/>
  <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
  <Setter Property="BorderThickness" Value="1"/>
  <Setter Property="CornerRadius" Value="18"/>
</Style>

<Style TargetType="Button">
  <Setter Property="Background" Value="Transparent"/>
  <Setter Property="Foreground" Value="{StaticResource Ink}"/>
  <Setter Property="BorderBrush" Value="#4A548A"/>
  <Setter Property="Height" Value="36"/>
  <Setter Property="Padding" Value="18,0"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Grid>
          <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="16"/>
          <Border x:Name="Shade" Background="#B87A56" Opacity="0" CornerRadius="16"/>
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}"/>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Shade" Property="Opacity" Value="0.25"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="Shade" Property="Opacity" Value="0.45"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
  <Setter Property="Background" Value="{StaticResource Cream}"/>
  <Setter Property="BorderBrush" Value="{StaticResource Cream}"/>
  <Setter Property="Foreground" Value="{StaticResource Canvas}"/>
  <Setter Property="FontWeight" Value="SemiBold"/>
  <Setter Property="MinWidth" Value="120"/>
</Style>

<!-- A check box drawn as an on/off switch. -->
<Style TargetType="CheckBox">
  <Setter Property="Foreground" Value="{StaticResource Ink}"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="VerticalAlignment" Value="Center"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Track" Width="36" Height="20" CornerRadius="10" Background="#4A548A">
            <Ellipse x:Name="Knob" Width="14" Height="14" Fill="#FCE3B6" HorizontalAlignment="Left" Margin="3,0"/>
          </Border>
          <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Track" Property="Background" Value="#B87A56"/>
            <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>

<Style TargetType="ComboBoxItem">
  <Setter Property="Padding" Value="12,7"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="Back" Background="Transparent" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ContentPresenter/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Back" Property="Background" Value="#40B87A56"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style TargetType="ComboBox">
  <Setter Property="Foreground" Value="{StaticResource Ink}"/>
  <Setter Property="Height" Value="34"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Focusable="False" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
            <ToggleButton.Template>
              <ControlTemplate TargetType="ToggleButton">
                <Border Background="#181E42" BorderBrush="#4A548A" BorderThickness="1" CornerRadius="14">
                  <Path Data="M0,0 L4,4 L8,0" Stroke="#AAB0CC" StrokeThickness="1.5" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
                </Border>
              </ControlTemplate>
            </ToggleButton.Template>
          </ToggleButton>
          <Border x:Name="Lit" Background="#66B87A56" BorderBrush="#FCE3B6" BorderThickness="1" CornerRadius="14" IsHitTestVisible="False" Visibility="Collapsed"/>
          <ContentPresenter IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" Margin="12,0,30,0" VerticalAlignment="Center"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False">
            <Border Background="#202854" BorderBrush="#4A548A" BorderThickness="1" CornerRadius="14" Padding="4" Margin="0,4,0,0"
                    MinWidth="{TemplateBinding ActualWidth}" MaxHeight="260">
              <ScrollViewer><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
          <Trigger Property="Tag" Value="on"><Setter TargetName="Lit" Property="Visibility" Value="Visible"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@

function New-Window([string]$attributes, [string]$body) {
    [xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        $attributes Background="#181E42" Foreground="#F4F6FF" FontFamily="Segoe UI" FontSize="13.5"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>$styles</Window.Resources>
  $body
</Window>
"@
    [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
}

$main = @'
<Grid Margin="24,20,24,20">
  <Grid.RowDefinitions>
    <RowDefinition Height="Auto"/>
    <RowDefinition Height="Auto"/>
    <RowDefinition Height="*"/>
    <RowDefinition Height="Auto"/>
  </Grid.RowDefinitions>

  <DockPanel Margin="0,0,0,16">
    <Button x:Name="RunList" DockPanel.Dock="Right" VerticalAlignment="Center" Content="Run a list..."/>
    <Button x:Name="BuildList" DockPanel.Dock="Right" VerticalAlignment="Center" Content="Build a list..." Margin="0,0,8,0" ToolTip="A prompt that has your AI assistant make the list file"/>
    <StackPanel x:Name="TabStrip" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,24,0">
      <Button x:Name="TabNew" Content="New job" Background="#66B87A56" Margin="0,0,8,0"/>
      <Button x:Name="TabResume" Content="Resume"/>
    </StackPanel>
    <Button x:Name="About" DockPanel.Dock="Left" Width="52" Height="52" Margin="0,0,14,0" ToolTip="About Purrscripter">
      <Button.Template>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Ring" Background="Transparent">
            <Image x:Name="Logo" Source="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" RenderOptions.BitmapScalingMode="HighQuality"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="Opacity" Value="0.8"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Button.Template>
    </Button>
    <StackPanel VerticalAlignment="Center">
      <TextBlock Text="P&#x200A;u&#x200A;r&#x200A;r&#x200A;s&#x200A;c&#x200A;r&#x200A;i&#x200A;p&#x200A;t&#x200A;e&#x200A;r" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="25" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
      <TextBlock Text="T R A N S C R I P T I O N   A P P" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="11" Foreground="{StaticResource Muted}"/>
    </StackPanel>
  </DockPanel>

  <Border Grid.Row="1" Style="{StaticResource Card}" Padding="16,12,16,4" Margin="0,0,0,14">
    <DockPanel>
    <Border DockPanel.Dock="Right" BorderBrush="{StaticResource Line}" BorderThickness="1,0,0,0" Margin="4,0,0,8" Padding="16,0,0,0" Width="232">
      <StackPanel>
        <TextBlock Text="Document names start with" Foreground="{StaticResource Muted}" Margin="0,0,0,6"/>
        <TextBox x:Name="DocPrefix" Height="34" Margin="0,0,0,8" ToolTip="Type anything, or fill it from the choices below"/>
        <ComboBox x:Name="DocNameStyle" Margin="0,0,0,8" ToolTip="What goes in front of the file name"/>
        <DockPanel x:Name="DocNameMine" Margin="0,0,0,8">
          <TextBlock Text="My text" Width="84" VerticalAlignment="Center" Foreground="{StaticResource Muted}"/>
          <TextBox x:Name="DocNameText" Height="34"/>
        </DockPanel>
        <DockPanel x:Name="DocNameCount" Margin="0,0,0,8">
          <TextBlock Text="Next number" Width="84" VerticalAlignment="Center" Foreground="{StaticResource Muted}"/>
          <TextBox x:Name="DocNameNext" Height="34"/>
        </DockPanel>
        <CheckBox x:Name="DocNameOnly" Content="Replace the file's name" Height="34" Margin="0,0,0,8" ToolTip="The new files are named with this text alone. Needs a date or a number. Earlier output is never replaced; repeats get _2."/>
        <Button x:Name="DocNameSave" Content="Save as default" Height="34" ToolTip="Start with these naming choices every time"/>
      </StackPanel>
    </Border>
    <StackPanel>
    <DockPanel>
    <Image x:Name="VideoIcon" DockPanel.Dock="Left" Width="34" Height="34" Margin="0,0,14,8" VerticalAlignment="Top" RenderOptions.BitmapScalingMode="HighQuality" ToolTip="Videos and audio recordings"/>
    <WrapPanel>
      <StackPanel Orientation="Horizontal" Margin="0,0,20,8">
        <TextBlock Text="Screen captures" VerticalAlignment="Center" Foreground="{StaticResource Muted}" Margin="0,0,10,0"/>
        <ComboBox x:Name="Choice" Width="180"/>
      </StackPanel>
      <StackPanel Orientation="Horizontal" Margin="0,0,20,8">
        <CheckBox x:Name="Labels" Content="Label speakers"/>
        <TextBlock Text="People" VerticalAlignment="Center" Foreground="{StaticResource Muted}" Margin="12,0,8,0"/>
        <ComboBox x:Name="People" Width="88" IsEnabled="False"/>
      </StackPanel>
      <CheckBox x:Name="Paragraphs" Content="Paragraphs" Height="34" Margin="0,0,20,8"/>
      <CheckBox x:Name="Subtitles" Content="Subtitle file (.srt)" Height="34" Margin="0,0,20,8"/>
      <CheckBox x:Name="Cues" Content="Review [?]" Height="34" Margin="0,0,20,8" ToolTip="Mark unsure words as (unclear: ...) and offer to fix them when the run is done"/>
      <StackPanel Orientation="Horizontal" Margin="0,0,0,8">
        <TextBlock Text="Sort" VerticalAlignment="Center" Foreground="{StaticResource Muted}" Margin="0,0,10,0"/>
        <ComboBox x:Name="SortBy" Width="170" Margin="0,0,14,0"/>
        <CheckBox x:Name="ByFolder" Content="Group by folder" Height="34" Margin="0,0,20,0"/>
        <CheckBox x:Name="HideDoneBox" Content="Filter Done" Height="34" ToolTip="Hide finished files. Nothing is removed."/>
      </StackPanel>
    </WrapPanel>
    </DockPanel>
    <Border BorderBrush="{StaticResource Line}" BorderThickness="0,1,0,0" Margin="0,2,0,8"/>
    <DockPanel>
      <Image x:Name="DocIcon" DockPanel.Dock="Left" Width="34" Height="34" Margin="0,0,14,8" VerticalAlignment="Top" RenderOptions.BitmapScalingMode="HighQuality" ToolTip="PDFs and pictures of documents"/>
      <WrapPanel>
        <CheckBox x:Name="DocClean" Content="Clean up" IsChecked="True" Height="34" Margin="0,0,20,8" ToolTip="White paper, no shadows, ink kept"/>
        <CheckBox x:Name="DocDeskew" Content="Deskew" IsChecked="True" Height="34" Margin="0,0,20,8" ToolTip="Straighten crooked pages and flatten curled ones in photos"/>
        <CheckBox x:Name="DocJoin" Content="Join photos" IsChecked="True" Height="34" Margin="0,0,20,8" ToolTip="Pictures dropped in together become one PDF. Split it later from Resume, Documents."/>
        <CheckBox x:Name="DocMarkdown" Content="Markdown" Height="34" Margin="0,0,20,8" ToolTip="A text copy to give an AI assistant, made beside the PDF"/>
        <CheckBox x:Name="DocJson" Content="JSON" Height="34" Margin="0,0,20,8" ToolTip="Every line with its score and place on the page"/>
        <CheckBox x:Name="DocUnderscores" Content="Underscore names" Height="34" Margin="0,0,20,8"/>
        <CheckBox x:Name="DocReplace" Content="Replace earlier output" Height="34" Margin="0,0,20,8" ToolTip="On: the earlier files go to the Recycle Bin. Off: the new ones get _2."/>
        <CheckBox x:Name="DocLog" Content="Log" Height="34" Margin="0,0,0,8" ToolTip="Keeps scores and corrections on this computer. Copy it for Claude from Resume, Documents."/>
      </WrapPanel>
    </DockPanel>
    </StackPanel>
    </DockPanel>
  </Border>

  <Border Grid.Row="2" Style="{StaticResource Card}" Padding="6">
    <Grid>
      <ListView x:Name="List" BorderThickness="0" Background="Transparent" SelectionMode="Extended"
                ScrollViewer.HorizontalScrollBarVisibility="Disabled">
        <ListView.Resources>
          <Style TargetType="GridViewColumnHeader">
            <Setter Property="Template">
              <Setter.Value>
                <ControlTemplate TargetType="GridViewColumnHeader">
                  <Border BorderBrush="#343D6E" BorderThickness="0,0,0,1" Padding="12,6,12,8">
                    <TextBlock Text="{TemplateBinding Content}" Foreground="#AAB0CC" FontSize="12" FontWeight="SemiBold"/>
                  </Border>
                </ControlTemplate>
              </Setter.Value>
            </Setter>
          </Style>
        </ListView.Resources>
        <ListView.GroupStyle>
          <GroupStyle>
            <GroupStyle.HeaderTemplate>
              <DataTemplate><TextBlock Text="{Binding Name}" Foreground="#FCE3B6" FontSize="12.5" FontWeight="SemiBold" Margin="10,10,0,2"/></DataTemplate>
            </GroupStyle.HeaderTemplate>
          </GroupStyle>
        </ListView.GroupStyle>
        <ListView.ItemContainerStyle>
          <Style TargetType="ListViewItem">
            <Setter Property="ToolTip" Value="{Binding Tip}"/>
            <Setter Property="Template">
              <Setter.Value>
                <ControlTemplate TargetType="ListViewItem">
                  <Border x:Name="Back" Background="Transparent" CornerRadius="12" Padding="6,7" Margin="0,2,0,0">
                    <GridViewRowPresenter VerticalAlignment="Center"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="#26B87A56"/></Trigger>
                    <Trigger Property="IsSelected" Value="True"><Setter TargetName="Back" Property="Background" Value="#4DB87A56"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Setter.Value>
            </Setter>
          </Style>
        </ListView.ItemContainerStyle>
        <ListView.View>
          <GridView AllowsColumnReorder="False">
            <GridViewColumn Header="FILE" Width="470">
              <GridViewColumn.CellTemplate>
                <DataTemplate>
                  <StackPanel>
                    <TextBlock Text="{Binding Name}" Foreground="#F4F6FF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding Details}" Foreground="#AAB0CC" FontSize="12" TextWrapping="Wrap"/>
                  </StackPanel>
                </DataTemplate>
              </GridViewColumn.CellTemplate>
            </GridViewColumn>
            <GridViewColumn Header="STATUS" Width="150">
              <GridViewColumn.CellTemplate>
                <DataTemplate>
                  <Grid Width="126" Height="20" HorizontalAlignment="Left">
                    <Border x:Name="Track" Background="#1FF4F6FF" CornerRadius="10"/>
                    <Border x:Name="Pill" Background="#99F39A8B" CornerRadius="10" HorizontalAlignment="Left" Width="{Binding Fill}"/>
                    <TextBlock x:Name="Word" Text="{Binding Status}" Foreground="#F4F6FF" FontSize="12.5" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    <Image x:Name="Warn" Source="{DynamicResource WarnIcon}" Width="18" Height="18" Margin="4,0,0,0" HorizontalAlignment="Left" Visibility="Collapsed" RenderOptions.BitmapScalingMode="HighQuality"/>
                  </Grid>
                  <DataTemplate.Triggers>
                    <DataTrigger Binding="{Binding Busy}" Value="True">
                      <DataTrigger.EnterActions>
                        <BeginStoryboard x:Name="Pulse">
                          <Storyboard>
                            <DoubleAnimation Storyboard.TargetName="Word" Storyboard.TargetProperty="Opacity" From="1" To="0.35" Duration="0:0:0.8" AutoReverse="True" RepeatBehavior="Forever"/>
                          </Storyboard>
                        </BeginStoryboard>
                      </DataTrigger.EnterActions>
                      <DataTrigger.ExitActions><StopStoryboard BeginStoryboardName="Pulse"/></DataTrigger.ExitActions>
                    </DataTrigger>
                    <DataTrigger Binding="{Binding Again}" Value="True">
                      <Setter TargetName="Pill" Property="Background" Value="#B3D9962B"/><Setter TargetName="Track" Property="Background" Value="#59F2C14E"/>
                    </DataTrigger>
                    <DataTrigger Binding="{Binding Status}" Value="Waiting">
                      <Setter TargetName="Word" Property="Foreground" Value="#AAB0CC"/>
                    </DataTrigger>
                    <DataTrigger Binding="{Binding Status}" Value="Done">
                      <Setter TargetName="Pill" Property="Background" Value="#4D6FE0C8"/><Setter TargetName="Word" Property="Foreground" Value="#8BE9D6"/>
                    </DataTrigger>
                    <DataTrigger Binding="{Binding Status}" Value="Failed">
                      <Setter TargetName="Warn" Property="Visibility" Value="Visible"/><Setter TargetName="Pill" Property="Background" Value="#33FF6B6B"/><Setter TargetName="Word" Property="Foreground" Value="#FFB4B4"/>
                    </DataTrigger>
                    <DataTrigger Binding="{Binding Status}" Value="Stopped">
                      <Setter TargetName="Pill" Property="Background" Value="#40B87A56"/><Setter TargetName="Word" Property="Foreground" Value="#E7B894"/>
                    </DataTrigger>
                  </DataTemplate.Triggers>
                </DataTemplate>
              </GridViewColumn.CellTemplate>
            </GridViewColumn>
            <GridViewColumn Header="OPTIONS" Width="180">
              <GridViewColumn.CellTemplate>
                <DataTemplate><TextBlock Text="{Binding Captures}" Foreground="#AAB0CC"/></DataTemplate>
              </GridViewColumn.CellTemplate>
            </GridViewColumn>
          </GridView>
        </ListView.View>
      </ListView>

      <Grid x:Name="Empty" IsHitTestVisible="False" Margin="12,40,12,12">
        <Rectangle Stroke="#99B87A56" StrokeThickness="2" StrokeDashArray="5,4" RadiusX="16" RadiusY="16" Fill="#14B87A56"/>
        <DockPanel Margin="16">
          <TextBlock DockPanel.Dock="Bottom" HorizontalAlignment="Center" TextWrapping="Wrap" TextAlignment="Center" FontSize="15"
                     Foreground="{StaticResource Cream}" Text="Drop videos, recordings, PDFs, photos of documents or a .txt list here"/>
          <Image x:Name="Mascot" Margin="0,0,0,10" MaxHeight="250" RenderOptions.BitmapScalingMode="HighQuality"/>
        </DockPanel>
      </Grid>
    </Grid>
  </Border>

  <StackPanel Grid.Row="3" Margin="0,14,0,0">
    <ProgressBar x:Name="Bar" Height="6" Maximum="1000" Margin="0,0,0,12">
      <ProgressBar.Template>
        <ControlTemplate TargetType="ProgressBar">
          <Border x:Name="PART_Track" Background="#2B3466" CornerRadius="3">
            <Border x:Name="PART_Indicator" Background="#B87A56" CornerRadius="3" HorizontalAlignment="Left"/>
          </Border>
        </ControlTemplate>
      </ProgressBar.Template>
    </ProgressBar>
    <DockPanel>
      <Button x:Name="Start" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Start" IsEnabled="False"/>
      <Button x:Name="Stop" DockPanel.Dock="Right" Content="Stop" Margin="0,0,10,0" IsEnabled="False"/>
      <Button x:Name="Remove" DockPanel.Dock="Right" Content="Remove" Margin="0,0,10,0"/>
      <StackPanel x:Name="Wave" Orientation="Horizontal" Visibility="Collapsed" Margin="2,0,8,0" VerticalAlignment="Center">
        <Rectangle Width="4" Height="22" RadiusX="2" RadiusY="2" Margin="0,0,3,0" Fill="#F39A8B" RenderTransformOrigin="0.5,0.5">
          <Rectangle.RenderTransform><ScaleTransform ScaleY="0.3"/></Rectangle.RenderTransform>
          <Rectangle.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard>
            <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" From="0.25" To="1" Duration="0:0:0.45" AutoReverse="True" RepeatBehavior="Forever"/>
          </Storyboard></BeginStoryboard></EventTrigger></Rectangle.Triggers>
        </Rectangle>
        <Rectangle Width="4" Height="22" RadiusX="2" RadiusY="2" Margin="0,0,3,0" Fill="#F39A8B" RenderTransformOrigin="0.5,0.5">
          <Rectangle.RenderTransform><ScaleTransform ScaleY="0.3"/></Rectangle.RenderTransform>
          <Rectangle.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard>
            <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" From="0.25" To="1" Duration="0:0:0.31" AutoReverse="True" RepeatBehavior="Forever"/>
          </Storyboard></BeginStoryboard></EventTrigger></Rectangle.Triggers>
        </Rectangle>
        <Rectangle Width="4" Height="22" RadiusX="2" RadiusY="2" Margin="0,0,3,0" Fill="#F39A8B" RenderTransformOrigin="0.5,0.5">
          <Rectangle.RenderTransform><ScaleTransform ScaleY="0.3"/></Rectangle.RenderTransform>
          <Rectangle.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard>
            <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" From="0.25" To="1" Duration="0:0:0.55" AutoReverse="True" RepeatBehavior="Forever"/>
          </Storyboard></BeginStoryboard></EventTrigger></Rectangle.Triggers>
        </Rectangle>
        <Rectangle Width="4" Height="22" RadiusX="2" RadiusY="2" Margin="0,0,3,0" Fill="#F39A8B" RenderTransformOrigin="0.5,0.5">
          <Rectangle.RenderTransform><ScaleTransform ScaleY="0.3"/></Rectangle.RenderTransform>
          <Rectangle.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard>
            <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" From="0.25" To="1" Duration="0:0:0.38" AutoReverse="True" RepeatBehavior="Forever"/>
          </Storyboard></BeginStoryboard></EventTrigger></Rectangle.Triggers>
        </Rectangle>
        <Rectangle Width="4" Height="22" RadiusX="2" RadiusY="2" Margin="0,0,3,0" Fill="#F39A8B" RenderTransformOrigin="0.5,0.5">
          <Rectangle.RenderTransform><ScaleTransform ScaleY="0.3"/></Rectangle.RenderTransform>
          <Rectangle.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard>
            <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" From="0.25" To="1" Duration="0:0:0.5" AutoReverse="True" RepeatBehavior="Forever"/>
          </Storyboard></BeginStoryboard></EventTrigger></Rectangle.Triggers>
        </Rectangle>
      </StackPanel>
      <TextBlock x:Name="Status" Text="Ready." Foreground="{StaticResource Muted}" VerticalAlignment="Center"
                 TextTrimming="CharacterEllipsis" Margin="2,0,16,0"/>
    </DockPanel>
  </StackPanel>

  <!-- A dropped list: choose its files here before anything runs. The options above still apply. -->
  <DockPanel x:Name="PickView" Grid.Row="2" Grid.RowSpan="2" Margin="-1" Background="#181E42" Visibility="Collapsed">
    <StackPanel DockPanel.Dock="Top" Margin="2,0,0,8">
      <TextBlock Text="Choose files for this run" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="17" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
      <TextBlock Text="Files that already have a transcript start switched off. Switch one on to make a new transcript; the old one is kept." FontSize="12" Foreground="{StaticResource Muted}" TextWrapping="Wrap"/>
    </StackPanel>
    <StackPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <TextBlock x:Name="PickTotal" Margin="2,0,0,8" TextWrapping="Wrap"/>
      <DockPanel>
        <Button x:Name="PickGo" DockPanel.Dock="Right" Content="Start run" Style="{StaticResource Primary}" Margin="10,0,0,0"/>
        <Button x:Name="PickCancel" DockPanel.Dock="Right" Content="Cancel" Margin="10,0,0,0"/>
        <Button x:Name="PickAll" DockPanel.Dock="Left" Content="Select all" Margin="0,0,10,0"/>
        <Button x:Name="PickNone" DockPanel.Dock="Left" Content="Select none" HorizontalAlignment="Left"/>
      </DockPanel>
    </StackPanel>
    <Border Style="{StaticResource Card}" Padding="14,6,6,6">
      <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="PickFiles"/></ScrollViewer>
    </Border>
  </DockPanel>

  <!-- The Resume view covers the new-job view. -->
  <Grid x:Name="ResumeView" Margin="-3" Grid.Row="1" Grid.RowSpan="3" Background="#181E42" Visibility="Collapsed">
    <DockPanel>
      <WrapPanel x:Name="JobTabs" DockPanel.Dock="Top" Margin="0,0,0,6"/>
      <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" Margin="12,0,0,0">
          <TextBlock Text="Sort" VerticalAlignment="Center" Foreground="{StaticResource Muted}" Margin="0,0,10,0"/>
          <ComboBox x:Name="JobSortBy" Width="170" Margin="0,0,14,0"/>
          <CheckBox x:Name="JobByFolder" Content="Group by folder" Height="34" Margin="0,0,14,0"/>
          <CheckBox x:Name="JobHideDone" Content="Filter Done" Height="34" ToolTip="Hide finished files. Nothing is removed."/>
        </StackPanel>
        <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" Margin="0,0,14,0">
          <Button x:Name="HistoryVideos" Content="Videos" Margin="0,0,6,0"/>
          <Button x:Name="HistoryDocs" Content="Documents"/>
        </StackPanel>
        <TextBlock x:Name="JobTitle" TextWrapping="Wrap" VerticalAlignment="Center" Foreground="{StaticResource Cream}" Margin="2,0,0,0"/>
      </DockPanel>
      <DockPanel x:Name="DocActions" DockPanel.Dock="Bottom" Margin="0,12,0,0" Visibility="Collapsed">
        <Button x:Name="DocVerifyAll" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Verify" Margin="10,0,0,0"/>
        <Button x:Name="DocRunMissed" DockPanel.Dock="Right" Content="Run missed" Margin="10,0,0,0"/>
        <Image x:Name="DocCat" DockPanel.Dock="Right" Height="76" Margin="10,0,0,0" RenderOptions.BitmapScalingMode="HighQuality"/>
        <Button x:Name="DocCopyLog" DockPanel.Dock="Left" Content="Copy log for Claude" HorizontalAlignment="Left" ToolTip="Scores and corrections only. No file names and no document text."/>
      </DockPanel>
      <DockPanel x:Name="VideoActions" DockPanel.Dock="Bottom" Margin="0,12,0,0">
        <Button x:Name="RunMissed" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Run selected missed" Margin="10,0,0,0"/>
        <Button x:Name="JobSubtitles" DockPanel.Dock="Right" Content="Subtitles" Margin="10,0,0,0"/>
        <Button x:Name="JobNames" DockPanel.Dock="Right" Content="Speaker names" Margin="10,0,0,0"/>
        <ComboBox x:Name="JobChoice" DockPanel.Dock="Right" Width="172" Height="36" Margin="10,0,0,0" ToolTip="Screen captures"/>
        <Button x:Name="PickMissed" DockPanel.Dock="Left" Content="Select all missed" HorizontalAlignment="Left"/>
      </DockPanel>
      <TextBlock x:Name="JobTotals" DockPanel.Dock="Bottom" TextWrapping="Wrap" FontSize="12" Foreground="{StaticResource Muted}" Margin="4,8,0,0"/>
      <Border Style="{StaticResource Card}" Padding="10,8,6,8">
        <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="JobFiles"/></ScrollViewer>
      </Border>
    </DockPanel>
  </Grid>

  <!-- Shown for a few seconds when a batch finishes. It does not block anything. -->
  <Border x:Name="Toast" Grid.RowSpan="4" Visibility="Collapsed" Style="{StaticResource Card}" BorderBrush="#B87A56" Padding="12,10,20,10"
          HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,0,62" Cursor="Hand">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="ToastMascot" Width="86" Height="82" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="ToastTitle" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="17" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
        <TextBlock x:Name="ToastText" Foreground="{StaticResource Muted}"/>
      </StackPanel>
    </StackPanel>
  </Border>
</Grid>
'@

$window = New-Window 'Title="Purrscripter" Width="1140" Height="700" MinWidth="960" MinHeight="600" AllowDrop="True" WindowStartupLocation="CenterScreen"' $main
foreach ($name in 'VideoIcon', 'DocIcon', 'DocClean', 'DocDeskew', 'DocJoin', 'DocMarkdown', 'DocJson', 'DocPrefix', 'DocNameStyle', 'DocNameMine', 'DocNameText', 'DocNameCount', 'DocNameNext', 'DocNameOnly', 'DocNameSave', 'DocUnderscores', 'DocReplace', 'DocLog', 'HistoryVideos', 'HistoryDocs', 'DocActions', 'VideoActions', 'DocVerifyAll', 'DocRunMissed', 'DocCopyLog', 'DocCat', 'BuildList', 'RunList', 'TabStrip', 'TabNew', 'TabResume', 'ResumeView', 'JobTabs', 'JobTitle', 'JobFiles', 'JobChoice', 'SortBy', 'ByFolder', 'JobSortBy', 'JobByFolder', 'HideDoneBox', 'JobHideDone', 'JobTotals', 'RunMissed', 'JobSubtitles', 'JobNames', 'PickMissed', 'PickView', 'PickFiles', 'PickTotal', 'PickGo', 'PickCancel', 'PickAll', 'PickNone', 'About', 'Mascot', 'Wave', 'Toast', 'ToastMascot', 'ToastTitle', 'ToastText', 'Choice', 'Labels', 'People', 'Paragraphs', 'Subtitles', 'Cues', 'List', 'Empty', 'Bar', 'Start', 'Stop', 'Remove', 'Status') {
    Set-Variable -Name $name -Value $window.FindName($name) -Scope Script
}
$assets = Join-Path $PSScriptRoot 'assets'
function Get-Picture([string]$file) { New-Object Windows.Media.Imaging.BitmapImage([uri](Join-Path $assets $file)) }
$about.Tag = Get-Picture 'icon.png'
$mascot.Source = Get-Picture 'purr-mascot.png'
$toastMascot.Source = $mascot.Source
$docIcon.Source = Get-Picture 'document-icon.png'
$docCat.Source = Get-Picture 'mascot-documents.png'
$videoIcon.Source = Get-Picture 'video-icon.png'
$script:warnIcon = Get-Picture 'warning-icon.png'
$window.Resources['WarnIcon'] = $script:warnIcon.PSObject.BaseObject      # the list cannot use PowerShell's wrapper
$script:icon = [Windows.Media.Imaging.BitmapFrame]::Create([uri](Join-Path $assets 'purrscripter.ico'))
$window.Icon = $script:icon
$script:chime = New-Object System.Media.SoundPlayer (Join-Path $assets 'chime.wav')
$script:dropSound = New-Object System.Media.SoundPlayer (Join-Path $assets 'drop.wav')
$script:failed = 0
$toastTimer = New-Object System.Windows.Threading.DispatcherTimer
$toastTimer.Interval = [TimeSpan]::FromSeconds(7)
$toastTimer.Add_Tick({ $toastTimer.Stop(); $toast.Visibility = 'Collapsed' })
$toast.Add_MouseLeftButtonUp({ $toast.Visibility = 'Collapsed' })

# A navy title bar, and our own taskbar button instead of PowerShell's.
$native = Add-Type -Name Native -Namespace Purrscripter -PassThru -MemberDefinition '
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr window, int attribute, ref int value, int size);
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
[DllImport("kernel32.dll")] public static extern int SetThreadExecutionState(int flags);
'
[void]$native::SetCurrentProcessExplicitAppUserModelID('Purrscripter')
function Set-TitleBar($target) {
    $handle = (New-Object Windows.Interop.WindowInteropHelper $target).Handle
    # 20 = dark mode, 35 = caption color (written blue, green, red).
    foreach ($pair in @(@(20, 1), @(35, 0x421E18))) {
        $value = [int]$pair[1]
        [void]$native::DwmSetWindowAttribute($handle, $pair[0], [ref]$value, 4)
    }
}
$window.Add_SourceInitialized({ Set-TitleBar $window })

function Show-Finished {
    $good = $script:finished - $script:failed
    $toastTitle.Text = if ($script:failed) { 'Finished with problems' } else { 'All done' }
    $toastText.Text = "$good $(if ($script:docsInRun) { 'finished' } else { 'transcribed' })" + $(if ($script:failed) { ", $($script:failed) failed" })
    $toastMascot.Source = if ($script:failed) { $script:warnIcon } else { $mascot.Source }
    $toast.Visibility = 'Visible'
    $toastTimer.Stop(); $toastTimer.Start()
    $script:chime.Play()
}

$extensions = '.mp4 .mov .mkv .avi .wmv .webm .m4v .3gp .mpg .mpeg .flv .ts .mts .mp3 .wav .m4a .aac .flac .ogg .opus .wma .amr' -split ' '
$rows = New-Object 'System.Collections.ObjectModel.ObservableCollection[Transcriber.Row]'
$list.ItemsSource = $rows
$script:queue = New-Object System.Collections.Queue
$script:current = $null
$script:worker = $null
$script:pending = $null
$script:running = $false
$script:total = 0
$script:finished = 0

$modes = [ordered]@{
    'No screen captures' = 'none'
    'First and last'     = 'ends'
    'Every 1 second'     = '1'
    'Every 5 seconds'    = '5'
    'Every 15 seconds'   = '15'
    'Every 60 seconds'   = '60'
}
foreach ($key in $modes.Keys) { [void]$choice.Items.Add($key) }
$choice.SelectedIndex = 0
# Resume has its own capture choice. Picking an interval there is what turns screen captures on.
foreach ($key in $modes.Keys) { [void]$jobChoice.Items.Add($key) }
$jobChoice.SelectedIndex = 0
$jobChoice.Add_SelectionChanged({ Update-JobButtons })
[void]$people.Items.Add('Guess')
foreach ($n in 1..20) { [void]$people.Items.Add([string]$n) }
$people.SelectedIndex = 0
$labels.Add_Checked({ $people.IsEnabled = $true })
$labels.Add_Unchecked({ $people.IsEnabled = $false })
# On from the start, so every file gets Speaker 1, Speaker 2 unless switched off.
$labels.IsChecked = $true
# Also on: unsure words are saved as (unclear: ...), as list runs always did.
$cues.IsChecked = $true

# Enables the buttons and shows the drop hint according to what is in the list.
function Update-Controls {
    $empty.Visibility = if ($rows.Count) { 'Collapsed' } else { 'Visible' }
    $start.IsEnabled = -not $script:running -and $script:queue.Count -gt 0
    $stop.IsEnabled = $script:running
    # Keep Windows from sleeping while files are being worked through.
    [void]$native::SetThreadExecutionState($(if ($script:running) { 0x80000001 } else { 0x80000000 }))
    $remove.IsEnabled = $list.SelectedItems.Count -gt 0
    $wave.Visibility = if ($script:current -and $script:current.Status -ne 'Needs names') { 'Visible' } else { 'Collapsed' }
}

# The bar covers every file in the batch; $percent is how far the current one is.
function Set-Bar([int]$percent) {
    if ($script:total) {
        $bar.Value = [Math]::Min(1000, ($script:finished + $percent / 100) * 1000 / $script:total)
    }
}

# Ends a process this window started, with anything it started (ffmpeg, the transcriber).
function Stop-Tree($process) {
    if ($process -and -not $process.HasExited) {
        Start-Process taskkill.exe -ArgumentList "/T /F /PID $($process.Id)" -WindowStyle Hidden -Wait
    }
}

function Add-Video([string[]]$paths) {
    foreach ($path in $paths) {
        if (Test-Path -LiteralPath $path -PathType Container) {
            Add-Video @(Get-ChildItem -LiteralPath $path -File |
                Where-Object { ($extensions + $docExtensions) -contains $_.Extension.ToLower() } |
                ForEach-Object FullName)
            continue
        }
        # A finished list run hands over its corrections this way.
        if ($path -like '*_review.json') { $script:openLater += $path; continue }
        if ([IO.Path]::GetExtension($path) -eq '.txt') {
            # A saved transcript: offer to rename its speakers.
            if (Test-Transcript $path) {
                [void]$window.Dispatcher.BeginInvoke([Action[string]]{ param($p) Show-Rename $p }, [object[]]@($path))
                continue
            }
            # A list is a text file with full paths in it; a transcript is not one.
            if (Select-String -LiteralPath $path -Pattern '^\s*"?([A-Za-z]:\\|\\\\)' -Quiet) {
                # After the drop has finished, so Explorer is not held up by the checklist.
                $script:listTaken = $true
                $script:listToPick = $path
                [void]$window.Dispatcher.BeginInvoke([Action]{ Start-ListRun $script:listToPick })
            } else {
                $status.Text = "Skipped (no full file paths in this text file): $path"
            }
            continue
        }
        if ($docExtensions -contains [IO.Path]::GetExtension($path).ToLower()) { Add-Document $path; continue }
        if ($extensions -notcontains [IO.Path]::GetExtension($path).ToLower()) {
            $status.Text = "Skipped (not a video, audio file or document): $path"
            continue
        }
        $row = New-Object Transcriber.Row
        $row.Name = [IO.Path]::GetFileName($path)
        $row.FilePath = $path
        $row.Tip = $path
        $row.Captures = [string]$choice.SelectedItem
        $script:addedCount++
        $row.Added = $script:addedCount
        $row.Folder = [IO.Path]::GetDirectoryName($path)
        $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($file) { $row.Bytes = $file.Length }
        $row.Seconds = [double](Get-Seconds $file)
        $row.Details = "$(Get-FileFacts $file)  -  $($row.Folder)"
        $script:unsorted = $true
        $rows.Add($row)
        $script:queue.Enqueue($row)
        if ($script:running) { $script:total++ }
        else { Show-Waiting }
    }
    Update-Controls
}

function Show-Waiting {
    $total = ($script:queue | Measure-Object -Property Seconds -Sum).Sum
    $status.Text = "$($script:queue.Count) waiting$(if ($total) { ", $(Format-Length $total) of recording" }). Press Start."
}

# Takes the selected rows off the list. Files on disk are not touched.
function Remove-Selected {
    $chosen = @($list.SelectedItems)
    if (-not $chosen) { $status.Text = 'Click a file in the list first, then Remove.'; return }
    $keep = New-Object System.Collections.Queue
    foreach ($row in $script:queue) {
        if ($chosen -notcontains $row) { $keep.Enqueue($row) }
        elseif ($script:running) { $script:total-- }
    }
    $script:queue = $keep
    foreach ($row in $chosen) {
        if ($row -eq $script:current -or $script:docRows -contains $row) { $status.Text = 'Press Stop before removing a file being worked on.' }
        else {
            [void]$rows.Remove($row)
            if ($row.Status -ne 'Done') { Set-JobFile $row.Job $row.FilePath 'removed' }
            if ($row.Status -ne 'Done' -and $row.Status -ne 'Failed') { Write-ListLine $row 'REMOVED' 'taken off the list' }
            Close-ListLog $row.ListLog
        }
    }
    Update-Controls
}

function Show-About {
    $body = @'
<StackPanel Margin="28,18,28,22">
  <Image x:Name="Cat" Height="190" RenderOptions.BitmapScalingMode="HighQuality"/>
  <TextBlock HorizontalAlignment="Center" FontStyle="Italic" Foreground="{StaticResource Cream}" Margin="0,8,0,0" Text="&quot;r54444444444444&quot; - Marley the Cat"/>
  <TextBlock Text="Purrscripter" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="24" FontWeight="Bold" Foreground="{StaticResource Cream}" HorizontalAlignment="Center" Margin="0,10,0,12"/>
  <TextBlock TextWrapping="Wrap" TextAlignment="Center" LineHeight="22" Text="Released under the MIT License&#x0a;by Field Notes Advisory - Clark Riddle."/>
  <TextBlock TextWrapping="Wrap" TextAlignment="Center" LineHeight="22" Margin="0,6,0,0" Foreground="{StaticResource Muted}" Text="Vibe coded with Claude Code. Designed by Gemini."/>
  <TextBlock HorizontalAlignment="Center" Margin="0,10,0,0">
    <Hyperlink NavigateUri="https://github.com/MrRiddla/Purrscripter#readme" Foreground="#F39A8B">Read me</Hyperlink>
  </TextBlock>
  <TextBlock TextWrapping="Wrap" TextAlignment="Center" FontSize="12" LineHeight="20" Margin="0,16,0,0" Foreground="{StaticResource Muted}">
    <TextBlock.Resources><Style TargetType="Hyperlink"><Setter Property="Foreground" Value="#F39A8B"/></Style></TextBlock.Resources>
    Success Sound Effect by <Hyperlink NavigateUri="https://pixabay.com/users/vadim_makes_sound-54823268/?utm_source=link-attribution&amp;utm_medium=referral&amp;utm_campaign=music&amp;utm_content=547852">Vadim</Hyperlink> from <Hyperlink NavigateUri="https://pixabay.com/sound-effects//?utm_source=link-attribution&amp;utm_medium=referral&amp;utm_campaign=music&amp;utm_content=547852">Pixabay</Hyperlink>
    <LineBreak/>
    Drop Sound Effect by <Hyperlink NavigateUri="https://pixabay.com/users/soundshelfstudio-46480698/?utm_source=link-attribution&amp;utm_medium=referral&amp;utm_campaign=music&amp;utm_content=522221">SoundShelfStudio</Hyperlink> from <Hyperlink NavigateUri="https://pixabay.com/sound-effects//?utm_source=link-attribution&amp;utm_medium=referral&amp;utm_campaign=music&amp;utm_content=522221">Pixabay</Hyperlink>
    <LineBreak/>
    <Hyperlink NavigateUri="https://pixabay.com/service/license-summary/">Pixabay License</Hyperlink>
  </TextBlock>
  <Button x:Name="Close" Content="Close" IsCancel="True" IsDefault="True" HorizontalAlignment="Center" MinWidth="110" Margin="0,20,0,0"/>
</StackPanel>
'@
    $box = New-Window 'Title="About Purrscripter" Width="460" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $box.FindName('Cat').Source = Get-Picture 'purr-mascot.png'
    $box.FindName('Close').Add_Click({ $script:aboutBox.Close() })
    $box.AddHandler([Windows.Documents.Hyperlink]::RequestNavigateEvent, [Windows.Navigation.RequestNavigateEventHandler]{
        param($from, $e)
        Start-Process $e.Uri.AbsoluteUri
        $e.Handled = $true
    })
    $script:aboutBox = $box
    [void]$box.ShowDialog()
    $script:aboutBox = $null
}
$about.Add_Click({ Show-About })

# The same prompts the README gives: one for a new chat, one for a conversation already about the files.
$script:listRules = @'
The list must be:
- A plain UTF-8 text file named video_list.txt on my Desktop. Not Word, PDF or Markdown.
- One file per line, as the full path from the drive letter, with the extension.
- Only these kinds: recordings (mp4, mov, mkv, avi, webm, m4a, mp3, wav and similar) and documents (pdf, jpg, jpeg, png, tif, tiff, bmp, webp).
- No numbering, bullets, quotes, headings or commentary. A line starting with # is a comment.
- Paths copied exactly. Never guess or invent one.

The file should look like this:

# March files
C:\Users\you\Videos\Interview part 1.mp4
C:\Users\you\Documents\Signed lease.pdf
C:\Users\you\Pictures\Receipt.jpg

Do not move, rename or change any of the files. Before saving, show me the list and how many files it has. If you are unsure whether a file belongs, ask me. If you cannot save files, reply with the list in one code block and I will save it.
'@
$script:listPrompt = @'
Make a list file for Purrscripter, an app that transcribes recordings and reads documents.

Which files: look in [folder, including subfolders] for [what I want, for example "everything from March"].


'@ + $script:listRules
$script:listPromptTalked = @'
Make a list file for Purrscripter, an app that transcribes recordings and reads documents.

Which files: take the files we've discussed in this conversation and [what to do with them, for example "list all of them" or "list only the ones from March"].
Use full paths that appear in this conversation or that you can confirm in a folder listing. If you know a file by name but not where it is, ask me.


'@ + $script:listRules

function Show-ListPrompt {
    $body = @'
<StackPanel Margin="24,18,24,20">
  <TextBlock TextWrapping="Wrap" Margin="0,0,0,12" Text="Copy this to your AI assistant and fill in the brackets. Then drop video_list.txt on Purrscripter."/>
  <CheckBox x:Name="Talked" Content="We have already been talking about the files" Margin="0,0,0,12"/>
  <Border Style="{StaticResource Card}" Padding="12,10">
    <TextBox x:Name="Prompt" MaxHeight="380" IsReadOnly="True" TextWrapping="Wrap" Background="Transparent" BorderThickness="0">
      <TextBox.Template>
        <ControlTemplate TargetType="TextBox"><ScrollViewer x:Name="PART_ContentHost"/></ControlTemplate>
      </TextBox.Template>
    </TextBox>
  </Border>
  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
    <Button x:Name="Copy" Content="Copy" Style="{StaticResource Primary}" MinWidth="110" Margin="0,0,10,0"/>
    <Button x:Name="Close" Content="Close" IsCancel="True" MinWidth="110"/>
  </StackPanel>
</StackPanel>
'@
    $box = New-Window 'Title="Build a list - Purrscripter" Width="640" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $script:promptText = $box.FindName('Prompt')
    $script:promptText.Text = $script:listPrompt
    $talked = $box.FindName('Talked')
    $talked.Add_Click({
        $script:promptText.Text = if ($this.IsChecked) { $script:listPromptTalked } else { $script:listPrompt }
        $script:promptCopy.Content = 'Copy'
    })
    $script:promptCopy = $box.FindName('Copy')
    $script:promptCopy.Add_Click({
        try { [Windows.Clipboard]::SetText($script:promptText.Text); $script:promptCopy.Content = 'Copied' }
        catch { $script:promptCopy.Content = 'Try again' }      # another program is holding the clipboard
    })
    $box.FindName('Close').Add_Click({ $script:promptBox.Close() })
    $script:promptBox = $box
    [void]$box.ShowDialog()
    $script:promptBox = $null
}
$buildList.Add_Click({ Show-ListPrompt })

. (Join-Path $PSScriptRoot 'Finish.ps1')
. (Join-Path $PSScriptRoot 'Pick.ps1')
. (Join-Path $PSScriptRoot 'Rename.ps1')
. (Join-Path $PSScriptRoot 'Resume.ps1')
. (Join-Path $PSScriptRoot 'Sort.ps1')
. (Join-Path $PSScriptRoot 'Report.ps1')
. (Join-Path $PSScriptRoot 'Documents.ps1')
. (Join-Path $PSScriptRoot 'Verify.ps1')
. (Join-Path $PSScriptRoot 'Pages.ps1')
. (Join-Path $PSScriptRoot 'DocHistory.ps1')
$script:toReview = New-Object 'System.Collections.Generic.List[object]'
$script:openLater = @()

function Send-Line([string]$text) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($text + "`n")
    $script:worker.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $script:worker.StandardInput.BaseStream.Flush()
}

function Start-Worker {
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = (Get-Command python).Source
    $info.Arguments = '"{0}"' -f (Join-Path $PSScriptRoot 'worker.py')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $script:worker = [System.Diagnostics.Process]::Start($info)
    $script:pending = $script:worker.StandardOutput.ReadLineAsync()
}

function Start-Next {
    if (-not $script:running -or $script:current) { return }
    if ($script:queue.Count -eq 0) {
        $script:running = $false
        if ($script:finished) { Show-Finished }
        if ($script:toReview.Count) {
            $ready = @($script:toReview | ForEach-Object { $_.Review })
            $script:toReview.Clear()
            [void](Show-Finish $ready)
        }
        if ($script:docReview.Count) {
            $ready = $script:docReview.ToArray()
            $script:docReview.Clear()
            [void](Show-Verify $ready)
        }
        return
    }
    if ($script:queue.Peek().IsDocument) { Start-DocumentBatch; return }
    if (-not $script:worker -or $script:worker.HasExited) { Start-Worker }
    $script:current = $script:queue.Dequeue()
    if (-not $script:current.Job -and -not $script:current.ShotsOnly) {
        if (-not $script:runJob) { $script:runJob = New-Job $script:current.Name @() }
        $script:current.Job = $script:runJob
        Set-JobFile $script:runJob $script:current.FilePath 'not run'
    }
    $script:current.Status = 'Starting'
    $script:startedAt = Get-Date
    $speakers = 'off'
    if ($labels.IsChecked) { $speakers = if ($people.SelectedIndex -gt 0) { [string]$people.SelectedIndex } else { 'auto' } }
    $wanted = @(if ($paragraphs.IsChecked) { 'paragraphs' }; if ($subtitles.IsChecked) { 'srt' }; if ($cues.IsChecked -or $labels.IsChecked) { 'review' }; if ($cues.IsChecked) { 'mark' }) -join ','
    $script:current.Review = $null
    if (-not $wanted) { $wanted = '-' }
    if ($script:current.WantSrt -and -not $subtitles.IsChecked) { $wanted = (@($wanted -split ',' | Where-Object { $_ -ne '-' }) + 'srt') -join ',' }
    if ($script:current.ShotsOnly) { $speakers = 'off'; $wanted = 'shots' }
    Send-Line ($modes[$script:current.Captures], $speakers, $wanted, $script:current.FilePath -join "`t")
}

# ---- The log of a list run: one line per file, then a count. ----
$script:closedLogs = @{}
$script:startedAt = [DateTime]::MaxValue

function Write-ListLine($row, [string]$word, [string]$detail) {
    if ($row.ListLog) {
        Add-Content -LiteralPath $row.ListLog -Encoding UTF8 -Value ('{0,-8}{1}  |  {2}' -f $word, $row.FilePath, $detail)
    }
}

# Adds the count once nothing from that list is still waiting or running.
function Close-ListLog([string]$log) {
    if (-not $log -or $script:closedLogs[$log]) { return }
    if (@($rows | Where-Object { $_.ListLog -eq $log -and $_.Status -ne 'Done' -and $_.Status -ne 'Failed' }).Count) { return }
    $lines = @(Get-Content -LiteralPath $log -Encoding UTF8)
    $count = @{}
    foreach ($word in 'DONE', 'SKIPPED', 'FAILED', 'REMOVED', 'NOT RUN') {
        $count[$word] = @($lines | Where-Object { $_.StartsWith("$word ") }).Count
    }
    $summary = "Finished $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'). $($count['DONE']) done, $($count['SKIPPED']) skipped, $($count['FAILED']) failed"
    if ($count['REMOVED']) { $summary += ", $($count['REMOVED']) removed" }
    if ($count['NOT RUN']) { $summary += ", $($count['NOT RUN']) not run" }
    Add-Content -LiteralPath $log -Encoding UTF8 -Value "$summary."
    $script:closedLogs[$log] = $true
}

# The transcript this run wrote for a file that then failed, or nothing.
function Get-PartSaved($row) {
    $stem = [IO.Path]::GetFileNameWithoutExtension($row.FilePath)
    $folder = Join-Path (Split-Path -LiteralPath $row.FilePath) "$($stem)_transcripts\transcripts"
    Get-ChildItem -LiteralPath $folder -Filter *.txt -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $script:startedAt } |
        Select-Object -First 1 -ExpandProperty FullName
}

function Complete-Current([string]$result) {
    $script:current.Status = $result
    if ($script:hideDone) { [Windows.Data.CollectionViewSource]::GetDefaultView($rows).Refresh() }
    if ($result -eq 'Failed') { $script:failed++ }
    if ($script:current.ListLog) {
        if ($result -eq 'Done') { $detail = $script:current.Output }
        else {
            $detail = if ($script:current.Tip -ne $script:current.FilePath) { $script:current.Tip } else { 'the transcriber stopped' }
            $saved = Get-PartSaved $script:current
            if ($saved) { $detail += " (saved without speaker labels: $saved)" }
        }
        Write-ListLine $script:current $result.ToUpper() $detail
        Close-ListLog $script:current.ListLog
    }
    $made = if ($result -eq 'Done' -and $script:current.Output -like '*.txt') { $script:current.Output } else { '' }
    Set-JobFile $script:current.Job $script:current.FilePath $result.ToLower() $made ([string]$script:current.Review)
    $script:current = $null
    $script:finished++
    Set-Bar 0
}

# Opens the corrections for a list run once it has left them.
function Open-ListReview {
    $found = $null
    if ($script:openLater.Count -and -not $script:finishBox) {
        $found = $script:openLater[0]
        $script:openLater = @($script:openLater | Select-Object -Skip 1)
    }
    if (-not $found) { return }
    try {
        $listed = Get-Content -LiteralPath $found -Raw | ConvertFrom-Json
        if (-not (Show-Finish @($listed))) { $script:status.Text = 'That list run has nothing to correct.' }
    } catch { $script:status.Text = "Could not open the list run's corrections: $($_.Exception.Message)" }
}

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(200)
$timer.Add_Tick({
    while ($script:pending -and $script:pending.IsCompleted) {
        $line = $script:pending.Result
        if ($null -eq $line) {
            $script:pending = $null
            if ($script:current) {
                Complete-Current 'Failed'
                $status.Text = "The transcriber stopped. Details: $PSScriptRoot\transcriber.log"
            }
            $script:worker = $null
            break
        }
        $script:pending = $script:worker.StandardOutput.ReadLineAsync()
        $kind, $text = $line -split '\|', 2
        if (-not $script:current) { continue }
        switch ($kind) {
            'STATUS'   { $status.Text = $text }
            'PROGRESS' { $script:current.Status = "$text%"; Set-Bar $text }
            'REVIEW' {
                $script:current.Review = $text
                $script:toReview.Add($script:current)
            }
            'DONE' {
                $script:current.Output = $text
                $status.Text = "Saved: $text"
                Complete-Current 'Done'
            }
            'ERROR' {
                $script:current.Tip = $text
                $status.Text = $text
                Complete-Current 'Failed'
            }
        }
    }
    if ($script:unsorted) { Update-RowOrder }
    Start-Next
    Update-Controls
    Open-ListReview
})

$start.Add_Click({
    $script:running = $true
    $script:total = $script:queue.Count
    $script:finished = 0
    $script:failed = 0
    $script:toReview.Clear()
    $script:docReview.Clear()
    $script:docsInRun = [bool]@($script:queue | Where-Object { $_.IsDocument }).Count
    if ($script:unsorted) { Update-RowOrder }
    Start-Job-Record
    Start-DocumentJob
    $toast.Visibility = 'Collapsed'
    $bar.Value = 0
    Update-Controls
})
# Until Start is pressed, waiting files follow the capture choice.
$choice.Add_SelectionChanged({
    if ($script:running) { return }
    foreach ($row in $script:queue) { if (-not $row.ShotsOnly -and -not $row.IsDocument) { $row.Captures = [string]$choice.SelectedItem } }
})

# Stops the current file and holds the rest. Start picks up again from the stopped file.
$stop.Add_Click({
    $script:running = $false
    if ($script:docBatch) { Stop-DocumentBatch }
    elseif ($script:current) {
        Stop-Tree $script:worker
        $script:worker = $null
        $script:pending = $null
        $script:current.Status = 'Stopped'
        Write-ListLine $script:current 'STOPPED' 'stopped before it finished'
        Set-JobFile $script:current.Job $script:current.FilePath 'stopped'
        $again = New-Object System.Collections.Queue
        $again.Enqueue($script:current)
        foreach ($row in $script:queue) { $again.Enqueue($row) }
        $script:queue = $again
        $script:current = $null
    }
    $bar.Value = 0
    $status.Text = 'Stopped.'
    Update-Controls
})

$remove.Add_Click({ Remove-Selected })
$list.Add_KeyDown({ if ($_.Key -eq 'Delete') { Remove-Selected } })
$list.Add_SelectionChanged({ Update-Controls })

$tabNew.Add_Click({ Show-Tab 'new' })
$pickGo.Add_Click({ Confirm-ListRun })
$pickCancel.Add_Click({ Close-Pick 'List run cancelled.' })
$pickAll.Add_Click({ Set-PickAll $true })
$pickNone.Add_Click({ Set-PickAll $false })
$tabResume.Add_Click({ Show-Tab 'resume' })
$pickMissed.Add_Click({ Select-Missed })
$runMissed.Add_Click({ Start-Selected })
$jobNames.Add_Click({ Switch-Action 'names' })
$jobSubtitles.Add_Click({ Switch-Action 'subtitles' })

$runList.Add_Click({
    $picker = New-Object Microsoft.Win32.OpenFileDialog
    $picker.Title = 'Pick a text file listing full file paths, one per line'
    $picker.Filter = 'Text files (*.txt)|*.txt'
    $picker.InitialDirectory = $PSScriptRoot
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'video_list.txt')) { $picker.FileName = 'video_list.txt' }
    if ($picker.ShowDialog($window)) { Show-Tab 'new'; Start-ListRun $picker.FileName }
})

$window.Add_PreviewDragOver({
    $_.Effects = if ($_.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }
    $_.Handled = $true
})
$window.Add_Drop({
    if (-not $_.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { return }
    Show-Tab 'new'
    $before = $rows.Count
    $script:listTaken = $false
    $script:dropNumber++
    Add-Video $_.Data.GetData([Windows.DataFormats]::FileDrop)
    # Only for a drop that was taken: files added to the list, or a list started.
    if ($rows.Count -gt $before -or $script:listTaken) { $script:dropSound.Play() }
})

$list.Add_MouseDoubleClick({
    $row = $list.SelectedItem
    if (-not $row -or -not $row.Output) { return }
    if ($row.IsDocument) {
        if (-not (Show-Verify @([string]$row.Review))) { Open-InExplorer $row.Output }
        return
    }
    if ($row.Review -and (Show-Finish @($row.Review))) { return }
    if (Test-Path -LiteralPath $row.Output -PathType Container) { Start-Process explorer.exe ('"{0}"' -f $row.Output) }
    else { Start-Process notepad.exe ('"{0}"' -f $row.Output) }
})

# The file column takes whatever width the other two leave.
$list.Add_SizeChanged({
    $list.View.Columns[0].Width = [Math]::Max(200, $list.ActualWidth - 150 - 180 - 30)
})

$window.Add_Closing({
    if ($script:current -or $script:docTasks.Count) {
        if (-not (Show-Warning 'Purrscripter is still working. Stop it and close?' $true)) { $_.Cancel = $true; return }
    }
    $timer.Stop()
    $left = @($rows | Where-Object { $_.ListLog -and $_.Status -ne 'Done' -and $_.Status -ne 'Failed' })
    foreach ($row in $left) { Write-ListLine $row 'NOT RUN' 'the app was closed first' }
    foreach ($log in @($left | ForEach-Object { $_.ListLog } | Sort-Object -Unique)) {
        foreach ($row in @($left | Where-Object { $_.ListLog -eq $log })) { [void]$rows.Remove($row) }
        Close-ListLog $log
    }
    Stop-Tree $script:worker
    Stop-Fixer
    Stop-DocTasks
})

$window.Add_ContentRendered({ [void]$window.Activate(); $timer.Start() })
Update-Controls
if ($args) { Add-Video $args }
[void]$window.ShowDialog()
