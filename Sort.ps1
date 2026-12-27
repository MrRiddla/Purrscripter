# Sort, group by folder and Filter Done, shared by the file list, the list checklist and the Resume view.
# Loaded by Transcriber.ps1.

$script:sortMode = 0          # 0 as added, 1 name, 2 size
$script:grouped = $false
$script:hideDone = $false
$script:unsorted = $false     # files were added since the file list was last put in order
$script:settingSort = $false

# "part 2" comes before "part 10".
function Get-NameKey([string]$text) {
    [regex]::Replace($text.ToLower(), '\d+', [Text.RegularExpressions.MatchEvaluator]{ param($m) $m.Value.PadLeft(12, '0') })
}

# Each thing is @{ Item; Path; Index; Size }. Returns them in display order, with Folder filled in.
# Folders follow the order their first file was added, or A to Z when sorting by name or size.
function Get-SortOrder($things) {
    $first = @{}
    foreach ($t in $things) {
        $t.Folder = [IO.Path]::GetDirectoryName([string]$t.Path)
        if (-not $first.ContainsKey($t.Folder) -or $t.Index -lt $first[$t.Folder]) { $first[$t.Folder] = $t.Index }
    }
    $by = @()
    if ($script:grouped) {
        if ($script:sortMode -eq 0) { $by += @{ Expression = { $first[$_.Folder] } } }
        else { $by += @{ Expression = { Get-NameKey $_.Folder } } }
    }
    if ($script:sortMode -eq 2) { $by += @{ Expression = { [double]$_.Size }; Descending = $true } }
    if ($script:sortMode -ne 0) { $by += @{ Expression = { Get-NameKey ([IO.Path]::GetFileName([string]$_.Path)) } } }
    $by += @{ Expression = { $_.Index } }
    @($things | Sort-Object -Property $by)
}

function New-FolderHeader([string]$folder) {
    $text = New-Text $folder '#FCE3B6' 12.5
    $text.FontWeight = 'SemiBold'
    $text.TextWrapping = 'Wrap'
    $text.Margin = '4,10,4,2'
    $text
}

# The file list. Waiting files are transcribed in the order shown.
function Update-RowOrder {
    $script:unsorted = $false
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:rows)
    $view.GroupDescriptions.Clear()
    $view.Filter = $null
    $ordered = @(Get-SortOrder @($script:rows | ForEach-Object { @{ Item = $_; Path = $_.FilePath; Index = $_.Added; Size = $_.Bytes } }))
    for ($i = 0; $i -lt $ordered.Count; $i++) {
        $now = $script:rows.IndexOf($ordered[$i].Item)
        if ($now -ne $i) { $script:rows.Move($now, $i) }
    }
    if ($script:hideDone) { $view.Filter = [Predicate[object]]{ param($row) $row.Status -ne 'Done' } }
    if ($script:grouped) { [void]$view.GroupDescriptions.Add((New-Object Windows.Data.PropertyGroupDescription 'Folder')) }
    if ($script:queue.Count) {
        $waiting = New-Object System.Collections.Queue
        foreach ($row in $script:rows) { if ($script:queue.Contains($row)) { $waiting.Enqueue($row) } }
        $script:queue = $waiting
    }
}

# The checklist before a list run. Only the display moves; $script:picks keeps the list's own order.
function Update-PickOrder {
    $script:pickFiles.Children.Clear()
    $index = 0
    $things = @($script:picks | ForEach-Object { @{ Item = $_; Path = $_.Item.path; Index = ($index++); Size = $_.Item.size } })
    $folder = $null
    foreach ($thing in @(Get-SortOrder $things)) {
        if ($script:hideDone -and $thing.Item.Item.done) { continue }
        if ($script:grouped -and $thing.Folder -ne $folder) {
            $folder = $thing.Folder
            [void]$script:pickFiles.Children.Add((New-FolderHeader $folder))
        }
        [void]$script:pickFiles.Children.Add($thing.Item.Row)
    }
}

# Either set of controls changes the order everywhere.
function Set-Sort([int]$mode, [bool]$group, [bool]$hide) {
    if ($script:settingSort) { return }
    $script:settingSort = $true
    $script:sortMode = $mode
    $script:grouped = $group
    $script:hideDone = $hide
    foreach ($box in $script:sortBy, $script:jobSortBy) { $box.SelectedIndex = $mode }
    foreach ($box in $script:byFolder, $script:jobByFolder) { $box.IsChecked = $group }
    foreach ($box in $script:hideDoneBox, $script:jobHideDone) { if ($box) { $box.IsChecked = $hide } }
    $script:settingSort = $false
    Update-RowOrder
    if ($script:pickView.Visibility -eq 'Visible') { Update-PickOrder; Update-PickTotal }
    if ($script:resumeView.Visibility -eq 'Visible') { Show-Job $script:shownJob }
    Update-Controls
}

foreach ($box in $script:sortBy, $script:jobSortBy) {
    foreach ($name in 'As added', 'Name (A to Z)', 'Size (largest first)') { [void]$box.Items.Add($name) }
    $box.SelectedIndex = 0
}
$script:sortBy.Add_SelectionChanged({ Set-Sort $script:sortBy.SelectedIndex $script:grouped $script:hideDone })
$script:jobSortBy.Add_SelectionChanged({ Set-Sort $script:jobSortBy.SelectedIndex $script:grouped $script:hideDone })
foreach ($box in $script:byFolder, $script:jobByFolder) {
    $box.Add_Checked({ Set-Sort $script:sortMode $true $script:hideDone })
    $box.Add_Unchecked({ Set-Sort $script:sortMode $false $script:hideDone })
}
foreach ($box in $script:hideDoneBox, $script:jobHideDone) {
    $box.Add_Checked({ Set-Sort $script:sortMode $script:grouped $true })
    $box.Add_Unchecked({ Set-Sort $script:sortMode $script:grouped $false })
}
