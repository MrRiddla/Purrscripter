# The corrections window: speaker names and unclear lines, settled after a run.
# Loaded by Transcriber.ps1, which supplies New-Window, Get-Picture and Set-TitleBar.

$script:shakyBelow = 0.5   # matches SHAKY in worker.py
$script:finishBox = $null
$script:fixer = $null      # a second copy of worker.py, for rewriting files and second tries
$script:fixPending = $null
$script:modelChoice = ''   # "fast" or "careful" once someone has answered the download question
$script:clip = Join-Path ([IO.Path]::GetTempPath()) "purrscripter-clip-$PID.wav"
$script:player = New-Object System.Media.SoundPlayer

# Plays a stretch of the recording. ffmpeg cuts it out, so any format it can read will play.
function Play-Part([string]$media, [double]$from, [double]$to) {
    $script:player.Stop()
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $start = [Math]::Max(0, $from).ToString($invariant)
    $length = [Math]::Max(1.5, $to - [Math]::Max(0, $from)).ToString($invariant)
    & ffmpeg -hide_banner -loglevel error -nostdin -y -ss $start -t $length -i $media -vn -ac 1 -ar 22050 $script:clip
    if ($LASTEXITCODE) {
        Set-Note 'Could not play that part. Was the recording moved?'
        return
    }
    $script:player.SoundLocation = $script:clip
    $script:player.Play()
}

function Set-Note([string]$text) {
    if ($script:finishBox) { $script:finishBox.FindName('Note').Text = $text }
}

function Start-Fixer {
    if ($script:fixer -and -not $script:fixer.HasExited) { return }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = (Get-Command python).Source
    $info.Arguments = '"{0}"' -f (Join-Path $PSScriptRoot 'worker.py')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    # Its own log, so it does not wipe the transcriber's.
    $info.EnvironmentVariables['TRANSCRIBER_LOG'] = Join-Path $PSScriptRoot 'corrections.log'
    $script:fixer = [System.Diagnostics.Process]::Start($info)
}

function Send-Fix([string]$command, $request) {
    Start-Fixer
    $line = $command + "`t" + (ConvertTo-Json $request -Compress -Depth 5) + "`n"
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($line)
    $script:fixer.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $script:fixer.StandardInput.BaseStream.Flush()
}

function Stop-Fixer {
    $script:fixPending = $null
    $script:fixTimer.Stop()
    if ($script:fixer -and -not $script:fixer.HasExited) { Stop-Tree $script:fixer }
    $script:fixer = $null
}

# A second try takes a while, so its answer is picked up by a timer.
$script:fixTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:fixTimer.Interval = [TimeSpan]::FromMilliseconds(200)
$script:fixTimer.Add_Tick({
    while ($script:fixPending -and $script:fixPending.IsCompleted) {
        $line = $script:fixPending.Result
        if ($null -eq $line) {
            Set-Note 'The second try stopped unexpectedly. Details are in corrections.log.'
            Complete-SecondTry
            break
        }
        $kind, $text = $line -split '\|', 2
        if ($kind -eq 'STATUS') {
            Set-Note $text
            $script:fixPending = $script:fixer.StandardOutput.ReadLineAsync()
            continue
        }
        $entry = $script:trying
        if ($kind -eq 'ASK') {
            $script:fixPending = $null
            $script:fixTimer.Stop()
            $choice = Select-Model
            if ($choice) {
                $script:modelChoice = $choice
                Start-SecondTry $entry
            } else {
                Set-Note 'No second try. Nothing was downloaded.'
                Complete-SecondTry
            }
            break
        }
        if ($kind -eq 'RERUN') {
            $result = $text | ConvertFrom-Json
            if (-not $result.text) { Set-Note 'The second try heard no words there.' }
            elseif ($result.text -ceq $entry.Original) { Set-Note 'The second try heard the same words. Tick "Right as written" if you agree.' }
            else {
                $entry.Box.Text = $result.text
                Set-Note "Second try is in the box (lowest word $([int]($result.sure * 100))% sure). Listen, then edit or keep it."
            }
        } else { Set-Note $text }
        Complete-SecondTry
    }
})

function Start-SecondTry($entry) {
    $script:trying = $entry
    $script:finishBox.FindName('Save').IsEnabled = $false
    Set-Note 'Getting ready to listen again...'
    Send-Fix 'rerun' @{ media = $entry.Media; start = $entry.Start; end = $entry.End; model = $script:modelChoice }
    $script:fixPending = $script:fixer.StandardOutput.ReadLineAsync()
    $script:fixTimer.Start()
}

# Asked once, when "Try again" is first used and the larger model is not on this computer.
function Select-Model {
    $body = @'
<StackPanel Margin="24,20,24,20">
  <TextBlock Text="Download the larger model?" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="18" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
  <TextBlock TextWrapping="Wrap" LineHeight="21" Margin="0,10,0,0" Text="Try again can use a larger, more careful model. It is about 3 GB, downloads once, and is slower to load. Keep the Finish up window open until it is done."/>
  <TextBlock TextWrapping="Wrap" LineHeight="21" Margin="0,8,0,0" Foreground="{StaticResource Muted}" Text="Or use the fast model you already have, on cleaned-up sound. Nothing to download."/>
  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
    <Button x:Name="Cancel" Content="Cancel" IsCancel="True" Margin="0,0,10,0"/>
    <Button x:Name="Fast" Content="Use the fast model" Margin="0,0,10,0"/>
    <Button x:Name="Get" Content="Download 3 GB" Style="{StaticResource Primary}"/>
  </StackPanel>
</StackPanel>
'@
    $box = New-Window 'Title="Try again - Purrscripter" Width="480" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($script:finishBox) { $box.Owner = $script:finishBox }
    $script:modelBox = $box
    $script:picked = ''
    $box.FindName('Cancel').Add_Click({ $script:modelBox.Close() })
    $box.FindName('Fast').Add_Click({ $script:picked = 'fast'; $script:modelBox.Close() })
    $box.FindName('Get').Add_Click({ $script:picked = 'careful'; $script:modelBox.Close() })
    [void]$box.ShowDialog()
    $script:modelBox = $null
    $script:picked
}

function Complete-SecondTry {
    $script:fixPending = $null
    $script:fixTimer.Stop()
    $script:trying = $null
    if ($script:finishBox) { $script:finishBox.FindName('Save').IsEnabled = $true }
}

function New-Text([string]$text, [string]$color, [double]$size = 13.5) {
    $block = New-Object Windows.Controls.TextBlock
    $block.Text = $text
    $block.Foreground = $color
    $block.FontSize = $size
    $block.TextWrapping = 'Wrap'
    $block
}

function New-SmallButton([string]$label, $tag) {
    $button = New-Object Windows.Controls.Button
    $button.Content = $label
    $button.Tag = $tag
    $button.Height = 30
    $button.Padding = '14,0'
    $button.Margin = '8,0,0,0'
    $button
}

# The two sections share one layout; only the accent color and the wording differ.
function New-Section([string]$title, [string]$color) {
    $edge = New-Object Windows.Controls.Border
    $edge.BorderBrush = $color
    $edge.BorderThickness = '4,0,0,0'
    $edge.CornerRadius = '4'
    $edge.Padding = '14,2,0,2'
    $edge.Margin = '0,14,0,0'
    $all = New-Object Windows.Controls.StackPanel
    $head = New-Text $title $color 15
    $head.FontWeight = 'Bold'
    $skip = New-Object Windows.Controls.CheckBox
    $skip.Content = 'Skip this section and leave the placeholders'
    $skip.Margin = '0,8,0,4'
    $skip.HorizontalAlignment = 'Left'
    $hint = New-Text 'Correct below, or switch on Skip.' '#AAB0CC' 12
    $hint.Margin = '0,2,0,0'
    $body = New-Object Windows.Controls.StackPanel
    $skip.Tag = $body
    $skip.Add_Click({ $this.Tag.IsEnabled = -not $this.IsChecked })
    foreach ($child in $head, $hint, $skip, $body) { [void]$all.Children.Add($child) }
    $edge.Child = $all
    @{ Frame = $edge; Body = $body; Skip = $skip }
}

function Get-Clock([double]$seconds) {
    $time = [TimeSpan]::FromSeconds([Math]::Floor($seconds))
    if ($time.TotalHours -ge 1) { $time.ToString('h\:mm\:ss') } else { $time.ToString('m\:ss') }
}

# A heading whose file name is a link that shows the recording in Explorer.
function New-FileLink([string]$lead, [string]$name, [string]$media, [double]$size) {
    $block = New-Text '' '#F4F6FF' $size
    [void]$block.Inlines.Add((New-Object Windows.Documents.Run $lead))
    $link = New-Object Windows.Documents.Hyperlink (New-Object Windows.Documents.Run $name)
    $link.Foreground = '#F39A8B'
    $link.Tag = $media
    $link.ToolTip = "Show in Explorer: $media"
    $link.Add_Click({ Open-InExplorer $this.Tag })
    [void]$block.Inlines.Add($link)
    $block
}

# Where a voice starts talking, so it can be found in the video. Long lists are cut short.
function Get-TurnTimes($times) {
    $all = @($times)
    $shown = @($all | Select-Object -First 6 | ForEach-Object { Get-Clock $_ }) -join ',  '
    if ($all.Count -gt 6) { $shown += "  and $($all.Count - 6) more" }
    "Talks at: $shown"
}

# What one finished file still needs from the person, or nothing.
function Read-Review([string]$path) {
    $data = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $speakers = @($data.lines | Where-Object { $null -ne $_.number } | ForEach-Object { [int]$_.number } | Sort-Object -Unique)
    $unclear = @()
    if ($data.mark) {
        for ($i = 0; $i -lt $data.lines.Count; $i++) {
            if (@($data.lines[$i].words | Where-Object { $_[1] -lt $script:shakyBelow }).Count) { $unclear += $i }
        }
    }
    if (-not $speakers.Count -and -not $unclear.Count) { return }
    @{ Path = $path; Data = $data; Speakers = $speakers; Unclear = $unclear }
}

function Add-FileCard($review, $panel) {
    $data = $review.Data
    $card = New-Object Windows.Controls.Border
    $card.Style = $script:finishBox.FindResource('Card')
    $card.Padding = '18,14,18,18'
    $card.Margin = '0,0,8,14'
    $stack = New-Object Windows.Controls.StackPanel
    $card.Child = $stack
    $name = New-FileLink 'File: ' $data.file $data.media 17
    $name.FontWeight = 'Bold'
    [void]$stack.Children.Add($name)
    $rule = New-Object Windows.Controls.Border
    $rule.Height = 1
    $rule.Background = '#4A548A'
    $rule.Margin = '0,8,0,0'
    [void]$stack.Children.Add($rule)
    $state = @{ Path = $review.Path; Names = @{}; Lines = @(); SkipNames = $null; SkipLines = $null }

    if ($review.Speakers.Count) {
        $section = New-Section 'Speaker labels' '#FCE3B6'
        $state.SkipNames = $section.Skip
        foreach ($number in $review.Speakers) {
            # The longest thing this voice says is the sample.
            $best = $data.lines | Where-Object { $_.number -eq $number } | Sort-Object { $_.end - $_.start } -Descending | Select-Object -First 1
            $row = New-Object Windows.Controls.StackPanel
            $row.Orientation = 'Horizontal'
            $row.Margin = '0,10,0,0'
            $label = New-Text "Speaker $number label:" '#F4F6FF'
            $label.Width = 130
            $label.VerticalAlignment = 'Center'
            $field = New-Object Windows.Controls.TextBox
            $field.Width = 260
            $field.Height = 32
            $field.Text = [string]$data.names."$number"
            $play = New-SmallButton 'Play' @($data.media, [double]$best.start, [Math]::Min([double]$best.end, $best.start + 8))
            $play.Add_Click({ Play-Part $this.Tag[0] $this.Tag[1] $this.Tag[2] })
            foreach ($child in $label, $field, $play) { [void]$row.Children.Add($child) }
            $said = [string]$best.text
            if ($said.Length -gt 140) { $said = $said.Substring(0, 140) + '...' }
            $sample = New-Text "$(Get-Clock $best.start)  `"$said`"" '#AAB0CC' 12.5
            $sample.FontFamily = 'Cascadia Mono, Consolas'
            $sample.Margin = '130,4,0,0'
            [void]$section.Body.Children.Add($row)
            [void]$section.Body.Children.Add($sample)
            $turns = @(); $previous = $null
            foreach ($line in $data.lines) {
                if ($line.number -eq $number -and $previous -ne $number) { $turns += [double]$line.start }
                $previous = $line.number
            }
            $times = New-Text (Get-TurnTimes $turns) '#FCE3B6' 12
            $times.Margin = '130,2,0,0'
            [void]$section.Body.Children.Add($times)
            $state.Names["$number"] = $field
        }
        [void]$stack.Children.Add($section.Frame)
    }

    if ($review.Unclear.Count) {
        $section = New-Section 'Unclear lines' '#F39A8B'
        $state.SkipLines = $section.Skip
        foreach ($index in $review.Unclear) {
            $line = $data.lines[$index]
            $doubts = @($line.words | Where-Object { $_[1] -lt $script:shakyBelow } |
                ForEach-Object { "'$(([string]$_[0]).Trim())' ($([int]($_[1] * 100))% sure)" }) -join ', '
            $who = if ($null -ne $line.number) { "Speaker $($line.number)" } else { '' }
            $head = New-Text "$(Get-Clock $line.start)  $who  -  unsure of $doubts" '#F39A8B' 12.5
            $head.Margin = '0,14,0,4'
            $original = -join @($line.words | ForEach-Object { $_[0] })
            $original = $original.Trim()
            $box = New-Object Windows.Controls.TextBox
            $box.Height = 32
            $box.FontFamily = 'Cascadia Mono, Consolas'
            $fixed = $data.texts."$index"
            $box.Text = if ($null -ne $fixed) { [string]$fixed } else { $original }
            $tools = New-Object Windows.Controls.StackPanel
            $tools.Orientation = 'Horizontal'
            $tools.Margin = '0,6,0,0'
            $right = New-Object Windows.Controls.CheckBox
            $right.Content = 'Right as written'
            $right.Margin = '0,0,8,0'
            $entry = @{ Index = $index; Box = $box; Right = $right; Original = $original; Before = $box.Text; Media = $data.media; Start = [double]$line.start; End = [double]$line.end }
            $play = New-SmallButton 'Click to hear' $entry
            $play.Add_Click({ $e = $this.Tag; Play-Part $e.Media ($e.Start - 0.3) ($e.End + 0.3) })
            $again = New-SmallButton 'Try again' $entry
            $again.ToolTip = 'Listen to this line again with cleaned-up sound. The first one takes longer while the model loads.'
            $again.Add_Click({
                if ($script:fixPending) { Set-Note 'One second try at a time. Wait for the current one.'; return }
                Start-SecondTry $this.Tag
            })
            foreach ($child in $right, $play, $again) { [void]$tools.Children.Add($child) }
            foreach ($child in $head, $box, $tools) { [void]$section.Body.Children.Add($child) }
            $state.Lines += $entry
        }
        [void]$stack.Children.Add($section.Frame)
    }
    [void]$panel.Children.Add($card)
    $script:cards += $state
}

# Writes what was typed into each file. Blank names and untouched lines keep their placeholders.
function Save-Corrections {
    $changed = 0
    $copies = @()
    foreach ($state in $script:cards) {
        $names = @{}
        $texts = @{}
        if ($state.SkipNames -and -not $state.SkipNames.IsChecked) {
            foreach ($number in $state.Names.Keys) {
                $typed = $state.Names[$number].Text.Trim()
                if ($typed) { $names[$number] = $typed }
            }
        }
        if ($state.SkipLines -and -not $state.SkipLines.IsChecked) {
            foreach ($entry in $state.Lines) {
                $typed = $entry.Box.Text.Trim()
                if ($typed -and ($entry.Right.IsChecked -or $typed -cne $entry.Before)) { $texts["$($entry.Index)"] = $typed }
            }
        }
        if (-not $names.Count -and -not $texts.Count) { continue }
        Send-Fix 'apply' @{ review = $state.Path; names = $names; texts = $texts }
        $kind, $text = $script:fixer.StandardOutput.ReadLine() -split '\|', 2
        if ($kind -ne 'APPLIED') { Set-Note "Not saved: $text"; return }
        if ($text) { $copies += $text }
        $changed++
    }
    $message = if ($changed) { "Corrections saved in $changed file$(if ($changed -ne 1) { 's' })." } else { 'Nothing to change. Placeholders were left.' }
    if ($copies) { $message += ' A file you had edited by hand was first copied as ".before-corrections".' }
    $script:status.Text = $message
    $script:finishBox.Close()
}

# Returns $false when none of the files needs anything.
function Show-Finish([string[]]$paths) {
    if ($script:finishBox) { $script:finishBox.Activate(); Set-Note 'Save or close this window first, then double-click the other file.'; return $true }
    $reviews = @()
    foreach ($path in $paths) {
        try { $review = Read-Review $path; if ($review) { $reviews += $review } }
        catch { $script:status.Text = "Could not read the review for one file: $($_.Exception.Message)" }
    }
    if (-not $reviews) { return $false }
    $body = @'
<DockPanel Margin="20">
  <DockPanel DockPanel.Dock="Top" Margin="0,0,0,14">
    <Image x:Name="Art" DockPanel.Dock="Left" Width="96" Height="96" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
    <StackPanel VerticalAlignment="Center">
      <TextBlock Text="Finish up" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="20" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
      <TextBlock x:Name="Count" Margin="0,3,0,0"/>
      <TextBlock x:Name="Note" Text="The files are already saved with placeholders. Saving here corrects them in place." FontSize="12" Foreground="{StaticResource Muted}" TextWrapping="Wrap"/>
    </StackPanel>
  </DockPanel>
  <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
    <Button x:Name="Save" DockPanel.Dock="Right" Content="Save corrections" Style="{StaticResource Primary}" Margin="10,0,0,0"/>
    <Button x:Name="Later" DockPanel.Dock="Right" Content="Later" IsCancel="True" Margin="10,0,0,0"/>
    <Button x:Name="Quiet" DockPanel.Dock="Left" Content="Stop audio" HorizontalAlignment="Left"/>
  </DockPanel>
  <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="Files"/></ScrollViewer>
</DockPanel>
'@
    $box = New-Window 'Title="Finish up - Purrscripter" Width="780" Height="720" MinWidth="640" MinHeight="460" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $box.FindName('Art').Source = Get-Picture 'purr-mascot.png'
    $script:finishBox = $box
    $script:cards = @()
    foreach ($review in $reviews) { Add-FileCard $review $box.FindName('Files') }
    $box.FindName('Count').Text = "$($reviews.Count) file$(if ($reviews.Count -ne 1) { 's need' } else { ' needs' }) your input"
    $box.FindName('Save').Add_Click({ Save-Corrections })
    $box.FindName('Later').Add_Click({ $script:finishBox.Close() })
    $box.FindName('Quiet').Add_Click({ $script:player.Stop() })
    $box.Add_Closed({
        $script:player.Stop()
        Stop-Fixer
        Remove-Item -LiteralPath $script:clip -ErrorAction SilentlyContinue
        $script:finishBox = $null
    })
    # Not a dialog, so the main window stays usable.
    $box.Show()
    return $true
}
