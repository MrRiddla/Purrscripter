# The checklist shown in the main window before a list run: switch off or remove what should be left out.
# Loaded by Transcriber.ps1, which supplies the PickView controls, Add-Video and the queue.

$script:picks = @()
$script:removedPicks = @()
$script:pickList = ''

function Format-Size([double]$bytes) {
    if ($bytes -ge 1GB) { '{0:n1} GB' -f ($bytes / 1GB) } else { '{0:n0} MB' -f [Math]::Max(1, $bytes / 1MB) }
}

function Format-Length([double]$seconds) {
    $time = [TimeSpan]::FromSeconds([Math]::Round($seconds))
    if ($time.TotalHours -ge 1) { '{0} h {1} min' -f [int][Math]::Floor($time.TotalHours), $time.Minutes }
    elseif ($time.TotalMinutes -ge 1) { '{0} min' -f $time.Minutes }
    else { '{0} sec' -f $time.Seconds }
}

# A recording's length in seconds, or nothing when it cannot be told. Remembered while the app is open.
$script:lengths = @{}
function Get-Seconds($file) {
    if (-not $file) { return }
    # Reading an online-only OneDrive file would download it.
    if ([int]$file.Attributes -band 0x400000) { return }
    $key = "$($file.FullName)|$($file.Length)|$($file.LastWriteTimeUtc.Ticks)"
    if (-not $script:lengths.ContainsKey($key)) {
        $text = & ffprobe -v error -show_entries format=duration -of csv=p=0 $file.FullName 2>$null
        $seconds = 0.0
        $script:lengths[$key] = if ([double]::TryParse([string]$text, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$seconds)) { $seconds }
    }
    $script:lengths[$key]
}

# "12 MB  -  5 min", for the line under a file's name.
function Get-FileFacts($file) {
    if (-not $file) { return 'Size unknown' }
    $seconds = Get-Seconds $file
    "$(Format-Size $file.Length)  -  $(if ($null -eq $seconds) { 'length unknown' } else { Format-Length $seconds })"
}

function Update-PickTotal {
    $chosen = @($script:picks | Where-Object { $_.Check.IsChecked })
    $size = 0.0; $length = 0.0; $unknown = 0
    foreach ($pick in $chosen) {
        $size += [double]$pick.Item.size
        if ($null -eq $pick.Item.seconds) { $unknown++ } else { $length += [double]$pick.Item.seconds }
    }
    $text = "$($chosen.Count) of $($script:picks.Count) selected"
    if ($chosen.Count) { $text += "  -  $(Format-Size $size), $(Format-Length $length) of recording" }
    if ($unknown) { $text += " (length unknown for $unknown)" }
    $hidden = @($script:picks | Where-Object { $script:hideDone -and $_.Item.done }).Count
    if ($hidden) { $text += "  -  $hidden finished hidden" }
    $script:pickTotal.Text = $text
    $script:pickGo.IsEnabled = $chosen.Count -gt 0
}

function Set-PickAll([bool]$on) {
    # Files hidden by Filter Done are left as they are.
    foreach ($p in $script:picks) {
        if ($script:hideDone -and $p.Item.done) { continue }
        $p.Check.IsChecked = $on -and $p.Check.IsEnabled
    }
    Update-PickTotal
}

function Close-Pick([string]$message) {
    $script:pickView.Visibility = 'Collapsed'
    $script:pickFiles.Children.Clear()
    $script:picks = @()
    $script:removedPicks = @()
    $script:status.Text = $message
}

# Takes one file out of this run. The list file and the recording are not touched.
function Remove-Pick($pick) {
    $script:removedPicks += $pick
    $script:picks = @($script:picks | Where-Object { $_.Item.path -ne $pick.Item.path -or $_.Row -ne $pick.Row })
    if ($script:picks.Count) { Update-PickOrder; Update-PickTotal }
    else { Close-Pick 'Every file was removed from the list. Nothing was run.' }
}

# Reads a list and shows its files in the window. Nothing runs until Start run.
function Start-ListRun([string]$file) {
    $script:status.Text = 'Reading the list...'
    $found = & (Get-Command python).Source (Join-Path $PSScriptRoot 'batch.py') --scan $file | ConvertFrom-Json
    if (-not $found) { $script:status.Text = "No files are listed in $file"; return }

    $script:pickList = $file
    $script:picks = @()
    $script:removedPicks = @()
    $script:pickFiles.Children.Clear()
    foreach ($item in $found) {
        $details = @()
        if ($null -eq $item.size) { $details += 'File not found' }
        else {
            $details += Format-Size $item.size
            if ($null -ne $item.seconds) { $details += Format-Length $item.seconds }
            elseif ($item.online) { $details += 'online only, length unknown' }
            if ($item.done) { $details += 'already transcribed' }
        }
        $lines = New-Object Windows.Controls.StackPanel
        $color = if ($item.done -or $null -eq $item.size) { '#F39A8B' } else { '#AAB0CC' }
        [void]$lines.Children.Add((New-Text ([IO.Path]::GetFileName([string]$item.path)) '#F4F6FF'))
        [void]$lines.Children.Add((New-Text ($details -join '  -  ') $color 12))
        $where = New-Text ([IO.Path]::GetDirectoryName([string]$item.path)) '#AAB0CC' 12
        $where.TextWrapping = 'Wrap'; $where.MaxWidth = 500
        [void]$lines.Children.Add($where)
        $check = New-Object Windows.Controls.CheckBox
        $check.Content = $lines
        $check.HorizontalAlignment = 'Left'
        $check.ToolTip = [string]$item.path
        $check.IsEnabled = $null -ne $item.size
        $check.IsChecked = $null -ne $item.size -and -not $item.done
        $check.Add_Click({ Update-PickTotal })

        $row = New-Object Windows.Controls.DockPanel
        $row.Margin = '0,5,8,5'
        $pick = @{ Item = $item; Check = $check; Row = $row }
        $remove = New-SmallButton 'Remove' $pick
        $remove.VerticalAlignment = 'Center'
        [Windows.Controls.DockPanel]::SetDock($remove, 'Right')
        $remove.Add_Click({ Remove-Pick $this.Tag })
        [void]$row.Children.Add($remove)
        [void]$row.Children.Add($check)
        $script:picks += $pick
    }
    Update-PickOrder
    Update-PickTotal
    $script:pickView.Visibility = 'Visible'
    $script:status.Text = 'Ready.'
}

function Confirm-ListRun {
    $file = $script:pickList
    $picks = @($script:picks)
    $removed = @($script:removedPicks)
    Close-Pick 'Ready.'

    $folder = Join-Path $PSScriptRoot 'batch_logs'
    [void](New-Item -ItemType Directory -Force $folder)
    $log = Join-Path $folder "batch_$(Get-Date -Format 'yyyy-MM-dd_HHmmss').log"
    $lines = @("List run started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'). List: $file")
    $lines += @($picks | Where-Object { -not $_.Check.IsChecked } | ForEach-Object {
        $why = if ($null -eq $_.Item.size) { 'file not found' } elseif ($_.Item.done) { 'already has a transcript' } else { 'left out' }
        'SKIPPED {0}  |  {1}' -f $_.Item.path, $why
    })
    $lines += @($removed | ForEach-Object { 'REMOVED {0}  |  taken off the list' -f $_.Item.path })
    $documents = @($picks | Where-Object { $_.Check.IsChecked } | Where-Object { $docExtensions -contains [IO.Path]::GetExtension([string]$_.Item.path).ToLower() } | ForEach-Object { [string]$_.Item.path })
    $lines += @($documents | ForEach-Object { 'DOCUMENT {0}  |  see Resume, Documents' -f $_ })
    Set-Content -LiteralPath $log -Value $lines -Encoding UTF8
    # Documents keep their own history, so the list's job holds the recordings only.
    $picks = @($picks | Where-Object { $docExtensions -notcontains [IO.Path]::GetExtension([string]$_.Item.path).ToLower() })
    $removed = @($removed | Where-Object { $docExtensions -notcontains [IO.Path]::GetExtension([string]$_.Item.path).ToLower() })

    # The chosen files join the window's own list, with the window's current settings.
    $chosen = @($picks | Where-Object { $_.Check.IsChecked } | ForEach-Object { [string]$_.Item.path })
    if ($picks.Count -or $removed.Count) {
        # The job keeps every file in the list, so the ones left out can be run later.
        $entries = @($picks | ForEach-Object { New-JobEntry ([string]$_.Item.path) $(if ($_.Check.IsChecked) { 'not run' } else { 'skipped' }) })
        $entries += @($removed | ForEach-Object { New-JobEntry ([string]$_.Item.path) 'removed' })
        $job = New-Job ([IO.Path]::GetFileName($file)) $entries
        # A file left out because it was already transcribed still has that transcript.
        foreach ($pick in @($picks | Where-Object { -not $_.Check.IsChecked -and $_.Item.done })) {
            $path = [string]$pick.Item.path
            $stem = [IO.Path]::GetFileNameWithoutExtension($path)
            $old = Join-Path (Split-Path -LiteralPath $path) "$($stem)_transcripts\transcripts\$stem.txt"
            if (Test-Path -LiteralPath $old) { Set-JobFile $job $path 'done' $old '' }
        }
        $before = $script:rows.Count
        Add-Video $chosen
        for ($i = $before; $i -lt $script:rows.Count; $i++) { $script:rows[$i].ListLog = $log; $script:rows[$i].Job = $job }
    }
    if ($documents.Count) {
        $script:dropNumber++
        Add-Video $documents
    }
    if (-not $script:running) {
        $script:start.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    }
}
