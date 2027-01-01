# "Page X: please verify": one doubtful spot at a time, with its picture, both readings and a text box.
# Also asks for captions, and shows pages that could not be read. Loaded by Transcriber.ps1.

$script:verify = $null

# ---- Answers are kept beside the record as they are given, then written into the files together. ----

function Get-AnswerFile([string]$record) { Join-Path (Split-Path $record) 'answers.json' }

function Read-Answers([string]$record) {
    $all = @{ flags = @{}; captions = @{}; skipped = @{} }
    $file = Get-AnswerFile $record
    if (Test-Path -LiteralPath $file) {
        $saved = [IO.File]::ReadAllText($file) | ConvertFrom-Json
        foreach ($part in 'flags', 'captions', 'skipped') {
            foreach ($one in @($saved.$part.PSObject.Properties)) {
                if (-not $one) { continue }
                $answer = @{}
                foreach ($field in $one.Value.PSObject.Properties) { $answer[$field.Name] = $field.Value }
                $all[$part][$one.Name] = $answer
            }
        }
    }
    $all
}

function Write-Answers([string]$record, $answers) { [IO.File]::WriteAllText((Get-AnswerFile $record), (ConvertTo-Json $answers -Depth 5)) }

# Puts the answers for a document into its PDF, Markdown and JSON. Jobs wait their turn, one after another.
function Submit-Answers([string]$record) {
    $file = Get-AnswerFile $record
    if (-not (Test-Path -LiteralPath $file)) { return }
    if (@($script:docWaiting | Where-Object { $_.Record -eq $record }).Count) { return }
    $script:docWaiting.Enqueue(@{ Record = $record; Answers = $file })
    Start-NextAnswers
}

function Start-NextAnswers {
    if (-not $script:docWaiting.Count -or @($script:docTasks | Where-Object { $_.Tag.Settle }).Count) { return }
    $next = $script:docWaiting.Dequeue()
    try {
        [void](Start-DocTask @('settle', $next.Record, $next.Answers) $null {
            param($task)
            if ($task.Finished) {
                Remove-Item -LiteralPath $task.Tag.Answers -ErrorAction SilentlyContinue
                $script:status.Text = 'Corrections saved.'
            } else {
                $why = if ($task.Error) { $task.Error } else { "Details: $PSScriptRoot\documents.log" }
                $script:status.Text = "Corrections are kept, but the files could not be updated yet. $why"
                Show-DocNote "Your corrections are kept, but the files could not be updated yet.`n`n$why`n`nIf one of them is open in another program, close it, then open Verify again and press Finish."
            }
            Start-NextAnswers
            if ($script:resumeView.Visibility -eq 'Visible' -and $script:historyKind -eq 'documents') { Show-Job $script:shownJob }
        } @{ Record = $next.Record; Answers = $next.Answers; Settle = $true })
        $script:status.Text = 'Saving corrections...'
    } catch { $script:status.Text = $_.Exception.Message }
}

# ---- Pictures. ----

function Get-PagePicture($page) {
    if ($script:pageShown -ne $page.picture) {
        $script:pageShown = $page.picture
        $script:pageBitmap = Read-PageImage $page.picture 0
    }
    $script:pageBitmap
}

# A place on the page, from points to the picture's pixels.
function Get-PixelBox($page, $box) {
    $s = [double]$page.image[2]
    @((($box[0] - $page.offset[0]) / $s), (($box[1] - $page.offset[1]) / $s), (($box[2] - $page.offset[0]) / $s), (($box[3] - $page.offset[1]) / $s))
}

# The picture at its own size with the spot outlined, to be scaled by whatever holds it.
function New-Marked($bitmap, $spot) {
    $sheet = New-Object Windows.Controls.Canvas
    $sheet.Width = $bitmap.PixelWidth
    $sheet.Height = $bitmap.PixelHeight
    $sheet.Background = 'White'
    $sheet.ClipToBounds = $true
    $image = New-Object Windows.Controls.Image
    $image.Source = $bitmap
    $image.Width = $sheet.Width
    $image.Height = $sheet.Height
    $image.Stretch = 'Fill'
    [Windows.Media.RenderOptions]::SetBitmapScalingMode($image, 'HighQuality')
    [void]$sheet.Children.Add($image)
    if ($spot) {
        $mark = New-Object Windows.Shapes.Rectangle
        $mark.Stroke = '#E0524A'
        $thick = [Math]::Max(1.5, $bitmap.PixelWidth / 330)       # the same on screen for a short crop and a whole page
        $mark.StrokeThickness = $thick
        $mark.RadiusX = 2 * $thick; $mark.RadiusY = 2 * $thick
        $mark.Width = $spot[2] - $spot[0] + 5 * $thick
        $mark.Height = $spot[3] - $spot[1] + 4 * $thick
        [Windows.Controls.Canvas]::SetLeft($mark, $spot[0] - 2.5 * $thick)
        [Windows.Controls.Canvas]::SetTop($mark, $spot[1] - 2 * $thick)
        [void]$sheet.Children.Add($mark)
    }
    $sheet
}

# The line around the spot. A long line is cut to the part near it, so the words stay readable.
function New-LinePicture($page, $item) {
    $bitmap = Get-PagePicture $page
    $spot = Get-PixelBox $page $item.box
    $line = Get-PixelBox $page $item.line
    $tall = [Math]::Max(20, $line[3] - $line[1])
    $left = [Math]::Min($line[0], $spot[0]) - $tall
    $right = [Math]::Max($line[2], $spot[2]) + $tall
    if ($right - $left -gt 22 * $tall) {
        $middle = ($spot[0] + $spot[2]) / 2
        $half = [Math]::Max(11 * $tall, ($spot[2] - $spot[0]) / 2 + $tall)
        $left = $middle - $half; $right = $middle + $half
    }
    $left = [int][Math]::Max(0, $left); $right = [int][Math]::Min($bitmap.PixelWidth, $right)
    $top = [int][Math]::Max(0, [Math]::Min($line[1], $spot[1]) - 1.1 * $tall)
    $bottom = [int][Math]::Min($bitmap.PixelHeight, [Math]::Max($line[3], $spot[3]) + 1.1 * $tall)
    $area = New-Object Windows.Int32Rect $left, $top, ([Math]::Max(1, $right - $left)), ([Math]::Max(1, $bottom - $top))
    $part = New-Object Windows.Media.Imaging.CroppedBitmap $bitmap, $area
    New-Marked $part @(($spot[0] - $left), ($spot[1] - $top), ($spot[2] - $left), ($spot[3] - $top))
}

function Show-FullPage($page, $box, $owner) {
    $body = @'
<DockPanel Margin="16,14,16,14">
  <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
      <Button x:Name="Out" Content="-" Padding="14,0" Margin="0,0,8,0" ToolTip="Smaller"/>
      <Button x:Name="In" Content="+" Padding="14,0" Margin="0,0,8,0" ToolTip="Larger"/>
      <Button x:Name="Close" Content="Close" IsCancel="True"/>
    </StackPanel>
    <TextBlock x:Name="Title" VerticalAlignment="Center" Foreground="{StaticResource Cream}" TextTrimming="CharacterEllipsis"/>
  </DockPanel>
  <ScrollViewer x:Name="Scroll" HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Auto"><Viewbox x:Name="Zoom" Width="860" HorizontalAlignment="Center"/></ScrollViewer>
</DockPanel>
'@
    $window2 = New-Window 'Title="Page - Purrscripter" Width="940" Height="820" MinWidth="500" MinHeight="400" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"' $body
    $window2.Icon = $script:icon
    $window2.Add_SourceInitialized({ Set-TitleBar $this })
    $window2.Owner = $owner
    $window2.MaxHeight = [Windows.SystemParameters]::WorkArea.Height
    $window2.FindName('Title').Text = "Page $($page.page)  -  $([IO.Path]::GetFileName([string]$page.source))"
    $spot = if ($box) { Get-PixelBox $page $box }
    $window2.FindName('Zoom').Child = New-Marked (Get-PagePicture $page) $spot
    $window2.Tag = @{ Zoom = $window2.FindName('Zoom'); At = $(if ($spot) { $spot[1] / $page.image[1] } else { 0 }); Scroll = $window2.FindName('Scroll') }
    $window2.FindName('In').Tag = $window2; $window2.FindName('Out').Tag = $window2; $window2.FindName('Close').Tag = $window2
    $window2.FindName('In').Add_Click({ $z = $this.Tag.Tag.Zoom; $z.Width = [Math]::Min(4000, $z.Width * 1.3) })
    $window2.FindName('Out').Add_Click({ $z = $this.Tag.Tag.Zoom; $z.Width = [Math]::Max(300, $z.Width / 1.3) })
    $window2.FindName('Close').Add_Click({ $this.Tag.Close() })
    $window2.Add_ContentRendered({ $t = $this.Tag; $t.Scroll.ScrollToVerticalOffset([Math]::Max(0, $t.At * $t.Scroll.ExtentHeight - $t.Scroll.ViewportHeight / 2)) })
    [void]$window2.ShowDialog()
}

# ---- The window. ----

$script:kindNames = @{ date = 'Date'; amount = 'Amount'; 'case number' = 'Case number'; number = 'Number'; word = 'Word' }

# Everything in these documents that waits for the user: doubtful spots, captions, unreadable pages, then the quick checks.
function Get-VerifySteps([string[]]$records) {
    foreach ($record in $records) {
        if (-not $record) { continue }
        $view = Read-DocView $record
        if (-not $view) { continue }
        $answers = Read-Answers $record
        $script:verifyAnswers[$record] = $answers
        $pages = @{}
        foreach ($page in $view.pages) { $pages[[int]$page.page] = $page }
        foreach ($page in $view.pages) {
            if ($page.unreadable -and $page.picture) { @{ What = 'look'; Record = $record; View = $view; Page = $page } }
            foreach ($item in $view.items) {
                if ($item.page -eq $page.page -and $item.reason -ne 'spot check' -and -not $answers.flags.ContainsKey([string]$item.id)) { @{ What = 'spot'; Record = $record; View = $view; Page = $page; Item = $item } }
            }
            if ($page.needs_caption -and -not $page.caption -and -not $answers.captions.ContainsKey([string]$page.page)) { @{ What = 'caption'; Record = $record; View = $view; Page = $page } }
        }
        foreach ($item in $view.items) {
            if ($item.reason -eq 'spot check' -and -not $answers.flags.ContainsKey([string]$item.id)) { @{ What = 'check'; Record = $record; View = $view; Page = $pages[[int]$item.page]; Item = $item } }
        }
    }
}

# A date, amount, case number or other number: asked about before ordinary words.
function Test-KeyStep($step) { $step.What -eq 'spot' -and $step.Item.kind -ne 'word' }

# 'done', 'circle' (at Circle back) or 'open' for a doubtful spot or a caption. Nothing else is counted.
function Get-StepState($step, $all) {
    if ($step.What -eq 'spot') {
        $answer = $all[$step.Record].flags[[string]$step.Item.id]
        $sent = $step.Item.how -eq 'circle back'
    } elseif ($step.What -eq 'caption') {
        $answer = $all[$step.Record].captions[[string]$step.Page.page]
        $sent = [bool]$step.Page.circle
    } else { return }
    if ($answer) { if ($answer.how -eq 'circle back') { 'circle' } else { 'done' } }
    elseif ($sent) { 'circle' } else { 'open' }
}

# Every doubtful spot and caption these documents ever had, so the count carries on from earlier sittings.
function Get-VerifyTotal([string[]]$records) {
    $total = 0
    foreach ($record in $records) {
        if (-not $record -or -not (Test-Path -LiteralPath $record)) { continue }
        foreach ($page in ([IO.File]::ReadAllText($record) | ConvertFrom-Json).pages) {
            foreach ($flag in $page.flags) { if ($flag.reason -ne 'spot check' -and $flag.how -ne 'readers agree') { $total++ } }
            if ($page.needs_caption) { $total++ }
        }
    }
    $total
}

# False when nothing waits, or when only pages to look at are left.
function Show-Verify([string[]]$records) {
    $records = @($records | Where-Object { $_ } | Select-Object -Unique)
    if ($script:verify) { [void]$script:verify.Box.Activate(); return $true }
    $busy = @($records | Where-Object { Test-DocBusy $_ })
    if ($busy.Count) { $script:status.Text = 'That document is still being worked on. Try again in a moment.'; return $true }
    $script:verifyAnswers = @{}
    $steps = @(Get-VerifySteps $records)
    foreach ($record in $records) { if (Test-Path -LiteralPath (Get-AnswerFile $record)) { $left = $true } }
    if (-not @($steps | Where-Object { $_.What -ne 'look' }).Count) {
        if ($left) { foreach ($record in $records) { Submit-Answers $record } }
        if (-not $steps.Count) { return [bool]$left }
    }
    # What is already at Circle back stays out of the way while anything else waits.
    $circledAway = 0
    $waiting = @($steps | Where-Object { (Get-StepState $_ $script:verifyAnswers) -ne 'circle' })
    if (@($waiting | Where-Object { $_.What -ne 'look' }).Count) {
        $circledAway = $steps.Count - $waiting.Count
        $steps = $waiting
    }
    $steps = @($steps | Where-Object { Test-KeyStep $_ }) + @($steps | Where-Object { -not (Test-KeyStep $_) })
    $total = Get-VerifyTotal $records
    $here = @($steps | Where-Object { $_.What -eq 'spot' -or $_.What -eq 'caption' }).Count
    $settledBefore = [Math]::Max(0, $total - $here - $circledAway)
    $body = @'
<DockPanel Margin="22,16,22,18">
  <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12">
    <Image x:Name="Cat" DockPanel.Dock="Right" Width="100" Height="92" Margin="12,0,0,0" RenderOptions.BitmapScalingMode="HighQuality"/>
    <Image x:Name="Warn" DockPanel.Dock="Left" Width="44" Height="44" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
    <StackPanel VerticalAlignment="Center">
      <TextBlock x:Name="Title" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="20" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
      <TextBlock x:Name="Where" Foreground="{StaticResource Muted}" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
    </StackPanel>
  </DockPanel>
  <StackPanel x:Name="Progress" DockPanel.Dock="Top" Margin="0,0,0,12">
    <TextBlock x:Name="Count" Foreground="{StaticResource Cream}" TextWrapping="Wrap" Margin="0,0,0,5"/>
    <ProgressBar x:Name="Done" Height="8" Minimum="0"/>
  </StackPanel>
  <DockPanel DockPanel.Dock="Bottom" Margin="0,16,0,0">
    <Button x:Name="Finish" DockPanel.Dock="Right" Content="Finish later" Margin="10,0,0,0" ToolTip="What you answered is saved now. The rest waits in Resume, Documents."/>
    <Button x:Name="Back" DockPanel.Dock="Left" Content="Back" Margin="0,0,10,0"/>
    <Button x:Name="Skip" DockPanel.Dock="Left" Content="Skip" Margin="0,0,10,0"/>
    <Button x:Name="CircleAll" DockPanel.Dock="Left" Content="Send all to Circle back" HorizontalAlignment="Left" ToolTip="Every spot and caption you have not answered goes to Circle back, and this window closes"/>
  </DockPanel>
  <StackPanel DockPanel.Dock="Bottom">
    <TextBlock x:Name="Reads" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <Grid x:Name="Readings" Margin="0,8,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="130"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <Grid.RowDefinitions><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
      <TextBlock Text="First reading" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
      <TextBlock x:Name="First" Grid.Column="1" FontSize="17" TextWrapping="Wrap" Margin="0,3"/>
      <TextBlock x:Name="FirstScore" Grid.Column="2" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
      <TextBlock Grid.Row="1" Text="Second reading" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
      <TextBlock x:Name="Second" Grid.Row="1" Grid.Column="1" FontSize="17" TextWrapping="Wrap" Margin="0,3"/>
      <TextBlock x:Name="SecondScore" Grid.Row="1" Grid.Column="2" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
    </Grid>
    <TextBlock x:Name="Hint" Foreground="{StaticResource Muted}" FontSize="12" TextWrapping="Wrap" Margin="0,8,0,6"/>
    <TextBox x:Name="Answer" Height="40" FontSize="18"/>
    <StackPanel x:Name="Quick" Orientation="Horizontal" Margin="0,10,0,0">
      <Button x:Name="Sign" Content="Signature [s]" Margin="0,0,10,0" ToolTip="Puts [s] in the box. Type the name after it if you know it."/>
      <Button x:Name="Nothing" Content="Nothing there" Margin="0,0,10,0" ToolTip="A speck or a ruled line, not writing"/>
      <Button x:Name="Whole" Content="See it on the whole page"/>
    </StackPanel>
    <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
      <Button x:Name="Save" Content="Save" Style="{StaticResource Primary}" IsDefault="True" Margin="0,0,10,0"/>
      <Button x:Name="UseFirst" Content="Use first reading" Margin="0,0,10,0"/>
      <CheckBox x:Name="Circle" Content="Also send to Circle back" VerticalAlignment="Center" ToolTip="Tick it, then answer or Skip as usual. Your own AI assistant gets it too, from Resume, Documents, Circle back."/>
    </StackPanel>
  </StackPanel>
  <Border x:Name="Frame" Style="{StaticResource Card}" Padding="10" Cursor="Hand" ToolTip="Click to see the whole page"><Viewbox x:Name="Picture" StretchDirection="Both"/></Border>
</DockPanel>
'@
    $box = New-Window 'Title="Please verify - Purrscripter" Width="820" Height="720" MinWidth="640" MinHeight="620" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $script:verify = @{ Box = $box; Steps = $steps; At = 0; Records = $records; Empty = $false; All = $script:verifyAnswers
        Total = $total; SettledBefore = $settledBefore; CircledBefore = $circledAway }
    foreach ($name in 'Title', 'Where', 'First', 'FirstScore', 'Second', 'SecondScore', 'Hint', 'Answer', 'Save', 'UseFirst', 'Circle', 'Back', 'Skip', 'Finish', 'Readings', 'Picture', 'Frame', 'Reads', 'Quick', 'Sign', 'Nothing', 'Whole', 'Progress', 'Count', 'Done', 'CircleAll') { $script:verify[$name] = $box.FindName($name) }
    $box.FindName('Cat').Source = Get-Picture 'mascot-documents.png'
    $box.FindName('Warn').Source = $script:warnIcon
    $script:verify.Save.Add_Click({ Save-VerifyAnswer 'typed' })
    $script:verify.UseFirst.Add_Click({ Save-VerifyAnswer 'first' })
    $script:verify.Sign.Add_Click({ $a = $script:verify.Answer; $a.Text = '[s]'; [void]$a.Focus(); $a.CaretIndex = $a.Text.Length })
    $script:verify.Nothing.Add_Click({ $script:verify.Answer.Text = ''; $script:verify.Empty = $true; Save-VerifyAnswer 'typed' })
    $script:verify.Whole.Add_Click({ $step = $script:verify.Steps[$script:verify.At]; Show-FullPage $step.Page $(if ($step.Item) { $step.Item.box }) $script:verify.Box })
    $script:verify.Back.Add_Click({ if ($script:verify.At) { $script:verify.At--; Show-VerifyStep } })
    $script:verify.Skip.Add_Click({ Skip-Verify })
    $script:verify.CircleAll.Add_Click({ Send-AllToCircle })
    $script:verify.Finish.Add_Click({ $script:verify.Box.Close() })
    $script:verify.Answer.Add_TextChanged({ if ($script:verify) { $script:verify.Empty = $false } })
    $script:verify.Frame.Add_MouseLeftButtonUp({ $step = $script:verify.Steps[$script:verify.At]; Show-FullPage $step.Page $(if ($step.Item) { $step.Item.box }) $script:verify.Box })
    $box.Add_Closed({
        $finished = $script:verify.Records
        $script:verify = $null
        $script:pageShown = $null; $script:pageBitmap = $null
        foreach ($record in $finished) { Submit-Answers $record }
    })
    Initialize-VerifyCount
    Show-VerifyStep
    # Not a dialog, so the main window stays usable.
    $box.Show()
    return $true
}

function Show-VerifyStep {
    $v = $script:verify
    $step = $v.Steps[$v.At]
    $page = $step.Page
    $spot = $step.What -eq 'spot' -or $step.What -eq 'check'
    $v.Title.Text = switch ($step.What) {
        'spot'    { "Page $($page.page): please verify" }
        'check'   { "Page $($page.page): quick check" }
        'caption' { "Page $($page.page): describe this picture" }
        'look'    { "Page $($page.page): too faint to read" }
    }
    if ($spot -and $step.Item.row) { $v.Title.Text = "Page $($page.page), line $($step.Item.row) of $($step.Item.rows): $(if ($step.What -eq 'check') { 'quick check' } else { 'please verify' })" }
    $v.Reads.Text = if ($spot -and $step.Item.reads) { "The line reads:  $($step.Item.reads)" } else { '' }
    $v.Reads.Visibility = if ($v.Reads.Text) { 'Visible' } else { 'Collapsed' }
    $v.Quick.Visibility = if ($spot) { 'Visible' } else { 'Collapsed' }
    $kind = if ($spot) { "$($script:kindNames[[string]$step.Item.kind])  -  " }
    # This page's place in its document, and how much of the page is still to do.
    $onPage = [int]$v.PageOpen["$($step.Record)|$($page.page)"]
    $v.Where.Text = "$($kind)Page $($page.page) of $(@($step.View.pages).Count), $onPage left on it  -  $($step.View.name)"
    Show-VerifyCount
    $v.Where.ToolTip = [string]$page.source
    $v.Back.IsEnabled = $v.At -gt 0
    $v.Readings.Visibility = if ($spot) { 'Visible' } else { 'Collapsed' }
    $v.UseFirst.Visibility = $v.Readings.Visibility
    foreach ($name in 'Answer', 'Save', 'Circle') { $v[$name].Visibility = if ($step.What -eq 'look') { 'Collapsed' } else { 'Visible' } }
    $v.Skip.Content = if ($step.What -eq 'look') { 'Next' } else { 'Skip' }
    $v.Finish.Content = if ($v.At -eq $v.Steps.Count - 1) { 'Finish' } else { 'Finish later' }
    $text = ''
    $earlier = $null
    $circled = if ($spot) { $step.Item.how -eq 'circle back' -or [bool]$step.Item.circle } else { [bool]$page.circle }
    if ($spot) {
        $item = $step.Item
        $v.First.Text = [string]$item.first
        $v.FirstScore.Text = '{0:n0}% sure' -f [Math]::Floor(100 * [double]$item.score)
        $v.Second.Text = if ($item.second) { [string]$item.second } else { 'none' }
        $v.Second.Foreground = if ($item.second) { '#F4F6FF' } else { '#AAB0CC' }
        $v.SecondScore.Text = if ($item.second) { 'gives no score' } else { '' }
        $v.Hint.Text = if ($step.What -eq 'check') { 'Nobody doubted this number. It was picked at random to catch mistakes that look certain.' }
            elseif ($item.how -eq 'circle back') { 'This one was sent to Circle back. You can still settle it here.' }
            elseif ($item.second -and $item.second -cne $item.first) { 'The two readings differ. The box holds the second one; change it to what the page says.' }
            else { 'Change it to what the page says, then Save.' }
        $text = if ($item.second -and $step.What -ne 'check') { [string]$item.second } else { [string]$item.first }
        $earlier = $v.All[$step.Record].flags[[string]$item.id]
        $v.Picture.Child = New-LinePicture $page $item
    } else {
        $v.Hint.Text = if ($step.What -eq 'caption') { 'Say what it shows. It goes into the Markdown and JSON, marked as written by you.' }
            else { 'Too little could be read here to trust, so no text was made up for it. Page tools in Resume, Documents can turn it, crop it or try it lighter or darker.' }
        $earlier = $v.All[$step.Record].captions[[string]$page.page]
        $v.Picture.Child = New-Marked (Get-PagePicture $page) $null
    }
    if ($earlier -and $null -ne $earlier.text) { $text = [string]$earlier.text }
    if ($earlier) { $circled = [bool]$earlier.circle -or $earlier.how -eq 'circle back' }
    $v.Circle.IsChecked = $circled
    $v.Answer.Text = $text
    $v.Empty = $false
    [void]$v.Answer.Focus()
    $v.Answer.SelectAll()
}

# Counted once when the window opens, then only the step just answered is counted again. Thousands of spots stay quick.
function Initialize-VerifyCount {
    $v = $script:verify
    $v.State = New-Object string[] $v.Steps.Count
    $v.Tally = @{ done = $v.SettledBefore; circle = $v.CircledBefore; open = 0 }
    $v.PageOpen = @{}
    $v.KeyOpen = 0
    for ($i = 0; $i -lt $v.Steps.Count; $i++) { Update-VerifyCount $i }
}

function Update-VerifyCount([int]$at) {
    $v = $script:verify
    $step = $v.Steps[$at]
    $now = Get-StepState $step $v.All
    $was = $v.State[$at]
    if ($now -eq $was) { return }
    $key = "$($step.Record)|$($step.Page.page)"
    $first = [int](Test-KeyStep $step)
    if ($was) { $v.Tally[$was]--; if ($was -eq 'open') { $v.PageOpen[$key]--; $v.KeyOpen -= $first } }
    if ($now) { $v.Tally[$now]++; if ($now -eq 'open') { $v.PageOpen[$key]++; $v.KeyOpen += $first } }
    $v.State[$at] = $now
}

function Show-VerifyCount {
    $v = $script:verify
    $done = $v.Tally.done; $circled = $v.Tally.circle; $open = $v.Tally.open
    $total = $done + $circled + $open
    $v.Progress.Visibility = if ($total) { 'Visible' } else { 'Collapsed' }
    $percent = if ($total) { [Math]::Floor(100 * ($done + $circled) / $total) } else { 0 }
    $parts = @(('{0:n0} left of {1:n0}' -f $open, $total))
    if ($v.KeyOpen) { $parts += '{0:n0} dates and numbers first' -f $v.KeyOpen }
    $parts += '{0:n0} settled' -f $done
    if ($circled) { $parts += '{0:n0} at Circle back' -f $circled }
    $v.Count.Text = ($parts -join '   -   ') + "   ($percent%)"
    $v.Done.Maximum = [Math]::Max(1, $total)
    $v.Done.Value = $done + $circled
    $v.CircleAll.IsEnabled = $open -gt 0
}

# Everything not answered yet goes to Circle back. Quick checks stay: nobody doubted those numbers.
function Send-AllToCircle {
    $v = $script:verify
    $open = @($v.Steps | Where-Object { (Get-StepState $_ $v.All) -eq 'open' })
    if (-not $open.Count) { return }
    if (-not (Ask-Doc ('Send all {0:n0} unanswered spots and captions to Circle back? Their text stays marked unverified until it is settled.' -f $open.Count))) { return }
    $changed = @{}
    foreach ($step in $open) {
        $answers = $v.All[$step.Record]
        if ($step.What -eq 'caption') { $answers.captions[[string]$step.Page.page] = @{ how = 'circle back' } }
        else {
            $id = [string]$step.Item.id
            $answers.flags[$id] = @{ how = 'circle back'; circle = $true }
            $answers.skipped.Remove($id)
        }
        $changed[$step.Record] = $true
    }
    foreach ($record in $changed.Keys) { Write-Answers $record $v.All[$record] }
    $v.Box.Close()
}

function Save-VerifyAnswer([string]$how) {
    $v = $script:verify
    $step = $v.Steps[$v.At]
    $answers = $v.All[$step.Record]
    $text = $v.Answer.Text.Trim()
    $circle = [bool]$v.Circle.IsChecked
    if ($step.What -eq 'caption') {
        if (-not $text -and -not $circle) { $v.Hint.Text = 'Type a caption, or tick Circle back and press Save, or Skip.'; return }
        $answers.captions[[string]$step.Page.page] = if (-not $text) { @{ how = 'circle back' } } else { @{ text = $text; by = 'user'; circle = $circle } }
    } else {
        $item = $step.Item
        if ($how -eq 'typed') {
            if (-not $text -and -not $v.Empty) { $v.Hint.Text = 'The box is empty. Press Save again if there is nothing at that spot.'; $v.Empty = $true; return }
            if ($text -ceq $item.first) { $how = 'first' } elseif ($item.second -and $text -ceq $item.second) { $how = 'second' }
        }
        $answers.flags[[string]$item.id] = if ($how -eq 'typed') { @{ how = $how; text = $text; circle = $circle } } else { @{ how = $how; circle = $circle } }
        $answers.skipped.Remove([string]$item.id)
    }
    Write-Answers $step.Record $answers
    Move-Verify
}

# Skipping is a step too: it is logged, and with Circle back ticked the spot goes there still open.
function Skip-Verify {
    $v = $script:verify
    $step = $v.Steps[$v.At]
    if ($step.What -ne 'look') {
        $answers = $v.All[$step.Record]
        $circle = [bool]$v.Circle.IsChecked
        if ($step.What -eq 'caption') {
            $id = [string]$step.Page.page
            if ($answers.captions.ContainsKey($id) -and $answers.captions[$id].text) { $answers.captions[$id].circle = $circle }
            elseif ($circle) { $answers.captions[$id] = @{ how = 'circle back' } }
        } else {
            $id = [string]$step.Item.id
            $had = $answers.flags[$id]
            if ($had -and $had.how -ne 'circle back') { $had.circle = $circle }
            elseif ($circle) { $answers.flags[$id] = @{ how = 'circle back'; circle = $true; skipped = $true }; $answers.skipped.Remove($id) }
            else { $answers.flags.Remove($id); $answers.skipped[$id] = $true }
        }
        Write-Answers $step.Record $answers
    }
    Move-Verify
}

function Move-Verify {
    Update-VerifyCount $script:verify.At
    if ($script:verify.At -ge $script:verify.Steps.Count - 1) { $script:verify.Box.Close(); return }
    $script:verify.At++
    Show-VerifyStep
}
