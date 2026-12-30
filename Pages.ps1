# Page tools (turn, crop, lighten, do a page again) and Split. Loaded by Transcriber.ps1.

Add-Type -ReferencedAssemblies PresentationCore, WindowsBase, System.Xaml @'
using System; using System.Windows; using System.Windows.Media; using System.Windows.Media.Imaging;
namespace Purrscripter {
    public static class Light {
        // The same sum as adjust() in documents\images.py, so the preview shows what the page will get.
        public static BitmapSource Apply(BitmapSource from, double bright, double contrast) {
            var flat = new FormatConvertedBitmap(from, PixelFormats.Bgr32, null, 0);
            int stride = flat.PixelWidth * 4;
            var data = new byte[stride * flat.PixelHeight];
            flat.CopyPixels(data, stride, 0);
            double k = contrast < 0 ? 1 + contrast / 100 : 1 + contrast / 25;
            var table = new byte[256];
            for (int i = 0; i < 256; i++) table[i] = (byte)Math.Max(0, Math.Min(255, (i - 128.0) * k + 128 + bright * 1.28));
            for (int i = 0; i < data.Length; i++) data[i] = table[data[i]];
            var made = BitmapSource.Create(flat.PixelWidth, flat.PixelHeight, 96, 96, PixelFormats.Bgr32, null, data, stride);
            made.Freeze();
            return made;
        }
    }
}
'@

$script:tools = $null

function Show-PageTools([string]$record) {
    if (Test-DocBusy $record) { $script:jobTitle.Text = 'That document is still being worked on. Try again in a moment.'; return }
    if ($script:verify) { $script:jobTitle.Text = 'Close the verify window first.'; return }
    $body = @'
<DockPanel Margin="20,16,20,18">
  <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12">
    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
      <Button x:Name="Prev" Content="&lt;" Padding="14,0" Margin="0,0,8,0" ToolTip="Page before"/>
      <TextBlock x:Name="Number" VerticalAlignment="Center" MinWidth="90" TextAlignment="Center"/>
      <Button x:Name="Next" Content="&gt;" Padding="14,0" Margin="8,0,0,0" ToolTip="Next page"/>
    </StackPanel>
    <TextBlock x:Name="Title" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="20" FontWeight="Bold" Foreground="{StaticResource Cream}" TextTrimming="CharacterEllipsis"/>
  </DockPanel>
  <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
    <Button x:Name="Close" DockPanel.Dock="Right" Content="Close" IsCancel="True" Margin="10,0,0,0"/>
    <StackPanel VerticalAlignment="Center">
      <TextBlock x:Name="Note" TextWrapping="Wrap"/>
      <ProgressBar x:Name="Working" IsIndeterminate="True" Height="6" Margin="0,6,0,0" Foreground="#D9962B" Background="#2B3466" BorderThickness="0" Visibility="Collapsed"/>
    </StackPanel>
  </DockPanel>
  <ScrollViewer x:Name="Controls" DockPanel.Dock="Right" Width="256" Margin="16,0,0,0" VerticalScrollBarVisibility="Auto">
    <StackPanel>
      <TextBlock Text="Change this page" Foreground="{StaticResource Cream}" FontWeight="SemiBold"/>
      <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
        <Button x:Name="Left" Content="Turn left" Margin="0,0,8,0"/>
        <Button x:Name="Right" Content="Turn right"/>
      </StackPanel>
      <TextBlock Text="Crop: drag a box on the page." Foreground="{StaticResource Muted}" Margin="0,14,0,6"/>
      <Button x:Name="NoCrop" Content="Clear crop" HorizontalAlignment="Left" IsEnabled="False"/>
      <TextBlock x:Name="BrightWord" Text="Brightness" Foreground="{StaticResource Muted}" Margin="0,14,0,4"/>
      <Slider x:Name="Bright" Minimum="-100" Maximum="100" SmallChange="1" LargeChange="10"/>
      <TextBlock x:Name="ContrastWord" Text="Contrast" Foreground="{StaticResource Muted}" Margin="0,10,0,4"/>
      <Slider x:Name="Contrast" Minimum="-100" Maximum="100" SmallChange="1" LargeChange="10"/>
      <StackPanel Orientation="Horizontal" Margin="0,14,0,0">
        <Button x:Name="Apply" Content="Save and read" Style="{StaticResource Primary}" IsEnabled="False" Margin="0,0,8,0"/>
        <Button x:Name="Reset" Content="Reset" IsEnabled="False"/>
      </StackPanel>
      <Border BorderBrush="{StaticResource Line}" BorderThickness="0,1,0,0" Margin="0,18,0,14"/>
      <TextBlock Text="Do it again from the original" Foreground="{StaticResource Cream}" FontWeight="SemiBold"/>
      <CheckBox x:Name="Clean" Content="Clean up" Margin="0,12,0,0"/>
      <CheckBox x:Name="Deskew" Content="Deskew" Margin="0,10,0,0"/>
      <ComboBox x:Name="Photo" Margin="0,12,0,0" ToolTip="Photos are flattened. Scans are only straightened."/>
      <Button x:Name="Again" Content="Start this page over" HorizontalAlignment="Left" Margin="0,12,0,0"/>
    </StackPanel>
  </ScrollViewer>
  <Border Style="{StaticResource Card}" Padding="8">
    <Viewbox x:Name="View"><Canvas x:Name="Sheet" Background="White" ClipToBounds="True" Cursor="Cross">
      <Image x:Name="Picture" Stretch="Fill" RenderOptions.BitmapScalingMode="HighQuality"/>
      <Rectangle x:Name="Crop" Stroke="#E0524A" StrokeThickness="4" Fill="#22E0524A" Visibility="Collapsed"/>
    </Canvas></Viewbox>
  </Border>
</DockPanel>
'@
    $box = New-Window 'Title="Page tools - Purrscripter" Width="940" Height="700" MinWidth="720" MinHeight="520" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $script:tools = @{ Box = $box; Record = $record; At = 0; Busy = $false; Changed = $false }
    foreach ($name in 'Prev', 'Next', 'Number', 'Title', 'Close', 'Note', 'Working', 'Controls', 'Left', 'Right', 'NoCrop', 'Bright', 'BrightWord', 'Contrast', 'ContrastWord', 'Apply', 'Reset', 'Clean', 'Deskew', 'Photo', 'Again', 'Sheet', 'Picture', 'Crop') { $script:tools[$name] = $box.FindName($name) }
    $t = $script:tools
    foreach ($word in 'Photo or scan: decide for me', 'It is a photo', 'It is a scan') { [void]$t.Photo.Items.Add($word) }
    $t.Prev.Add_Click({ if ($script:tools.At) { $script:tools.At--; Show-ToolPage } })
    $t.Next.Add_Click({ if ($script:tools.At -lt $script:tools.Doc.pages.Count - 1) { $script:tools.At++; Show-ToolPage } })
    $t.Left.Add_Click({ Set-ToolTurn 270 })
    $t.Right.Add_Click({ Set-ToolTurn 90 })
    $t.NoCrop.Add_Click({ $script:tools.Box4 = $null; Update-ToolPicture })
    $t.Bright.Add_ValueChanged({ if ($script:tools.Base) { Update-ToolPicture } })
    $t.Contrast.Add_ValueChanged({ if ($script:tools.Base) { Update-ToolPicture } })
    $t.Reset.Add_Click({ Reset-ToolPage })
    $t.Apply.Add_Click({ Start-PageRedo $false })
    $t.Again.Add_Click({ Start-PageRedo $true })
    $t.Close.Add_Click({ $script:tools.Box.Close() })
    $t.Sheet.Add_MouseLeftButtonDown({
        if ($script:tools.Busy -or -not $script:tools.Base) { return }
        $script:tools.From = $_.GetPosition($script:tools.Sheet)
        [void]$script:tools.Sheet.CaptureMouse()
    })
    $t.Sheet.Add_MouseMove({
        if (-not $script:tools.From) { return }
        Set-ToolCrop $script:tools.From ($_.GetPosition($script:tools.Sheet))
    })
    $t.Sheet.Add_MouseLeftButtonUp({
        if (-not $script:tools.From) { return }
        Set-ToolCrop $script:tools.From ($_.GetPosition($script:tools.Sheet))
        $script:tools.From = $null
        $script:tools.Sheet.ReleaseMouseCapture()
        # A click without a drag is not a crop.
        $c = $script:tools.Box4
        if ($c -and ($c[2] - $c[0] -lt 0.03 -or $c[3] - $c[1] -lt 0.03)) { $script:tools.Box4 = $null; Update-ToolPicture }
    })
    $box.Add_Closing({ if ($script:tools.Busy) { $script:tools.Note.Text = 'One moment, this page is still being read.'; $_.Cancel = $true } })
    if (Import-ToolDoc) { Show-ToolPage; [void]$box.ShowDialog() }
    $script:tools = $null
    if ($script:resumeView.Visibility -eq 'Visible') { Show-Job $script:shownJob }
}

function Import-ToolDoc {
    $script:tools.Doc = Read-DocView $script:tools.Record
    [bool]$script:tools.Doc
}

function Show-ToolPage {
    $t = $script:tools
    $page = $t.Doc.pages[$t.At]
    $t.Page = $page
    $t.Title.Text = [string]$t.Doc.name
    $t.Number.Text = "Page $($page.page) of $($t.Doc.pages.Count)"
    $t.Prev.IsEnabled = $t.At -gt 0
    $t.Next.IsEnabled = $t.At -lt $t.Doc.pages.Count - 1
    $has = [bool]$page.picture
    $t.Controls.IsEnabled = $has
    $t.Clean.IsChecked = $page.options.clean -ne $false
    $t.Deskew.IsChecked = $page.options.deskew -ne $false
    $t.Photo.SelectedIndex = switch ([string]$page.options.photo) { 'yes' { 1 } 'no' { 2 } default { 0 } }
    $t.Base = $null
    if ($has) { $t.Original = Read-PageImage $page.picture 1100 }
    $t.Note.Text = if (-not $has) { 'This page was typed text already. It was kept exactly as it is, so there is nothing to clean.' } else { @($page.notes) -join ', ' }
    Reset-ToolPage
}

function Reset-ToolPage {
    $t = $script:tools
    $t.Base = $null
    $t.Turn = 0; $t.Box4 = $null; $t.From = $null
    $t.Bright.Value = 0; $t.Contrast.Value = 0
    if ($t.Page.picture) { $t.Base = $t.Original; Update-ToolPicture } else { $t.Picture.Source = $null; $t.Crop.Visibility = 'Collapsed' }
}

function Set-ToolTurn([int]$by) {
    $t = $script:tools
    $t.Turn = ($t.Turn + $by) % 360
    $t.Box4 = $null
    $t.Base = if ($t.Turn) { New-Object Windows.Media.Imaging.TransformedBitmap $t.Original, (New-Object Windows.Media.RotateTransform $t.Turn) } else { $t.Original }
    Update-ToolPicture
}

# Kept as fractions of the page, left, top, right, bottom.
function Set-ToolCrop($a, $b) {
    $w = $script:tools.Sheet.Width; $h = $script:tools.Sheet.Height
    $clip = { param($v) [Math]::Min(1.0, [Math]::Max(0.0, $v)) }
    $script:tools.Box4 = @((& $clip ([Math]::Min($a.X, $b.X) / $w)), (& $clip ([Math]::Min($a.Y, $b.Y) / $h)), (& $clip ([Math]::Max($a.X, $b.X) / $w)), (& $clip ([Math]::Max($a.Y, $b.Y) / $h)))
    Update-ToolCrop
}

function Update-ToolCrop {
    $t = $script:tools
    $c = $t.Box4
    $t.Crop.Visibility = if ($c) { 'Visible' } else { 'Collapsed' }
    if ($c) {
        [Windows.Controls.Canvas]::SetLeft($t.Crop, $c[0] * $t.Sheet.Width)
        [Windows.Controls.Canvas]::SetTop($t.Crop, $c[1] * $t.Sheet.Height)
        $t.Crop.Width = ($c[2] - $c[0]) * $t.Sheet.Width
        $t.Crop.Height = ($c[3] - $c[1]) * $t.Sheet.Height
    }
    $t.NoCrop.IsEnabled = [bool]$c
    $any = $c -or $t.Turn -or [int]$t.Bright.Value -or [int]$t.Contrast.Value
    $t.Apply.IsEnabled = [bool]$any
    $t.Reset.IsEnabled = [bool]$any
}

function Update-ToolPicture {
    $t = $script:tools
    $bright = [int]$t.Bright.Value; $contrast = [int]$t.Contrast.Value
    $t.BrightWord.Text = "Brightness  $bright"
    $t.ContrastWord.Text = "Contrast  $contrast"
    $t.Sheet.Width = $t.Base.PixelWidth; $t.Sheet.Height = $t.Base.PixelHeight
    $t.Picture.Width = $t.Sheet.Width; $t.Picture.Height = $t.Sheet.Height
    $t.Picture.Source = if ($bright -or $contrast) { [Purrscripter.Light]::Apply($t.Base, $bright, $contrast) } else { $t.Base }
    Update-ToolCrop
}

function Start-PageRedo([bool]$original) {
    $t = $script:tools
    if ($script:docBatch) { $t.Note.Text = 'Documents are being read right now. Do this when the run is done.'; return }
    if ($t.Page.hand) {
        $n = $t.Page.hand
        $said = Ask-Doc "This page has $(Format-Count $n 'answer' 'answers') from you. Reading it again starts its spots over. A caption is kept.`n`nGo on?"
        if (-not $said) { return }
    }
    $onOff = { param($v) if ($v) { 'on' } else { 'off' } }
    $words = @('redo', $t.Record, [string]$t.Page.page)
    if ($original) {
        $words += '--original', '--clean', (& $onOff $t.Clean.IsChecked), '--deskew', (& $onOff $t.Deskew.IsChecked), '--flatten', (& $onOff $t.Deskew.IsChecked), '--photo', @('auto', 'yes', 'no')[$t.Photo.SelectedIndex]
    } else {
        $words += '--hold', '--rotate', [string]$t.Turn, "--bright=$([int]$t.Bright.Value)", "--contrast=$([int]$t.Contrast.Value)"
        if ($t.Box4) { $words += "--crop=$((@($t.Box4) | ForEach-Object { ([double]$_).ToString('0.####', [Globalization.CultureInfo]::InvariantCulture) }) -join ',')" }
    }
    # The speech model and the reader do not fit in memory together.
    if (-not $script:current) { Stop-Tree $script:worker; $script:worker = $null; $script:pending = $null }
    elseif (-not $script:current.IsDocument) { $t.Note.Text = 'A recording is being transcribed. Do this when the run is done.'; return }
    try {
        [void](Start-DocTask $words { param($task, $kind, $text) if ($kind -eq 'STATUS' -and $script:tools) { $script:tools.Note.Text = $text } } {
            param($task)
            $t = $script:tools
            $t.Busy = $false
            $t.Controls.IsEnabled = $true
            Set-RedoFlag $false
            if (-not $task.Finished) { $t.Note.Text = "This page was left as it was. $(if ($task.Error) { $task.Error } else { "Details: $PSScriptRoot\documents.log" })"; return }
            [void](Import-ToolDoc)
            Show-ToolPage
            $open = @($t.Doc.items | Where-Object { $_.page -eq $t.Page.page -and $_.reason -ne 'spot check' }).Count
            $t.Note.Text = "Saved. $(if ($t.Page.unreadable) { 'It is still too faint to read.' } elseif ($open) { "This page has $open to verify." } else { 'Nothing to verify on this page.' })"
        } @{ Record = $t.Record })
        $t.Busy = $true
        $t.Controls.IsEnabled = $false
        $t.Prev.IsEnabled = $false; $t.Next.IsEnabled = $false
        $t.Note.Text = 'Reading this page again...'
        Set-RedoFlag $true
    } catch { $t.Note.Text = $_.Exception.Message }
}

# While a page is read again: a moving bar in this window, and the file's status in the main list.
function Set-RedoFlag([bool]$on) {
    $t = $script:tools
    $t.Working.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    foreach ($row in @($script:rows | Where-Object { $_.IsDocument -and $_.Review -eq $t.Record })) {
        $row.Status = if ($on) { 'Re-reading' } else { 'Done' }
    }
}

# ---- Split: every page has the number of the document it goes to. ----

$script:splitter = $null

function Show-Split([string]$record) {
    if (Test-DocBusy $record) { $script:jobTitle.Text = 'That document is still being worked on. Try again in a moment.'; return }
    $view = Read-DocView $record
    if (-not $view) { return }
    $body = @'
<DockPanel Margin="20,16,20,18">
  <StackPanel DockPanel.Dock="Top" Margin="0,0,0,12">
    <TextBlock x:Name="Title" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="20" FontWeight="Bold" Foreground="{StaticResource Cream}" TextTrimming="CharacterEllipsis"/>
    <TextBlock TextWrapping="Wrap" Margin="0,4,0,0" Foreground="{StaticResource Muted}" Text="Press Start new here on the first page of each document, or pick a document for any page. The one you are splitting is kept, and so are your corrections."/>
  </StackPanel>
  <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
    <Button x:Name="Close" DockPanel.Dock="Right" Content="Cancel" IsCancel="True" Margin="10,0,0,0"/>
    <Button x:Name="Make" DockPanel.Dock="Right" Content="Make them" Style="{StaticResource Primary}"/>
    <Button x:Name="Each" DockPanel.Dock="Left" Content="One document per page" Margin="0,0,10,0"/>
    <Button x:Name="One" DockPanel.Dock="Left" Content="Start over" Margin="0,0,10,0"/>
    <TextBlock x:Name="Note" VerticalAlignment="Center" TextWrapping="Wrap"/>
  </DockPanel>
  <Border DockPanel.Dock="Right" Style="{StaticResource Card}" Width="290" Padding="14,10,8,10" Margin="14,0,0,0">
    <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="Parts" Margin="0,0,8,0"/></ScrollViewer>
  </Border>
  <Border Style="{StaticResource Card}" Padding="8">
    <ScrollViewer VerticalScrollBarVisibility="Auto"><WrapPanel x:Name="Tiles"/></ScrollViewer>
  </Border>
</DockPanel>
'@
    $box = New-Window 'Title="Split - Purrscripter" Width="1000" Height="680" MinWidth="760" MinHeight="480" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $count = @($view.pages).Count
    $script:splitter = @{ Box = $box; Doc = $view; Record = $record; Go = @(1) * $count; Names = @{}; Picks = @(); Setting = $false; Busy = $false }
    foreach ($name in 'Title', 'Close', 'Make', 'Each', 'One', 'Note', 'Parts', 'Tiles') { $script:splitter[$name] = $box.FindName($name) }
    $s = $script:splitter
    $s.Title.Text = "Split $($view.name)"
    for ($i = 0; $i -lt $count; $i++) {
        $page = $view.pages[$i]
        $tile = New-Object Windows.Controls.StackPanel
        $tile.Width = 158; $tile.Margin = '6,6,6,12'
        $frame = New-Object Windows.Controls.Border
        $frame.Height = 176; $frame.Background = '#181E42'; $frame.CornerRadius = '6'; $frame.Padding = '4'
        if ($page.picture) {
            $image = New-Object Windows.Controls.Image
            $image.Source = Read-PageImage $page.picture 240
            [Windows.Media.RenderOptions]::SetBitmapScalingMode($image, 'HighQuality')
            $frame.Child = $image
            $frame.Cursor = 'Hand'; $frame.Tag = $i; $frame.ToolTip = 'Click to see the whole page'
            $frame.Add_MouseLeftButtonUp({ Show-FullPage $script:splitter.Doc.pages[$this.Tag] $null $script:splitter.Box })
        } else { $frame.Child = New-Text 'Typed page' '#AAB0CC' 12; $frame.Child.HorizontalAlignment = 'Center'; $frame.Child.VerticalAlignment = 'Center' }
        $label = New-Text "Page $($page.page)" '#AAB0CC' 12
        $label.HorizontalAlignment = 'Center'; $label.Margin = '0,4,0,4'
        $pick = New-Object Windows.Controls.ComboBox
        for ($n = 1; $n -le $count; $n++) { [void]$pick.Items.Add("Document $n") }
        $pick.Tag = $i
        $pick.Add_SelectionChanged({ if (-not $script:splitter.Setting) { $script:splitter.Go[$this.Tag] = $this.SelectedIndex + 1; Update-Split } })
        $cut = New-SmallButton 'Start new here' $i
        $cut.Margin = '0,6,0,0'
        $cut.Visibility = if ($i) { 'Visible' } else { 'Hidden' }
        $cut.Add_Click({ Set-SplitHere $this.Tag })
        foreach ($part in $frame, $label, $pick, $cut) { [void]$tile.Children.Add($part) }
        [void]$s.Tiles.Children.Add($tile)
        $s.Picks += $pick
    }
    $s.Each.Add_Click({ $n = $script:splitter.Go.Count; for ($i = 0; $i -lt $n; $i++) { $script:splitter.Go[$i] = $i + 1 }; Update-Split })
    $s.One.Add_Click({ $n = $script:splitter.Go.Count; for ($i = 0; $i -lt $n; $i++) { $script:splitter.Go[$i] = 1 }; Update-Split })
    $s.Close.Add_Click({ $script:splitter.Box.Close() })
    $s.Make.Add_Click({ Start-Split })
    $box.Add_Closing({ if ($script:splitter.Busy) { $_.Cancel = $true } })
    Update-Split
    [void]$box.ShowDialog()
    $script:splitter = $null
    $script:pageShown = $null; $script:pageBitmap = $null
    if ($script:resumeView.Visibility -eq 'Visible') { Show-Job $script:shownJob }
}

# This page and the ones after it that were with it go to a new document.
function Set-SplitHere([int]$at) {
    $go = $script:splitter.Go
    $was = $go[$at]
    $new = ($go | Measure-Object -Maximum).Maximum + 1
    if (@($go | Where-Object { $_ -eq $was }).Count -eq 1) { return }       # already alone
    if ($new -gt $go.Count) { $new = @(1..$go.Count | Where-Object { $go -notcontains $_ })[0] }
    for ($i = $at; $i -lt $go.Count; $i++) { if ($go[$i] -eq $was) { $go[$i] = $new } }
    Update-Split
}

function Get-SplitParts { @($script:splitter.Go | Sort-Object -Unique) }

function Update-Split {
    $s = $script:splitter
    # Number the documents 1, 2, 3 in the order their first page comes, taking the typed names along.
    $order = @{}; $names = @{}
    foreach ($n in $s.Go) { if (-not $order.ContainsKey([int]$n)) { $order[[int]$n] = $order.Count + 1; $names[$order[[int]$n]] = $s.Names[[int]$n] } }
    for ($i = 0; $i -lt $s.Go.Count; $i++) { $s.Go[$i] = $order[[int]$s.Go[$i]] }
    $s.Names = $names
    $s.Setting = $true
    for ($i = 0; $i -lt $s.Picks.Count; $i++) { $s.Picks[$i].SelectedIndex = $s.Go[$i] - 1 }
    $s.Setting = $false
    $s.Parts.Children.Clear()
    foreach ($n in (Get-SplitParts)) {
        $mine = @(0..($s.Go.Count - 1) | Where-Object { $s.Go[$_] -eq $n } | ForEach-Object { $s.Doc.pages[$_].page })
        $head = New-Text "Document $n" '#FCE3B6'
        $head.Margin = '0,6,0,2'
        $pages = New-Text "Page$(if ($mine.Count -ne 1) { 's' }) $($mine -join ', ')" '#AAB0CC' 12
        $name = New-Object Windows.Controls.TextBox
        $name.Height = 34; $name.Margin = '0,6,0,10'; $name.Tag = [int]$n
        if (-not $s.Names[[int]$n]) { $s.Names[[int]$n] = "$($s.Doc.name)_part_$n" }
        $name.Text = [string]$s.Names[[int]$n]
        $name.ToolTip = 'File name'
        $name.Add_TextChanged({ $script:splitter.Names[[int]$this.Tag] = $this.Text })
        foreach ($part in $head, $pages, $name) { [void]$s.Parts.Children.Add($part) }
    }
    $s.Make.IsEnabled = (Get-SplitParts).Count -gt 1
}

function Start-Split {
    $s = $script:splitter
    $plan = @(foreach ($n in (Get-SplitParts)) {
        @{ name = [string]$s.Names[[int]$n]; pages = @(0..($s.Go.Count - 1) | Where-Object { $s.Go[$_] -eq $n } | ForEach-Object { [int]$s.Doc.pages[$_].page }) }
    })
    $file = Join-Path (Split-Path $s.Record) 'split.json'
    [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $plan -Depth 4))
    $s.Busy = $true
    $s.Make.IsEnabled = $false
    $s.Note.Text = 'Making the documents...'
    try {
        [void](Start-DocTask @('split', $s.Record, $file) { param($task, $kind, $text) if ($kind -eq 'SPLIT') { $task.Tag.Made += @($text | ConvertFrom-Json) } } {
            param($task)
            Remove-Item -LiteralPath $task.Tag.Plan -ErrorAction SilentlyContinue
            $script:splitter.Busy = $false
            if ($task.Tag.Made.Count) {
                # The new documents are a job of their own, first in the history.
                $entries = @($task.Tag.Made | ForEach-Object { New-DocEntry ([string]$_.files[0]) 'done' ([string]$_.record) })
                [void](New-DocJob "$($task.Tag.Name), split into $($entries.Count)" $entries)
                $script:shownJob = 0
            }
            if ($task.Finished) { $script:splitter.Box.Close() }
            else { $script:splitter.Make.IsEnabled = $true; $script:splitter.Note.Text = "Not finished. $(if ($task.Error) { $task.Error } else { "Details: $PSScriptRoot\documents.log" })" }
        } @{ Record = $s.Record; Plan = $file; Made = @(); Name = $s.Doc.name })
    } catch { $s.Busy = $false; $s.Make.IsEnabled = $true; $s.Note.Text = $_.Exception.Message }
}
