# Resume, Documents: earlier document jobs, where their files are, what still waits, Circle back and the log.
# Loaded by Transcriber.ps1.

$script:historyVideos.Add_Click({ $script:historyKind = 'videos'; Show-Job 0 })
$script:historyDocs.Add_Click({ $script:historyKind = 'documents'; Show-Job 0 })
$script:docVerifyAll.Add_Click({ if (-not (Show-Verify $script:docOpen)) { $script:jobTitle.Text = 'Nothing waits for you in this job.' } })
$script:docRunMissed.Add_Click({ Start-DocMissed })
$script:docCopyLog.Add_Click({ Copy-DocLog })
$script:docOpen = @()
$script:docMissed = @()

function Set-HistoryButtons([bool]$docs) {
    $script:historyVideos.Background = if ($docs) { 'Transparent' } else { '#66B87A56' }
    $script:historyDocs.Background = if ($docs) { '#66B87A56' } else { 'Transparent' }
    $script:docActions.Visibility = if ($docs) { 'Visible' } else { 'Collapsed' }
    $script:videoActions.Visibility = if ($docs) { 'Collapsed' } else { 'Visible' }
}

function Format-Count([int]$n, [string]$one, [string]$many) { "$n $(if ($n -eq 1) { $one } else { $many })" }

function New-LinkLine([string]$text, [string]$path) {
    $there = Test-Path -LiteralPath $path
    $line = New-Text $(if ($there) { $text } else { "$text  (moved or deleted)" }) $(if ($there) { '#D3D8EE' } else { '#8F96B8' }) 12
    $line.HorizontalAlignment = 'Left'
    if ($there) {
        $line.Tag = $path
        $line.Cursor = 'Hand'
        $line.ToolTip = "Show in Explorer: $path"
        $line.Add_MouseEnter({ $this.TextDecorations = [Windows.TextDecorations]::Underline })
        $line.Add_MouseLeave({ $this.TextDecorations = $null })
        $line.Add_MouseLeftButtonUp({ Open-InExplorer $this.Tag })
    }
    $line
}

function Show-DocJob($jobs, [int]$number) {
    $script:docOpen = @(); $script:docMissed = @()
    $script:docVerifyAll.IsEnabled = $false; $script:docRunMissed.IsEnabled = $false
    $script:docCopyLog.IsEnabled = Test-Path -LiteralPath (Join-Path $script:docData 'logs\share_log.csv')
    $panel = $script:jobFiles
    $panel.Children.Clear()
    $script:jobChecks = @()
    $script:jobTotals.Text = ''
    if (-not $jobs.Count) { $script:jobTitle.Text = 'No documents yet. They appear here after your next run.'; return }
    $script:docJob = $jobs[$number]
    $data = Read-Job $jobs[$number]
    $entries = @(Get-JobFiles $data)
    # Joined pictures share one record and one line.
    $seen = @{}; $index = 0; $things = @()
    foreach ($entry in $entries) {
        if ($entry.record -and $seen.ContainsKey([string]$entry.record)) { continue }
        if ($entry.record) { $seen[[string]$entry.record] = $true }
        $file = Get-Item -LiteralPath $entry.path -Force -ErrorAction SilentlyContinue
        $things += @{ Item = $entry; Path = $entry.path; Index = ($index++); Size = $(if ($file) { $file.Length } else { 0 }) }
    }
    $pages = 0; $open = 0; $done = 0; $circle = 0; $folder = $null
    foreach ($thing in @(Get-SortOrder $things)) {
        $entry = $thing.Item
        $view = if ($entry.record) { Read-DocView ([string]$entry.record) }
        $sources = if ($view) { @($view.sources) } else { @([string]$entry.path) }
        $waits = 0
        if ($view) {
            $done++
            $pages += @($view.pages).Count
            $circle += $view.circle
            $waits = $view.open + $view.captions + $view.spot_checks
            $open += $view.open + $view.captions
            if ($waits) { $script:docOpen += [string]$entry.record }
        } else { $script:docMissed += [string]$entry.path }
        if ($script:hideDone -and $view -and -not $waits) { continue }
        if ($script:grouped -and $thing.Folder -ne $folder) { $folder = $thing.Folder; [void]$panel.Children.Add((New-FolderHeader $folder)) }

        $lines = New-Object Windows.Controls.StackPanel
        $lines.Margin = '6,8,0,8'
        [void]$lines.Children.Add((New-Text $(if ($view) { $view.name } else { [IO.Path]::GetFileName([string]$entry.path) }) '#F4F6FF'))
        if ($view) {
            foreach ($out in $view.outputs.PSObject.Properties) {
                $file = Get-Item -LiteralPath $out.Value -Force -ErrorAction SilentlyContinue
                $word = @{ pdf = 'PDF'; md = 'Markdown'; json = 'JSON' }[$out.Name]
                [void]$lines.Children.Add((New-LinkLine "$word$(if ($file) { ", $(Format-DocSize $file.Length)" })  -  $([IO.Path]::GetDirectoryName([string]$out.Value))" ([string]$out.Value)))
            }
        }
        foreach ($source in @($sources | Select-Object -First 3)) {
            $file = Get-Item -LiteralPath $source -Force -ErrorAction SilentlyContinue
            [void]$lines.Children.Add((New-LinkLine "Original: $([IO.Path]::GetFileName([string]$source))$(if ($file) { ", $(Format-DocSize $file.Length)" })  -  $([IO.Path]::GetDirectoryName([string]$source))" ([string]$source)))
        }
        if ($sources.Count -gt 3) { [void]$lines.Children.Add((New-Text "and $($sources.Count - 3) more" '#AAB0CC' 12)) }
        if ($view) {
            $parts = @(Format-Count @($view.pages).Count 'page' 'pages')
            if ($view.open) { $parts += "$($view.open) to verify" }
            if ($view.captions) { $parts += Format-Count $view.captions 'caption to write' 'captions to write' }
            if ($view.spot_checks) { $parts += Format-Count $view.spot_checks 'quick check' 'quick checks' }
            if ($view.circle) { $parts += "$($view.circle) at Circle back" }
            if (@($view.unreadable).Count) { $parts += "too faint to read: page $($view.unreadable -join ', ')" }
            $settled = -not $view.open -and -not $view.captions
            $mark = if ($settled) { [string][char]0x2714 } else { [string][char]0x25CB }
            [void]$lines.Children.Add((New-Text "$mark  $($parts -join ', ')" $(if ($settled) { '#8BE9D6' } else { '#F39A8B' }) 12))
        } else {
            $why = if (-not (Test-Path -LiteralPath $entry.path)) { 'the file is no longer there' }
                elseif ($entry.record) { 'its saved pages are gone' }
                elseif ($entry.status -eq 'failed') { "failed, $($entry.why)" } elseif ($entry.status -eq 'stopped') { 'stopped before it finished' } else { 'not run' }
            [void]$lines.Children.Add((New-Text "$([string][char]0x25CB)  Missed: $why" '#F39A8B' 12))
        }

        $row = New-Object Windows.Controls.DockPanel
        $buttons = New-Object Windows.Controls.WrapPanel
        $buttons.VerticalAlignment = 'Center'
        $buttons.Margin = '0,0,8,0'
        [Windows.Controls.DockPanel]::SetDock($buttons, 'Right')
        if ($view) {
            $verify = New-SmallButton 'Verify' ([string]$entry.record)
            $verify.IsEnabled = $waits -gt 0
            $verify.Add_Click({ [void](Show-Verify @($this.Tag)) })
            $tools = New-SmallButton 'Page tools' ([string]$entry.record)
            $tools.ToolTip = 'Turn, crop, lighten, or do a page again'
            $tools.Add_Click({ Show-PageTools $this.Tag })
            $split = New-SmallButton 'Split' ([string]$entry.record)
            $split.IsEnabled = @($view.pages).Count -gt 1
            $split.ToolTip = 'Make smaller documents out of these pages, any way you like'
            $split.Add_Click({ Show-Split $this.Tag })
            foreach ($button in $verify, $tools, $split) { [void]$buttons.Children.Add($button) }
        }
        [void]$row.Children.Add($buttons)
        [void]$row.Children.Add($lines)
        [void]$panel.Children.Add($row)
    }
    $script:jobTitle.Text = "$($data.title)  -  $(Format-Count $done 'document' 'documents') finished$(if ($script:docMissed.Count) { ", $($script:docMissed.Count) missed" })"
    $script:jobTotals.Text = "Documents: $done     Pages: $pages     Waiting for you: $open     At Circle back: $circle"
    $script:docVerifyAll.IsEnabled = $script:docOpen.Count -gt 0
    $script:docRunMissed.IsEnabled = @($script:docMissed | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0
}

# Sends missed documents back through the list, on the same job.
function Start-DocMissed {
    $waiting = @($script:rows | Where-Object { $_.Status -ne 'Done' -and $_.Status -ne 'Failed' } | ForEach-Object { $_.FilePath })
    $again = @($script:docMissed | Where-Object { (Test-Path -LiteralPath $_) -and $waiting -notcontains $_ })
    if (-not $again.Count) { $script:jobTitle.Text = 'Those files are gone or already waiting.'; return }
    $job = $script:docJob
    $before = $script:rows.Count
    $script:dropNumber++
    Add-Video $again
    for ($i = $before; $i -lt $script:rows.Count; $i++) { $script:rows[$i].Job = $job }
    Show-Tab 'new'
    if (-not $script:running) { $script:start.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
}

function Copy-DocLog {
    $file = Join-Path $script:docData 'logs\share_log.csv'
    if (-not (Test-Path -LiteralPath $file)) { $script:jobTitle.Text = 'There is no log yet.'; return }
    try {
        [Windows.Clipboard]::SetText([IO.File]::ReadAllText($file))
        $script:jobTitle.Text = 'Log copied. Paste it to Claude. It has scores and short fixes like 8 -> 6, no file names and no document text.'
    } catch { $script:jobTitle.Text = 'The clipboard is busy. Try again.' }
}

# ---- Circle back. ----

function Show-DocCircle([string]$job) {
    $data = Read-Job $job
    $records = @(Get-JobFiles $data | ForEach-Object { [string]$_.record } | Where-Object { $_ } | Select-Object -Unique)
    if (@($records | Where-Object { Test-DocBusy $_ }).Count) { $script:jobTitle.Text = 'Still saving. Try again in a moment.'; return }
    # A set made earlier is opened again while it has answers to come, so its tags still match a reply.
    if ($data.bundle -and (Test-Path -LiteralPath (Join-Path $data.bundle 'bundle.json'))) {
        $made = [IO.File]::ReadAllText((Join-Path $data.bundle 'bundle.json')) | ConvertFrom-Json
        if (@($made.items.PSObject.Properties | Where-Object { -not $_.Value.done }).Count) { Show-DocBundle $job $data.bundle $false; return }
    }
    New-DocBundle $job
}

function New-DocBundle([string]$job) {
    $records = @(Get-JobFiles (Read-Job $job) | ForEach-Object { [string]$_.record } | Where-Object { $_ } | Select-Object -Unique |
        Where-Object { $view = Read-DocView $_; $view -and ($view.circle -or $view.captions) })
    if (-not $records.Count) { $script:jobTitle.Text = 'Nothing in this job was sent to Circle back.'; return }
    $to = Join-Path $script:docData "circle_back\$(Get-Date -Format 'yyyy-MM-dd_HHmmss')"
    $script:jobTitle.Text = 'Collecting pictures...'
    try {
        [void](Start-DocTask (@('circle') + $records + @('--to', $to)) $null {
            param($task)
            if (-not $task.Finished) { $script:jobTitle.Text = "Could not collect them. $($task.Error)"; return }
            $data = Read-Job $task.Tag.Job
            $data | Add-Member bundle $task.Tag.To -Force
            Write-Job $task.Tag.Job $data
            Show-Job $script:shownJob
            Show-DocBundle $task.Tag.Job $task.Tag.To $true
        } @{ Job = $job; To = $to })
    } catch { $script:jobTitle.Text = $_.Exception.Message }
}

function Show-DocBundle([string]$job, [string]$folder, [bool]$fresh) {
    $body = @'
<DockPanel Margin="20,16,20,18">
  <TextBlock DockPanel.Dock="Top" Text="Circle back" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="20" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
  <TextBlock x:Name="Lead" DockPanel.Dock="Top" TextWrapping="Wrap" Margin="0,4,0,12" Foreground="{StaticResource Muted}"/>
  <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
    <Button x:Name="Close" DockPanel.Dock="Right" Content="Close" IsCancel="True" Margin="10,0,0,0"/>
    <Button x:Name="Match" DockPanel.Dock="Right" Content="Put the reply in" Style="{StaticResource Primary}" IsEnabled="False"/>
    <TextBlock x:Name="Note" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
  </DockPanel>
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <DockPanel Margin="0,0,0,8">
      <Button x:Name="Copy" DockPanel.Dock="Right" Content="Copy prompt" Margin="10,0,0,0"/>
      <Button x:Name="Pictures" DockPanel.Dock="Right" Content="Open the pictures" Margin="10,0,0,0"/>
      <Button x:Name="Again" DockPanel.Dock="Right" Content="Make a new set" ToolTip="For spots you sent to Circle back after this set was made"/>
      <TextBlock Text="1. Give these to your AI assistant" VerticalAlignment="Center" Foreground="{StaticResource Cream}"/>
    </DockPanel>
    <TextBox x:Name="Prompt" Grid.Row="1" IsReadOnly="True" AcceptsReturn="True" TextWrapping="Wrap" FontFamily="Consolas" FontSize="12.5" Padding="8" VerticalScrollBarVisibility="Auto"/>
    <TextBlock Grid.Row="2" Text="2. Paste its whole reply here" Foreground="{StaticResource Cream}" Margin="0,14,0,8"/>
    <TextBox x:Name="Reply" Grid.Row="3" AcceptsReturn="True" TextWrapping="Wrap" FontFamily="Consolas" FontSize="12.5" VerticalScrollBarVisibility="Auto"/>
  </Grid>
</DockPanel>
'@
    # The rounded text box is made for one line; these two scroll.
    $body = $body -replace '<TextBox x:Name="(Prompt|Reply)"', '<TextBox x:Name="$1" Background="#202854" BorderBrush="#4A548A" Style="{x:Null}" Foreground="#F4F6FF" CaretBrush="#FCE3B6"'
    $box = New-Window 'Title="Circle back - Purrscripter" Width="860" Height="700" MinWidth="620" MinHeight="480" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $script:circle = @{ Box = $box; Job = $job; Folder = $folder }
    foreach ($name in 'Lead', 'Note', 'Prompt', 'Reply', 'Match', 'Copy', 'Pictures', 'Again', 'Close') { $script:circle[$name] = $box.FindName($name) }
    $pictures = @(Get-ChildItem -LiteralPath $folder -Filter *.jpg | ForEach-Object { $_.Name })
    $when = (Get-Item -LiteralPath $folder).CreationTime.ToString('MMM d, h:mm tt')
    $script:circle.Lead.Text = "Copy the prompt and attach the $(Format-Count $pictures.Count 'picture' 'pictures') ($($pictures -join ', ')). They show parts of your documents, and nothing is sent until you send it.$(if (-not $fresh) { " This set was made $when." })"
    $script:circle.Again.Visibility = if ($fresh) { 'Collapsed' } else { 'Visible' }
    $script:circle.Prompt.Text = [IO.File]::ReadAllText((Join-Path $folder 'prompt.txt'))
    $script:circle.Copy.Add_Click({
        try { [Windows.Clipboard]::SetText($script:circle.Prompt.Text); $script:circle.Note.Text = 'Prompt copied.' } catch { $script:circle.Note.Text = 'The clipboard is busy. Try again.' }
    })
    $script:circle.Pictures.Add_Click({ Start-Process explorer.exe ('"{0}"' -f $script:circle.Folder) })
    $script:circle.Again.Add_Click({ $job = $script:circle.Job; $script:circle.Box.Close(); New-DocBundle $job })
    $script:circle.Reply.Add_TextChanged({ $script:circle.Match.IsEnabled = $script:circle.Reply.Text.Trim().Length -gt 0 })
    $script:circle.Close.Add_Click({ $script:circle.Box.Close() })
    $script:circle.Match.Add_Click({ Send-DocReply })
    [void]$box.ShowDialog()
    $script:circle = $null
    if ($script:resumeView.Visibility -eq 'Visible') { Show-Job $script:shownJob }
}

function Send-DocReply {
    $script:circle.Match.IsEnabled = $false
    $script:circle.Note.Text = 'Matching...'
    $file = Join-Path $script:circle.Folder 'reply.txt'
    [IO.File]::WriteAllText($file, $script:circle.Reply.Text)
    try {
        [void](Start-DocTask @('match', $script:circle.Folder, $file) {
            param($task, $kind, $text)
            if ($kind -eq 'MATCHED') { $task.Tag.Result = $text | ConvertFrom-Json }
        } {
            param($task)
            $result = $task.Tag.Result
            $said = if (-not $result) { if ($task.Error) { $task.Error } else { 'The reply could not be used.' } }
                else {
                    $text = "$(Format-Count $result.matched 'answer' 'answers') put in and marked as written by an AI."
                    if (@($result.differed).Count) { $text += " Your own answer was kept where the AI read it differently: $($result.differed -join ', ')." }
                    if (@($result.unsure).Count) { $text += " Unsure: $($result.unsure -join ', ')." }
                    if (@($result.left).Count) { $text += " Still open: $(@($result.left).Count)." }
                    if (@($result.unknown).Count) { $text += " Did not belong here: $($result.unknown -join ', ')." }
                    $text
                }
            if ($script:circle) {
                $script:circle.Note.Text = $said
                if ($result -and $result.matched) { $script:circle.Reply.Text = '' } else { $script:circle.Match.IsEnabled = $true }
            } else { $script:status.Text = $said }
        } @{ Result = $null })
    } catch { $script:circle.Note.Text = $_.Exception.Message }
}
