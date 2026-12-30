# The Resume view: the last five jobs, what each file got, and what was missed.
# Loaded by Transcriber.ps1. A job is one list, or the files waiting when Start was pressed.

$script:jobFolder = Join-Path $PSScriptRoot 'jobs'
$script:runJob = $null      # takes files added while a run is going
$script:shownJob = 0
$script:jobChecks = @()

function Read-Job([string]$job) { Get-Content -LiteralPath $job -Raw -Encoding UTF8 | ConvertFrom-Json }
function Write-Job([string]$job, $data) { ConvertTo-Json $data -Depth 5 | Set-Content -LiteralPath $job -Encoding UTF8 }

function New-JobEntry([string]$path, [string]$status) {
    [pscustomobject]@{ path = $path; status = $status; txt = ''; review = '' }
}

# entries come from New-JobEntry. Returns the job's file.
function New-Job([string]$title, $entries) {
    [void](New-Item -ItemType Directory -Force $script:jobFolder)
    $job = Join-Path $script:jobFolder "$(Get-Date -Format 'yyyy-MM-dd_HHmmss_fff').json"
    Write-Job $job ([pscustomobject]@{ title = $title; files = @($entries) })
    $job
}

function Set-JobFile([string]$job, [string]$path, [string]$status, [string]$txt, [string]$review) {
    if (-not $job -or -not (Test-Path -LiteralPath $job)) { return }
    $data = Read-Job $job
    $entry = @($data.files | Where-Object { $_.path -eq $path })[0]
    if (-not $entry) { $entry = New-JobEntry $path $status; $data.files = @($data.files) + $entry }
    $entry.status = $status
    if ($txt) { $entry.txt = $txt }
    if ($review) { $entry.review = $review }
    Write-Job $job $data
}

# Files waiting at Start that did not come from a list become one job.
function Start-Job-Record {
    $loose = @($script:queue | Where-Object { -not $_.Job -and -not $_.ShotsOnly -and -not $_.IsDocument } | Sort-Object Added)
    $script:runJob = $null
    if (-not $loose.Count) { return }
    $title = if ($loose.Count -eq 1) { $loose[0].Name } else { "$($loose.Count) files" }
    $script:runJob = New-Job $title @($loose | ForEach-Object { New-JobEntry $_.FilePath 'not run' })
    foreach ($row in $loose) { $row.Job = $script:runJob }
}

function Get-RecentJobs {
    # A job whose files were all removed does not take one of the five places.
    @(Get-ChildItem -LiteralPath $script:jobFolder -Filter *.json -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -ExpandProperty FullName |
        Where-Object { $data = Read-Job $_; ($data.type -eq 'documents') -eq ($script:historyKind -eq 'documents') -and @(Get-JobFiles $data).Count } | Select-Object -First 5)
}

# Removed files are left out of Resume; files only switched off stay, as missed.
function Get-JobFiles($data) { @($data.files | Where-Object { $_.status -ne 'removed' }) }

function Show-Tab([string]$tab) {
    $resume = $tab -eq 'resume'
    $script:resumeView.Visibility = if ($resume) { 'Visible' } else { 'Collapsed' }
    # The two buttons stay put in the header; only the highlight moves.
    $script:tabNew.Background = if ($resume) { 'Transparent' } else { '#66B87A56' }
    $script:tabResume.Background = if ($resume) { '#66B87A56' } else { 'Transparent' }
    if ($resume) { Show-Job 0 }
}

function Get-SubtitlePath([string]$txt) {
    Join-Path (Split-Path (Split-Path $txt)) "subtitles\$([IO.Path]::GetFileNameWithoutExtension($txt)).srt"
}

# What a file has now, going by the disk and not only by the record.
function Get-FileState($entry) {
    $hasTxt = $entry.txt -and (Test-Path -LiteralPath $entry.txt)
    if ($hasTxt) {
        if (Test-Path -LiteralPath (Get-SubtitlePath $entry.txt)) { return @{ Done = $true; Text = 'Done: transcript and subtitles'; Color = '#8BE9D6' } }
        return @{ Done = $true; Text = 'Done: transcript, no subtitle file'; Color = '#8BE9D6' }
    }
    if (-not (Test-Path -LiteralPath $entry.path)) { return @{ Done = $false; Text = 'Missed: recording not found'; Color = '#FFB4B4' } }
    $why = switch ($entry.status) {
        'skipped' { 'left out of the run' }
        'failed'  { 'failed' }
        'stopped' { 'stopped before it finished' }
        'removed' { 'taken off the list' }
        'done'    { 'transcript moved or deleted' }
        default   { 'not run' }
    }
    @{ Done = $false; Text = "Missed: $why"; Color = '#F39A8B' }
}

# Shows the recording selected in its folder, or just the folder if the recording is gone.
function Open-InExplorer([string]$path) {
    $what = if (Test-Path -LiteralPath $path) { "/select,`"$path`"" } else { "`"$([IO.Path]::GetDirectoryName($path))`"" }
    Start-Process explorer.exe -ArgumentList $what
}

# The line under the list. Each percentage is out of all the job's files, counting what is on disk now.
function Get-JobTotals($entries) {
    $transcripts = 0; $subtitles = 0; $pictures = 0; $fixed = 0; $left = 0; $length = 0.0; $unknown = 0
    foreach ($entry in $entries) {
        if (Test-Shots ([string]$entry.path)) { $pictures++ }
        $seconds = Get-Seconds (Get-Item -LiteralPath $entry.path -Force -ErrorAction SilentlyContinue)
        if ($null -eq $seconds) { $unknown++ } else { $length += $seconds }
        if (-not $entry.txt -or -not (Test-Path -LiteralPath $entry.txt)) { continue }
        $transcripts++
        if (Test-Path -LiteralPath (Get-SubtitlePath $entry.txt)) { $subtitles++ }
        if ([IO.File]::ReadAllText([string]$entry.txt).Contains('(unclear:')) { $left++; continue }
        # Corrected means the run did have unsure words and none are left in the transcript.
        if ($entry.review -and (Test-Path -LiteralPath $entry.review)) {
            $review = Get-Content -LiteralPath $entry.review -Raw -Encoding UTF8 | ConvertFrom-Json
            $unsure = $review.mark -and @($review.lines | Where-Object { @($_.words | Where-Object { $_[1] -lt 0.5 }).Count }).Count
            if ($unsure) { $fixed++ }
        }
    }
    $total = @($entries).Count
    $share = { param($n) if ($total) { "$([int][Math]::Floor(100 * $n / $total))%" } else { '0%' } }
    $long = "$(Format-Length $length)$(if ($unknown) { " ($unknown unknown)" })"
    "Total files: $total     Length: $long     Transcripts: $(& $share $transcripts)     Subtitles: $(& $share $subtitles)     " +
        "Screenshots: $(& $share $pictures)     Errors corrected: $(& $share $fixed)     Errors remain: $(& $share $left)"
}

$audioOnly = '.mp3', '.wav', '.m4a', '.aac', '.flac', '.ogg', '.wma', '.opus'

# True when a finished set of screen captures exists. A cut-off run leaves only ms*.jpg names.
function Test-Shots([string]$video) {
    $folder = [IO.Path]::Combine([IO.Path]::GetDirectoryName($video), "$([IO.Path]::GetFileNameWithoutExtension($video))_transcripts")
    [bool](Get-ChildItem -LiteralPath $folder -Directory -Filter 'screenshots*' -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -File -Filter *.jpg } |
        Where-Object { $_.Name -notlike 'ms*' } | Select-Object -First 1)
}

function Show-Job([int]$number) {
    $docs = $script:historyKind -eq 'documents'
    Set-HistoryButtons $docs
    $jobs = @(Get-RecentJobs)
    $script:shownJob = $number
    $strip = $script:jobTabs
    $strip.Children.Clear()
    for ($i = 0; $i -lt 5; $i++) {
        $tab = New-SmallButton "$($i + 1)" $i
        $tab.Margin = '0,0,8,8'
        $tab.IsEnabled = $i -lt $jobs.Count
        if ($i -lt $jobs.Count) {
            $stamp = [IO.Path]::GetFileNameWithoutExtension($jobs[$i])
            $when = [DateTime]::ParseExact($stamp, 'yyyy-MM-dd_HHmmss_fff', [Globalization.CultureInfo]::InvariantCulture)
            $tab.Content = "$($i + 1)  -  $($when.ToString('MMM d, h:mm tt'))"
            if ($i -eq $number) { $tab.Background = '#66B87A56' }
        }
        $tab.Add_Click({ Show-Job $this.Tag })
        [void]$strip.Children.Add($tab)
    }

    # Re-sorting keeps the ticks.
    $ticked = @($script:jobChecks | Where-Object { $_.Check.IsChecked } | ForEach-Object { "$($_.Job)|$($_.Entry.path)" })
    if ($jobs.Count) {
        $back = New-SmallButton 'Circle back' $jobs[$number]
        $back.Margin = '8,0,0,8'
        $back.ToolTip = 'A plain-text report of this job to paste to an AI assistant'
        $back.Add_Click({ if ($script:historyKind -eq 'documents') { Show-DocCircle $this.Tag } else { Show-Report (Get-JobReport (Read-Job $this.Tag)) } })
        if ($docs) { $back.ToolTip = 'Pictures and a prompt for your own AI assistant, and a place to paste its reply' }
        [void]$strip.Children.Add($back)
    }
    if ($docs) { Show-DocJob $jobs $number; return }

    $panel = $script:jobFiles
    $panel.Children.Clear()
    $script:jobChecks = @()
    $script:jobTotals.Text = ''
    if (-not $jobs.Count) {
        $script:jobTitle.Text = 'No earlier jobs yet. They appear here after your next run.'
    } else {
        $data = Read-Job $jobs[$number]
        $done = 0
        $index = 0
        $things = @(Get-JobFiles $data | ForEach-Object {
            $file = Get-Item -LiteralPath $_.path -Force -ErrorAction SilentlyContinue
            @{ Item = $_; Path = $_.path; Index = ($index++); Size = $(if ($file) { $file.Length } else { 0 }) }
        })
        $folder = $null
        foreach ($thing in @(Get-SortOrder $things)) {
            $entry = $thing.Item
            $state = Get-FileState $entry
            if ($state.Done) { $done++ }
            if ($script:hideDone -and $state.Done) { continue }
            if ($script:grouped -and $thing.Folder -ne $folder) {
                $folder = $thing.Folder
                [void]$panel.Children.Add((New-FolderHeader $folder))
            }
            $lines = New-Object Windows.Controls.StackPanel
            [void]$lines.Children.Add((New-Text ([IO.Path]::GetFileName([string]$entry.path)) '#F4F6FF'))
            $facts = Get-FileFacts (Get-Item -LiteralPath $entry.path -Force -ErrorAction SilentlyContinue)
            $where = New-Text "$facts  -  $([IO.Path]::GetDirectoryName([string]$entry.path))" '#AAB0CC' 12
            $where.TextWrapping = 'Wrap'; $where.MaxWidth = 500
            [void]$lines.Children.Add($where)
            $mark = if ($state.Done) { [string][char]0x2714 } else { [string][char]0x25CB }
            [void]$lines.Children.Add((New-Text "$mark  $($state.Text)" $state.Color 12))
            $check = New-Object Windows.Controls.CheckBox
            $check.Content = $lines
            $check.IsChecked = $ticked -contains "$($jobs[$number])|$($entry.path)"
            $check.Margin = '6,6,0,6'
            $check.HorizontalAlignment = 'Left'
            $check.ToolTip = [string]$entry.path
            $check.Add_Click({ Update-JobButtons })
            $open = New-SmallButton 'Open in Explorer' ([string]$entry.path)
            $open.IsEnabled = Test-Path -LiteralPath ([IO.Path]::GetDirectoryName([string]$entry.path))
            $open.VerticalAlignment = 'Center'
            $open.Margin = '8,0,8,0'
            $open.Add_Click({ Open-InExplorer $this.Tag })
            $row = New-Object Windows.Controls.DockPanel
            [Windows.Controls.DockPanel]::SetDock($open, 'Right')
            [void]$row.Children.Add($open)
            [void]$row.Children.Add($check)
            [void]$panel.Children.Add($row)
            $script:jobChecks += @{ Index = $thing.Index; Entry = $entry; Check = $check; Done = $state.Done; Job = $jobs[$number] }
        }
        $total = @(Get-JobFiles $data).Count
        $script:jobTitle.Text = "$($data.title)  -  $done of $total transcribed, $($total - $done) missed"
        $script:jobTotals.Text = Get-JobTotals @(Get-JobFiles $data)
    }
    Update-JobButtons
}

# Which of the three actions are highlighted. With none, the view works on missed transcripts.
$script:actions = @{ shots = $false; names = $false; subtitles = $false }

function Switch-Action([string]$name) {
    $script:actions[$name] = -not $script:actions[$name]
    Update-JobButtons
}

function Update-JobButtons {
    $script:actions.shots = $script:jobChoice.SelectedIndex -gt 0
    $script:jobChoice.Tag = if ($script:actions.shots) { 'on' } else { '' }
    foreach ($pair in @(@($script:jobNames, 'names'), @($script:jobSubtitles, 'subtitles'))) {
        $on = $script:actions[$pair[1]]
        $pair[0].Background = if ($on) { '#99B87A56' } else { 'Transparent' }
        $pair[0].BorderBrush = if ($on) { '#FCE3B6' } else { '#4A548A' }
    }
    $chosen = @($script:jobChecks | Where-Object { $_.Check.IsChecked })
    $script:runMissed.IsEnabled = if ($script:actions.Values -contains $true) { $chosen.Count -gt 0 }
        else { @($chosen | Where-Object { -not $_.Done }).Count -gt 0 }
}

# True when a file still lacks what one of the highlighted actions makes.
function Test-Missing($item) {
    $path = [string]$item.Entry.path
    $here = Test-Path -LiteralPath $path
    if ($script:actions.shots -and $here -and $audioOnly -notcontains [IO.Path]::GetExtension($path).ToLower() -and -not (Test-Shots $path)) { return $true }
    if (-not $item.Done) { return $here -and ($script:actions.names -or $script:actions.subtitles) }
    if ($script:actions.subtitles -and -not (Test-Path -LiteralPath (Get-SubtitlePath $item.Entry.txt))) { return $true }
    # Speakers are unnamed while the transcript still says "Speaker 1:" and so on.
    $script:actions.names -and [IO.File]::ReadAllText([string]$item.Entry.txt) -match '\bSpeaker \d+:'
}

function Select-Missed {
    $picked = $script:actions.Values -contains $true
    foreach ($item in $script:jobChecks) { $item.Check.IsChecked = if ($picked) { Test-Missing $item } else { -not $item.Done } }
    Update-JobButtons
}

# Sends the ticked missed files back through the window, on the same job.
function Start-Missed {
    $chosen = @($script:jobChecks | Where-Object { $_.Check.IsChecked -and -not $_.Done -and (Test-Path -LiteralPath $_.Entry.path) })
    $waiting = @($script:rows | Where-Object { $_.Status -ne 'Done' -and $_.Status -ne 'Failed' -and -not $_.ShotsOnly } | ForEach-Object { $_.FilePath })
    $chosen = @($chosen | Where-Object { $waiting -notcontains $_.Entry.path } | Sort-Object { $_.Index })
    if (-not $chosen.Count) { $script:status.Text = 'Those recordings are missing or already waiting.'; Show-Tab 'new'; return }
    $before = $script:rows.Count
    Add-Video @($chosen | ForEach-Object { [string]$_.Entry.path })
    for ($i = $before; $i -lt $script:rows.Count; $i++) { $script:rows[$i].Job = $chosen[0].Job; $script:rows[$i].Captures = [string]$script:jobChoice.SelectedItem }
    Show-Tab 'new'
    if (-not $script:running) {
        $script:start.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    }
}

# Run selected missed. With actions highlighted, does those for the ticked files; a file that has no
# transcript yet is transcribed first when names or subtitles are wanted.
function Start-Selected {
    if (-not ($script:actions.Values -contains $true)) { Start-Missed; return }
    $chosen = @($script:jobChecks | Where-Object { $_.Check.IsChecked } | Sort-Object { $_.Index })
    if (-not $chosen.Count) { return }
    $needText = $script:actions.names -or $script:actions.subtitles
    $waiting = @($script:rows | Where-Object { $_.Status -ne 'Done' -and $_.Status -ne 'Failed' } | ForEach-Object { $_.FilePath })
    $present = @($chosen | Where-Object { (Test-Path -LiteralPath $_.Entry.path) -and $waiting -notcontains $_.Entry.path })
    $transcribe = @($present | Where-Object { $needText -and -not $_.Done })
    $shots = @($present | Where-Object { $script:actions.shots -and $transcribe -notcontains $_ })
    $subtitlesToo = $script:actions.subtitles
    $job = $chosen[0].Job

    # Names first, so new subtitle files carry them.
    if ($script:actions.names -and @($chosen | Where-Object { $_.Done }).Count) { Open-JobNames }
    if ($subtitlesToo -and @($chosen | Where-Object { $_.Done }).Count) { Add-JobSubtitles }

    if (-not $transcribe.Count -and -not $shots.Count) { return }
    if ($transcribe.Count) {
        $before = $script:rows.Count
        Add-Video @($transcribe | ForEach-Object { [string]$_.Entry.path })
        for ($i = $before; $i -lt $script:rows.Count; $i++) { $script:rows[$i].Job = $job; $script:rows[$i].WantSrt = $subtitlesToo; $script:rows[$i].Captures = [string]$script:jobChoice.SelectedItem }
    }
    if ($shots.Count) {
        $before = $script:rows.Count
        Add-Video @($shots | ForEach-Object { [string]$_.Entry.path })
        for ($i = $before; $i -lt $script:rows.Count; $i++) { $script:rows[$i].ShotsOnly = $true; $script:rows[$i].Captures = [string]$script:jobChoice.SelectedItem }
    }
    Show-Tab 'new'
    if (-not $script:running) {
        $script:start.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    }
}

# Speaker names and unclear lines for the ticked transcripts.
function Open-JobNames {
    $done = @($script:jobChecks | Where-Object { $_.Check.IsChecked -and $_.Done })
    $reviews = @($done | ForEach-Object { $_.Entry.review } | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    if (-not ($reviews.Count -and (Show-Finish $reviews))) {
        # No review data: rename straight from the transcript.
        foreach ($item in $done) { Show-Rename $item.Entry.txt }
    }
    Show-Job $script:shownJob
}

# Subtitle files for ticked transcripts that have none, without transcribing again.
function Add-JobSubtitles {
    $made = 0; $cannot = 0; $had = 0
    foreach ($item in @($script:jobChecks | Where-Object { $_.Check.IsChecked -and $_.Done })) {
        if (Test-Path -LiteralPath (Get-SubtitlePath $item.Entry.txt)) { $had++; continue }
        if (-not $item.Entry.review -or -not (Test-Path -LiteralPath $item.Entry.review)) { $cannot++; continue }
        Send-Fix 'subtitles' @{ review = $item.Entry.review }
        $kind, $text = $script:fixer.StandardOutput.ReadLine() -split '\|', 2
        if ($kind -eq 'APPLIED') { $made++ } else { $cannot++ }
    }
    if (-not $script:finishBox) { Stop-Fixer }
    Show-Job $script:shownJob
    $text = "Subtitle files made: $made."
    if ($had) { $text += " Already had one: $had." }
    if ($cannot) { $text += " Not possible for $cannot (no timing data; transcribe again with Subtitle file on)." }
    $script:jobTitle.Text = $text
}
