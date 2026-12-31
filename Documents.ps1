# The document side: options, the list, and running documents\documents.py.
# Loaded by Transcriber.ps1, which supplies the controls, the queue and Stop-Tree.

$docPictures = '.jpg', '.jpeg', '.png', '.tif', '.tiff', '.bmp', '.webp'
$docExtensions = @('.pdf') + $docPictures
$script:docData = Join-Path $PSScriptRoot 'document_data'
$script:docTasks = New-Object 'System.Collections.Generic.List[object]'
$script:docWaiting = New-Object System.Collections.Queue   # corrections to write, one at a time
$script:docReview = New-Object 'System.Collections.Generic.List[object]'
$script:docRows = @()        # the documents in the batch that is running
$script:docBatch = $null
$script:docsInRun = $false
$script:dropNumber = 0
$script:historyKind = 'videos'

# Where this computer keeps the reader. documents.local.json can point somewhere else.
function Get-DocSetup {
    $setup = @{ python = (Join-Path $PSScriptRoot 'documents\venv\Scripts\python.exe'); models = (Join-Path $PSScriptRoot 'models'); second_python = ''; second_model = '' }
    $file = Join-Path $PSScriptRoot 'documents.local.json'
    if (Test-Path -LiteralPath $file) {
        $own = [IO.File]::ReadAllText($file) | ConvertFrom-Json
        foreach ($name in @($setup.Keys)) { if ($own.$name) { $setup[$name] = [string]$own.$name } }
    }
    $setup.Ready = (Test-Path -LiteralPath $setup.python) -and (Test-Path -LiteralPath (Join-Path $setup.models 'flattener\manifest.json'))
    $setup
}

# ---- Running the engine without holding up the window. ----

# onLine gets (task, kind, text) for each message, onEnd gets (task). What the caller wants to keep goes in tag.
function Start-DocTask([string[]]$arguments, [scriptblock]$onLine, [scriptblock]$onEnd, $tag) {
    $setup = Get-DocSetup
    if (-not $setup.Ready) { throw 'Document reading is not installed on this computer yet.' }
    $requests = Join-Path $script:docData 'requests'
    [void](New-Item -ItemType Directory -Force $requests)
    $request = Join-Path $requests "$([guid]::NewGuid().ToString('N')).json"
    [IO.File]::WriteAllText($request, (ConvertTo-Json -InputObject @($arguments) -Compress))
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $setup.python
    $info.Arguments = '-u "{0}" "@{1}"' -f (Join-Path $PSScriptRoot 'documents\documents.py'), $request
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $info.EnvironmentVariables['PYTHONUTF8'] = '1'
    $info.EnvironmentVariables['PURRDOC_DATA'] = $script:docData
    $info.EnvironmentVariables['PURRDOC_MODELS'] = $setup.models
    $info.EnvironmentVariables['PURRDOC_LOG'] = Join-Path $PSScriptRoot 'documents.log'
    if ($setup.second_python) { $info.EnvironmentVariables['PURRDOC_SECOND_PYTHON'] = $setup.second_python }
    if ($setup.second_model) { $info.EnvironmentVariables['PURRDOC_SECOND_MODEL'] = $setup.second_model }
    $process = [System.Diagnostics.Process]::Start($info)
    $process.StandardInput.Close()
    $task = [pscustomobject]@{ Process = $process; Pending = $process.StandardOutput.ReadLineAsync(); OnLine = $onLine; OnEnd = $onEnd; Tag = $tag; Error = ''; Finished = $false }
    $script:docTasks.Add($task)
    $script:docTimer.Start()
    $task
}

$script:docTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:docTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$script:docTimer.Add_Tick({
    foreach ($task in $script:docTasks.ToArray()) {
        while ($task.Pending -and $task.Pending.IsCompleted) {
            $line = $task.Pending.Result
            if ($null -eq $line) {
                $task.Pending = $null
                [void]$script:docTasks.Remove($task)
                # After this tick: a window opened from inside it would hold the timer still.
                if ($task.OnEnd) { [void]$window.Dispatcher.BeginInvoke([Action[object]]{ param($ended) & $ended.OnEnd $ended }, [object[]]@($task)) }
                break
            }
            $task.Pending = $task.Process.StandardOutput.ReadLineAsync()
            $kind, $text = $line -split '\|', 2
            if ($kind -eq 'ERROR') { $task.Error = $text }
            if ($kind -eq 'DONE') { $task.Finished = $true }
            if ($task.OnLine) { & $task.OnLine $task $kind $text }
        }
    }
    if (-not $script:docTasks.Count -and -not $script:docWaiting.Count) { $script:docTimer.Stop() }
})

function Stop-DocTasks {
    $script:docTimer.Stop()
    foreach ($task in $script:docTasks.ToArray()) { Stop-Tree $task.Process }
    $script:docTasks.Clear()
}

# True while something is still being written to this document, so nothing else should change it.
function Test-DocBusy([string]$record) {
    if (@($script:docRows | Where-Object { $_.Review -eq $record }).Count) { return $true }
    if (@($script:docWaiting | Where-Object { $_.Record -eq $record }).Count) { return $true }
    [bool]@($script:docTasks | Where-Object { $_.Tag -and $_.Tag.Record -eq $record }).Count
}

# ---- Options. The ones about output are remembered in document_data\settings.json. ----

$docSwitches = @{ log = $docLog; underscores = $docUnderscores; replace = $docReplace; markdown = $docMarkdown; json = $docJson }
$docDefaults = @{ log = $true; underscores = $true; replace = $false; markdown = $true; json = $true }

function Read-DocSettings {
    $file = Join-Path $script:docData 'settings.json'
    if (Test-Path -LiteralPath $file) { [IO.File]::ReadAllText($file) | ConvertFrom-Json } else { [pscustomobject]@{} }
}

function Save-DocSwitch([string]$name, [bool]$on) {
    $all = Read-DocSettings
    $all | Add-Member -NotePropertyName $name -NotePropertyValue $on -Force
    [void](New-Item -ItemType Directory -Force $script:docData)
    [IO.File]::WriteAllText((Join-Path $script:docData 'settings.json'), (ConvertTo-Json $all))
}

$docSaved = Read-DocSettings
foreach ($name in @($docSwitches.Keys)) {
    $box = $docSwitches[$name]
    $box.Tag = $name
    $box.IsChecked = if ($null -ne $docSaved.$name) { [bool]$docSaved.$name } else { $docDefaults[$name] }
    $box.Add_Click({ Save-DocSwitch $this.Tag ([bool]$this.IsChecked); Update-DocRows })
}

# ---- What goes in front of the file names. Saved as the default only when asked. ----

function Save-DocValue([hashtable]$values) {
    $all = Read-DocSettings
    foreach ($name in $values.Keys) { $all | Add-Member -NotePropertyName $name -NotePropertyValue $values[$name] -Force }
    [void](New-Item -ItemType Directory -Force $script:docData)
    [IO.File]::WriteAllText((Join-Path $script:docData 'settings.json'), (ConvertTo-Json $all))
}

$docStyles = 'Date', 'Date + my text', 'Number + my text', 'Typed'
foreach ($style in $docStyles) { [void]$docNameStyle.Items.Add($style) }
$script:docNaming = $true            # true while the app itself fills the box
$docNameStyle.SelectedItem = if ($docStyles -contains $docSaved.name_style) { [string]$docSaved.name_style } else { 'Date' }
$docNameText.Text = [string]$docSaved.name_text
$docNameNext.Text = [string][Math]::Max(1, [int]$docSaved.name_next)
$docNameOnly.IsChecked = [bool]$docSaved.name_only
$docPrefix.Text = [string]$docSaved.name_typed

function Get-DocNumber { $n = 0; if ([int]::TryParse($docNameNext.Text, [ref]$n) -and $n -gt 0) { $n } else { 1 } }

# The start of the name, with {n} where a number goes.
function Get-DocPrefix {
    $mine = $docNameText.Text.Trim()
    if ($mine -and $mine -notmatch '[_\- ]$') { $mine += '_' }
    switch ([string]$docNameStyle.SelectedItem) {
        'Date'             { Get-Date -Format 'yyyy_MM_dd_' }
        'Date + my text'   { (Get-Date -Format 'yyyy_MM_dd_') + $mine }
        'Number + my text' { '{n}_' + $mine }
        default            { [string]$docPrefix.Text }
    }
}

function Test-DocNameOnly { [bool]$docNameOnly.IsChecked -and $docNameStyle.SelectedItem -ne 'Typed' }

function Update-DocName {
    $style = [string]$docNameStyle.SelectedItem
    $script:docNaming = $true
    if ($style -ne 'Typed') { $docPrefix.Text = (Get-DocPrefix).Replace('{n}', [string](Get-DocNumber)) }
    $script:docNaming = $false
    $docNameMine.Visibility = if ($style -like '*my text') { 'Visible' } else { 'Collapsed' }
    $docNameCount.Visibility = if ($style -like 'Number*') { 'Visible' } else { 'Collapsed' }
    $docNameOnly.IsEnabled = $style -ne 'Typed'
    $docNameSave.Content = 'Save as default'
}

$docPrefix.Add_TextChanged({ if (-not $script:docNaming) { $docNameStyle.SelectedItem = 'Typed'; $docNameSave.Content = 'Save as default' } })
$docNameStyle.Add_SelectionChanged({ Update-DocName })
$docNameText.Add_TextChanged({ Update-DocName })
$docNameNext.Add_TextChanged({ Update-DocName })
$docNameOnly.Add_Click({ $docNameSave.Content = 'Save as default' })
$docNameSave.Add_Click({
    Save-DocValue @{ name_style = [string]$docNameStyle.SelectedItem; name_text = [string]$docNameText.Text; name_next = (Get-DocNumber); name_only = [bool]$docNameOnly.IsChecked; name_typed = $(if ($docNameStyle.SelectedItem -eq 'Typed') { [string]$docPrefix.Text } else { '' }) }
    $docNameSave.Content = 'Saved'
})
Update-DocName

function Get-DocMakes { (@('PDF'; if ($docMarkdown.IsChecked) { 'Markdown' }; if ($docJson.IsChecked) { 'JSON' }) -join ', ') }

# Until they are started, waiting documents follow the switches.
function Update-DocRows { foreach ($row in $script:queue) { if ($row.IsDocument) { $row.Captures = Get-DocMakes } } }

function Format-DocSize([double]$bytes) { if ($bytes -lt 1MB) { '{0:n0} KB' -f [Math]::Max(1, $bytes / 1KB) } else { Format-Size $bytes } }

# ---- The list. ----

function Add-Document([string]$path) {
    $row = New-Object Transcriber.Row
    $row.IsDocument = $true
    $row.Name = [IO.Path]::GetFileName($path)
    $row.FilePath = $path
    $row.Tip = $path
    $row.Captures = Get-DocMakes
    $row.Drop = $script:dropNumber
    $script:addedCount++
    $row.Added = $script:addedCount
    $row.Folder = [IO.Path]::GetDirectoryName($path)
    $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($file) { $row.Bytes = $file.Length }
    $row.Details = "$(if ($file) { Format-DocSize $file.Length } else { 'Size unknown' })  -  $($row.Folder)"
    $script:unsorted = $true
    $rows.Add($row)
    $script:queue.Enqueue($row)
    if ($script:running) { $script:total++; $script:docsInRun = $true } else { Show-Waiting }
}

# ---- The job record. Documents get their own jobs, so the video history stays as it was. ----

function New-DocJob([string]$title, $entries) {
    [void](New-Item -ItemType Directory -Force $script:jobFolder)
    do {
        $job = Join-Path $script:jobFolder "$(Get-Date -Format 'yyyy-MM-dd_HHmmss_fff').json"
        if (Test-Path -LiteralPath $job) { Start-Sleep -Milliseconds 3; $job = $null }
    } until ($job)
    Write-Job $job ([pscustomobject]@{ title = $title; type = 'documents'; bundle = ''; files = @($entries) })
    $job
}

function New-DocEntry([string]$path, [string]$status, [string]$record) { [pscustomobject]@{ path = $path; status = $status; record = $record; why = '' } }

function Start-DocumentJob {
    $loose = @($script:queue | Where-Object { $_.IsDocument -and -not $_.Job })
    if (-not $loose.Count) { return }
    $title = if ($loose.Count -eq 1) { $loose[0].Name } else { "$($loose.Count) files" }
    $job = New-DocJob $title @($loose | ForEach-Object { New-DocEntry $_.FilePath 'not run' })
    foreach ($row in $loose) { $row.Job = $job }
}

function Set-DocEntry($row, [string]$status, [string]$record, [string]$why) {
    if (-not $row.Job -or -not (Test-Path -LiteralPath $row.Job)) { return }
    $data = Read-Job $row.Job
    foreach ($entry in @($data.files | Where-Object { $_.path -eq $row.FilePath })) {
        $entry.status = $status
        $entry.why = $why
        if ($record) { $entry.record = $record }
    }
    Write-Job $row.Job $data
}

# ---- One batch: every document waiting now, so the reader loads once. ----

function Start-DocumentBatch {
    Start-DocumentJob                                      # files added while a run was going
    $script:docRows = @($script:queue | Where-Object { $_.IsDocument })
    $rest = New-Object System.Collections.Queue
    foreach ($row in $script:queue) { if (-not $row.IsDocument) { $rest.Enqueue($row) } }
    $script:queue = $rest
    $script:current = $script:docRows[0]
    $script:current.Status = 'Starting'
    # The speech model and the document readers do not fit in memory together.
    Stop-Tree $script:worker
    $script:worker = $null
    $script:pending = $null
    foreach ($row in $script:docRows) { $row.Review = $null; $row.Output = $null; $row.Tip = $row.FilePath }

    # Pictures dropped in together make one PDF. A PDF always stays its own document.
    $groups = New-Object System.Collections.ArrayList
    $byDrop = @{}
    for ($i = 0; $i -lt $script:docRows.Count; $i++) {
        $row = $script:docRows[$i]
        $picture = $docPictures -contains [IO.Path]::GetExtension($row.FilePath).ToLower()
        if ($docJoin.IsChecked -and $picture -and $byDrop.ContainsKey($row.Drop)) { [void]$byDrop[$row.Drop].Add($i); continue }
        $group = New-Object System.Collections.ArrayList
        [void]$group.Add($i)
        [void]$groups.Add($group)
        if ($picture) { $byDrop[$row.Drop] = $group }
    }
    $set = '[' + ((@($groups | ForEach-Object { '[' + ($_ -join ',') + ']' })) -join ',') + ']'
    Update-DocName                                          # the date may have changed since it was filled in
    $common = @($script:docRows | ForEach-Object { $_.FilePath }) + @('--groups', $set, "--prefix=$(Get-DocPrefix)")
    if ($docNameStyle.SelectedItem -eq 'Number + my text') { $common += "--number=$(Get-DocNumber)" }
    if (Test-DocNameOnly) { $common += '--replace-name' }
    $script:docRun = @('run') + $common + @('--clean', $(if ($docClean.IsChecked) { 'on' } else { 'off' }))
    $script:docRun += if ($docDeskew.IsChecked) { @('--deskew', 'on', '--flatten', 'on') } else { @('--deskew', 'off', '--flatten', 'off') }
    try {
        if ($docReplace.IsChecked -and -not (Test-DocNameOnly)) {
            # First find out whether an earlier output holds typed corrections, so the question comes before the work.
            $script:docCorrected = @()
            $script:docBatch = Start-DocTask (@('check') + $common) {
                param($task, $kind, $text)
                if ($kind -eq 'CORRECTED') { $script:docCorrected += [IO.Path]::GetFileName($text) }
            } {
                param($task)
                $answer = 'yes'
                if ($script:docCorrected.Count) {
                    $said = Ask-Doc "An earlier output holds corrections you made:`n`n$($script:docCorrected -join "`n")`n`nReplace it? Yes sends it to the Recycle Bin. No keeps it, and the new files get _2."
                    if (-not $said) { $answer = 'no' }
                }
                Start-DocumentRun @('--replace-corrected', $answer)
            } @{}
        } else { Start-DocumentRun @() }
    } catch { Complete-DocumentBatch $_.Exception.Message }
}

function Start-DocumentRun([string[]]$more) {
    if (-not $script:docRows.Count) { return }            # stopped while the question was open
    try { $script:docBatch = Start-DocTask ($script:docRun + $more) { Read-DocMessage @args } { param($task) Complete-DocumentBatch $(if ($script:docRows.Status -notcontains 'Failed') { $task.Error }) } @{} }
    catch { Complete-DocumentBatch $_.Exception.Message }
}

function Get-DocRows($files) { @($script:docRows | Where-Object { $files -contains $_.FilePath }) }

function Read-DocMessage($task, [string]$kind, [string]$text) {
    switch ($kind) {
        'STATUS' { $status.Text = $text }
        'FILE' {
            $data = $text | ConvertFrom-Json
            $script:docNow = @(Get-DocRows $data.files)
            $script:docPages = [Math]::Max(1, [int]$data.pages)
            if ($script:docNow.Count) { $script:current = $script:docNow[0] }
            foreach ($row in $script:docNow) { $row.Status = 'Reading 0%' }
        }
        'PROGRESS' {
            $percent = [Math]::Min(80, [int](80 * [int]$text / $script:docPages))
            foreach ($row in $script:docNow) { $row.Status = "Reading $percent%" }
            Update-DocBar
        }
        'SAVED' {
            $data = $text | ConvertFrom-Json
            if ($data.number) {                             # numbering carries on into the next run
                $next = [int]$data.number + 1
                Save-DocValue @{ name_next = $next }
                $docNameNext.Text = [string]$next
            }
            $made = @($data.outputs.PSObject.Properties | ForEach-Object { [string]$_.Value })
            foreach ($row in (Get-DocRows $data.files)) {
                $row.Output = $made[0]
                $row.Review = [string]$data.record
                $row.Status = 'Checking'                  # the second reader may still look at it
                Set-DocEntry $row 'done' $data.record ''
            }
            Update-DocBar
        }
        'REREAD' {
            $data = $text | ConvertFrom-Json
            $percent = 80 + [int][Math]::Floor(19 * $data.done / [Math]::Max(1, $data.total))
            foreach ($row in (Get-DocRows $data.files)) { $row.Status = "Re-reading $percent%" }
            Update-DocBar
        }
        'CHECKED' {
            foreach ($row in (Get-DocRows ($text | ConvertFrom-Json).files)) { Set-DocDone $row }
            Update-DocBar
        }
        'FAILED' {
            $data = $text | ConvertFrom-Json
            foreach ($row in (Get-DocRows $data.files)) { Set-DocFailed $row $data.why }
        }
        'REVIEW' { $script:docReview.Add([string]($text | ConvertFrom-Json).record) }
    }
}

function Set-DocDone($row) {
    if ($row.Status -eq 'Done') { return }
    $row.Status = 'Done'
    $script:finished++
}

# Files of the batch that are part way through count for that part.
function Update-DocBar {
    $part = 0
    foreach ($row in $script:docRows) { if ($row.Status -ne 'Done' -and $row.Status -ne 'Failed') { $part += $row.Fill / 1.26 } }
    Set-Bar $part
}

function Set-DocFailed($row, [string]$why) {
    if ($row.Status -eq 'Failed') { return }
    $row.Tip = $why
    $row.Status = 'Failed'
    $script:failed++
    $script:finished++
    Set-DocEntry $row 'failed' '' $why
}

function Complete-DocumentBatch([string]$why) {
    if (-not $why) { $why = "The document reader stopped. Details: $PSScriptRoot\documents.log" }
    foreach ($row in $script:docRows) {
        if ($row.Review) { Set-DocDone $row } else { Set-DocFailed $row $why }
    }
    if (@($script:docRows | Where-Object { -not $_.Review }).Count) { $status.Text = @($script:docRows | Where-Object { -not $_.Review })[0].Tip }
    else { $status.Text = "Saved: $($script:docRows[-1].Output)" }
    Reset-DocumentBatch
    if ($script:hideDone) { [Windows.Data.CollectionViewSource]::GetDefaultView($rows).Refresh() }
}

function Reset-DocumentBatch {
    $script:docRows = @()
    $script:docBatch = $null
    $script:docNow = @()
    $script:current = $null
}

# Finished documents stay finished. The rest go back to the front of the list.
function Stop-DocumentBatch {
    Stop-Tree $script:docBatch.Process
    [void]$script:docTasks.Remove($script:docBatch)
    $again = New-Object System.Collections.Queue
    foreach ($row in $script:docRows) {
        if ($row.Review) { Set-DocDone $row }
        elseif ($row.Status -ne 'Failed') {
            $row.Status = 'Stopped'
            Set-DocEntry $row 'stopped' '' ''
            $again.Enqueue($row)
        }
    }
    foreach ($row in $script:queue) { $again.Enqueue($row) }
    $script:queue = $again
    Reset-DocumentBatch
}

# ---- Reading what the engine left for the windows. ----

function Read-DocView([string]$record) {
    $file = Join-Path (Split-Path $record) 'review.json'
    if (-not (Test-Path -LiteralPath $file)) { return }
    $view = [IO.File]::ReadAllText($file) | ConvertFrom-Json
    $view | Add-Member record $record
    $name = if ($view.title) { [string]$view.title } else { [IO.Path]::GetFileNameWithoutExtension([string]@($view.outputs.PSObject.Properties)[0].Value) }
    $view | Add-Member name $name
    $view
}

# Read whole and then let go, because the engine replaces these files. wide limits the size in memory.
function Read-PageImage([string]$path, [int]$wide) {
    $image = New-Object Windows.Media.Imaging.BitmapImage
    $image.BeginInit()
    $image.CacheOption = 'OnLoad'
    $image.CreateOptions = 'IgnoreImageCache'
    if ($wide) { $image.DecodePixelWidth = $wide }
    $image.UriSource = [uri]$path
    $image.EndInit()
    $image.Freeze()
    $image
}

# Every message that wants attention: the warning icon, the words, and OK or Yes and No. True for Yes.
function Show-Warning([string]$text, [bool]$ask) {
    $body = @'
<DockPanel Margin="22,20,22,18">
  <Image x:Name="Icon" DockPanel.Dock="Left" Width="72" Height="72" Margin="0,0,18,0" VerticalAlignment="Top" RenderOptions.BitmapScalingMode="HighQuality"/>
  <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
    <Button x:Name="Yes" Content="Yes" MinWidth="96" Margin="0,0,10,0"/>
    <Button x:Name="No" MinWidth="96" IsCancel="True" IsDefault="True"/>
  </StackPanel>
  <TextBlock x:Name="Text" TextWrapping="Wrap" LineHeight="21" VerticalAlignment="Center"/>
</DockPanel>
'@
    $box = New-Window 'Title="Purrscripter" Width="500" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"' $body
    $box.Icon = $script:icon
    $box.Add_SourceInitialized({ Set-TitleBar $this })
    # Over whichever window is in front, so it cannot open behind it.
    $front = @($script:verify.Box, $script:tools.Box, $window) | Where-Object { $_ -and $_.IsVisible } | Select-Object -First 1
    if ($front) { $box.Owner = $front }
    $box.FindName('Icon').Source = $script:warnIcon
    $box.FindName('Text').Text = $text
    $box.FindName('No').Content = if ($ask) { 'No' } else { 'OK' }
    if (-not $ask) { $box.FindName('Yes').Visibility = 'Collapsed' }
    $box.FindName('Yes').Add_Click({ [Windows.Window]::GetWindow($this).DialogResult = $true })
    $box.FindName('No').Add_Click({ [Windows.Window]::GetWindow($this).DialogResult = $false })
    [bool]$box.ShowDialog()
}

function Show-DocNote([string]$text) { [void](Show-Warning $text $false) }

function Ask-Doc([string]$text) { Show-Warning $text $true }
