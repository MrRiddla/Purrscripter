# Renaming the speakers in a saved transcript that was dropped on the window.
# Loaded by Transcriber.ps1; uses New-Window and Set-TitleBar, plus helpers from Finish.ps1.

$script:renameBox = $null
$script:spoken = '(?m)^\[(\d\d):(\d\d):(\d\d)\] ([^:\r\n]{1,40}): (.*?)\r?$'

function Test-Transcript([string]$path) {
    [bool](Select-String -LiteralPath $path -Pattern '^\[\d\d:\d\d:\d\d\] ' -Quiet)
}

# The recording this transcript came from, if it is still where the app found it.
function Find-Recording([string]$txt) {
    $folder = Split-Path (Split-Path $txt)
    if (-not $folder -or (Split-Path $folder -Leaf) -notlike '*_transcripts') { return }
    $stem = (Split-Path $folder -Leaf) -replace '_transcripts$', ''
    Get-ChildItem -LiteralPath (Split-Path $folder) -File -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -eq $stem -and $extensions -contains $_.Extension.ToLower() } |
        Select-Object -First 1 -ExpandProperty FullName
}

# Keeps a copy of the file as it was, then rewrites the names at the start of lines.
function Set-Names([string]$path, [string]$pattern, [hashtable]$names) {
    $text = [IO.File]::ReadAllText($path)
    $new = [regex]::Replace($text, $pattern, [Text.RegularExpressions.MatchEvaluator]{
        param($m)
        $old = $m.Groups['who'].Value
        if ($names.ContainsKey($old)) { $m.Groups['before'].Value + $names[$old] + ': ' } else { $m.Value }
    })
    if ($new -ceq $text) { return }
    $base = Join-Path (Split-Path $path) ([IO.Path]::GetFileNameWithoutExtension($path))
    $end = [IO.Path]::GetExtension($path)
    $copy = "$base.before-corrections$end"
    for ($n = 2; Test-Path -LiteralPath $copy; $n++) { $copy = "$base.before-corrections ($n)$end" }
    Copy-Item -LiteralPath $path -Destination $copy
    [IO.File]::WriteAllText($path, $new, (New-Object Text.UTF8Encoding $true))
}

function Save-Names {
    $names = @{}
    foreach ($old in $script:renameFields.Keys) {
        $typed = $script:renameFields[$old].Text.Trim()
        if ($typed -and $typed -cne $old) { $names[$old] = $typed }
    }
    if ($names.Count) {
        try {
            $txt = $script:renaming
            Set-Names $txt '(?m)^(?<before>\[\d\d:\d\d:\d\d\] )(?<who>[^:\r\n]{1,40}): ' $names
            # The subtitle file made in the same run, if there is one.
            $srt = Join-Path (Split-Path (Split-Path $txt)) "subtitles\$([IO.Path]::GetFileNameWithoutExtension($txt)).srt"
            if (Test-Path -LiteralPath $srt) {
                Set-Names $srt '(?m)^(?<before>\d\d:\d\d:\d\d,\d{3} --> \d\d:\d\d:\d\d,\d{3}\r?\n)(?<who>[^:\r\n]{1,40}): ' $names
            }
            $script:status.Text = "Speaker names saved: $txt"
        } catch {
            $script:renameBox.FindName('Note').Text = "Not saved: $($_.Exception.Message)"
            return
        }
    } else { $script:status.Text = 'No names changed.' }
    $script:renameBox.Close()
}

function Show-Rename([string]$txt) {
    $found = [regex]::Matches([IO.File]::ReadAllText($txt), $script:spoken)
    if (-not $found.Count) { $script:status.Text = "That transcript has no speaker labels to rename: $txt"; return }
    $body = @'
<DockPanel Margin="20">
  <StackPanel DockPanel.Dock="Top" Margin="0,0,0,12">
    <TextBlock Text="Rename speakers" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="20" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
    <StackPanel x:Name="Recording"/>
    <TextBlock x:Name="Note" TextWrapping="Wrap" FontSize="12" Foreground="{StaticResource Muted}" Margin="0,4,0,0"/>
  </StackPanel>
  <DockPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
    <Button x:Name="Save" DockPanel.Dock="Right" Content="Save names" IsDefault="True" Style="{StaticResource Primary}" Margin="10,0,0,0"/>
    <Button x:Name="Cancel" DockPanel.Dock="Right" Content="Cancel" IsCancel="True" HorizontalAlignment="Right"/>
  </DockPanel>
  <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="Voices"/></ScrollViewer>
</DockPanel>
'@
    $box = New-Window 'Title="Rename speakers - Purrscripter" Width="640" Height="480" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $media = Find-Recording $txt
    $box.FindName('Note').Text = "$([IO.Path]::GetFileName($txt)). Leave a box empty to keep that name. A copy of the old file is kept." +
        $(if (-not $media) { ' The recording was not found, so there is no Play button.' })
    $script:renameBox = $box
    if ($media) {
        $title = New-FileLink 'Recording: ' ([IO.Path]::GetFileName($media)) $media 13.5
        $title.Margin = '0,6,0,0'
        [void]$box.FindName('Recording').Children.Add($title)
    }
    $script:renaming = $txt
    $script:renameFields = @{}
    foreach ($group in ($found | Group-Object { $_.Groups[4].Value })) {
        $best = $group.Group | Sort-Object { $_.Groups[5].Value.Length } -Descending | Select-Object -First 1
        $row = New-Object Windows.Controls.StackPanel
        $row.Orientation = 'Horizontal'
        $row.Margin = '0,10,0,0'
        $label = New-Text "$($group.Name):" '#FCE3B6'
        $label.Width = 130
        $label.VerticalAlignment = 'Center'
        $field = New-Object Windows.Controls.TextBox
        $field.Width = 260
        $field.Height = 32
        [void]$row.Children.Add($label)
        [void]$row.Children.Add($field)
        if ($media) {
            $at = [int]$best.Groups[1].Value * 3600 + [int]$best.Groups[2].Value * 60 + [int]$best.Groups[3].Value
            $play = New-SmallButton 'Play' @($media, $at)
            $play.Add_Click({ Play-Part $this.Tag[0] $this.Tag[1] ($this.Tag[1] + 8) })
            [void]$row.Children.Add($play)
        }
        $said = $best.Groups[5].Value
        if ($said.Length -gt 140) { $said = $said.Substring(0, 140) + '...' }
        $seconds = { param($m) [int]$m.Groups[1].Value * 3600 + [int]$m.Groups[2].Value * 60 + [int]$m.Groups[3].Value }
        $sample = New-Text "$(Get-Clock (& $seconds $best))  `"$said`"" '#AAB0CC' 12.5
        $sample.Margin = '130,4,0,0'
        [void]$box.FindName('Voices').Children.Add($row)
        [void]$box.FindName('Voices').Children.Add($sample)
        # A turn starts where the line before belongs to someone else.
        $turns = @(); $previous = $null
        foreach ($line in $found) {
            if ($line.Groups[4].Value -ceq $group.Name -and $previous -cne $group.Name) { $turns += & $seconds $line }
            $previous = $line.Groups[4].Value
        }
        $times = New-Text (Get-TurnTimes $turns) '#FCE3B6' 12
        $times.Margin = '130,2,0,0'
        [void]$box.FindName('Voices').Children.Add($times)
        $script:renameFields[$group.Name] = $field
    }
    $box.FindName('Save').Add_Click({ Save-Names })
    [void]$box.ShowDialog()
    $script:player.Stop()
    Remove-Item -LiteralPath $script:clip -ErrorAction SilentlyContinue
    $script:renameBox = $null
}
