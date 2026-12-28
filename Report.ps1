# "Circle back": a plain-text record of a job, to paste into an AI assistant.
# Loaded by Transcriber.ps1. Uses the job records and disk checks from Resume.ps1.

function Get-JobReport($data) {
    $entries = @(Get-JobFiles $data)
    $text = New-Object Text.StringBuilder
    function Add([string]$line) { [void]$text.AppendLine($line) }

    Add "Purrscripter job report: $($data.title)"
    Add "Made $(Get-Date -Format 'yyyy-MM-dd HH:mm'). The paths are on my computer. Use them exactly as written and do not guess others."
    Add ''
    Add (Get-JobTotals $entries).Replace('     ', ' | ')

    $number = 0
    foreach ($entry in $entries) {
        $number++
        $path = [string]$entry.path
        $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        $hasText = $entry.txt -and (Test-Path -LiteralPath $entry.txt)
        Add ''
        Add "$number. $([IO.Path]::GetFileName($path))"
        Add "   Recording: $path$(if (-not $file) { '  (not found now)' })"
        if ($file) { Add "   Size and length: $(Get-FileFacts $file)" }
        Add "   Transcript: $(if ($hasText) { $entry.txt } else { "none ($((Get-FileState $entry).Text -replace '^Missed: '))" })"

        $srt = if ($hasText) { Get-SubtitlePath $entry.txt }
        Add "   Subtitles: $(if ($srt -and (Test-Path -LiteralPath $srt)) { $srt } else { 'none' })"

        $folder = [IO.Path]::Combine([IO.Path]::GetDirectoryName($path), "$([IO.Path]::GetFileNameWithoutExtension($path))_transcripts")
        $sets = @(Get-ChildItem -LiteralPath $folder -Directory -Filter 'screenshots*' -ErrorAction SilentlyContinue | ForEach-Object {
            $count = @(Get-ChildItem -LiteralPath $_.FullName -File -Filter *.jpg | Where-Object { $_.Name -notlike 'ms*' }).Count
            if ($count) { "$($_.FullName)  (pictures: $count)" }
        })
        if ($sets.Count) { foreach ($set in $sets) { Add "   Screenshots: $set" } } else { Add '   Screenshots: none' }

        if ($hasText) {
            $words = [IO.File]::ReadAllText([string]$entry.txt)
            $unclear = [regex]::Matches($words, '\(unclear:').Count
            Add "   Unclear spots left: $unclear"
            if ($words -match '\bSpeaker \d+:') { Add '   Speaker names: not filled in yet' }
        }
    }
    $text.ToString().TrimEnd()
}

function Show-Report([string]$report) {
    $body = @'
<DockPanel Margin="20,16,20,18">
  <TextBlock DockPanel.Dock="Top" Text="Circle back" FontFamily="Century Gothic, Bahnschrift, Segoe UI" FontSize="20" FontWeight="Bold" Foreground="{StaticResource Cream}"/>
  <TextBlock DockPanel.Dock="Top" TextWrapping="Wrap" Margin="0,4,0,12" Foreground="{StaticResource Muted}" Text="Copy this and paste it to your AI assistant so it knows which files got what, and where they are."/>
  <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
    <Button x:Name="Close" DockPanel.Dock="Right" Content="Close" IsCancel="True" Margin="10,0,0,0"/>
    <Button x:Name="Copy" DockPanel.Dock="Right" Content="Copy" Style="{StaticResource Primary}" MinWidth="110"/>
    <TextBlock x:Name="Note" VerticalAlignment="Center" Foreground="{StaticResource Muted}" TextWrapping="Wrap"/>
  </DockPanel>
  <TextBox x:Name="Report" IsReadOnly="True" AcceptsReturn="True" TextWrapping="NoWrap" FontFamily="Consolas" FontSize="12.5"
           Background="#202854" Foreground="#F4F6FF" BorderBrush="#4A548A" Padding="10"
           VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
</DockPanel>
'@
    $box = New-Window 'Title="Circle back - Purrscripter" Width="820" Height="560" MinWidth="520" MinHeight="360" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    if ($window.IsVisible) { $box.Owner = $window }
    $box.FindName('Report').Text = $report
    $script:reportBox = $box
    $box.FindName('Copy').Add_Click({
        try {
            [Windows.Clipboard]::SetText($script:reportBox.FindName('Report').Text)
            $script:reportBox.FindName('Note').Text = 'Copied.'
        } catch {
            $script:reportBox.FindName('Note').Text = 'The clipboard is busy. Try again, or select the text and press Ctrl+C.'
        }
    })
    $box.FindName('Close').Add_Click({ $script:reportBox.Close() })
    [void]$box.ShowDialog()
    $script:reportBox = $null
}
