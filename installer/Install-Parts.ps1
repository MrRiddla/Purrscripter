# Run by the installer after the app files are copied: gets Python, ffmpeg, the Python
# libraries and the speaker models. Safe to run again; anything already present is skipped.
# -CheckOnly reports what is missing and changes nothing.
param([string]$App = (Split-Path $PSScriptRoot), [switch]$CheckOnly)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # the built-in progress bar makes downloads crawl

function Update-SearchPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
        [Environment]::GetEnvironmentVariable('Path', 'User')
}

# The Microsoft Store leaves a python.exe that only opens the Store, so ask it something.
function Test-Python {
    try { (& python -c 'import sys; print(sys.version_info >= (3, 10))' 2>$null) -eq 'True' } catch { $false }
}

function Test-Ffmpeg { [bool](Get-Command ffmpeg -ErrorAction SilentlyContinue) -and [bool](Get-Command ffprobe -ErrorAction SilentlyContinue) }

function Add-Tool([string]$name, [string]$id, [scriptblock]$there) {
    if (& $there) { Write-Host "$name is already installed."; return }
    if ($CheckOnly) { Write-Host "$name is missing. Setup would install it with winget ($id)."; return }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "$name is needed and winget is not on this computer. Install $name, then run Setup again."
    }
    Write-Host "Installing $name..." -ForegroundColor Cyan
    & winget install --exact --id $id --source winget
    Update-SearchPath
    if (-not (& $there)) { throw "$name did not install. Install it yourself, then run Setup again." }
}

try {
    Write-Host 'Setting up Purrscripter. This can take several minutes.' -ForegroundColor Yellow
    Update-SearchPath
    Add-Tool 'Python' 'Python.Python.3.14' { Test-Python }
    Add-Tool 'FFmpeg' 'Gyan.FFmpeg' { Test-Ffmpeg }

    # The NVIDIA library is large and only helps on an NVIDIA card.
    $nvidia = [bool](Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA' })
    $wanted = Get-Content (Join-Path $App 'requirements.txt') |
        Where-Object { $_ -and $_ -notmatch '^\s*#' -and ($nvidia -or $_ -notmatch '^nvidia-') }
    if ($CheckOnly) { Write-Host "Setup would run pip install for: $($wanted -join ', ')" }
    else {
        Write-Host 'Installing the speech libraries...' -ForegroundColor Cyan
        & python -m pip install --disable-pip-version-check $wanted
        if ($LASTEXITCODE) { throw 'The speech libraries did not install. The lines above say why.' }
    }

    $models = Join-Path $App 'models'
    $base = 'https://github.com/k2-fsa/sherpa-onnx/releases/download'
    $split = Join-Path $models 'sherpa-onnx-pyannote-segmentation-3-0\model.onnx'
    $voice = Join-Path $models 'voice.onnx'
    if ((Test-Path $split) -and (Test-Path $voice)) { Write-Host 'Speaker models are already there.' }
    elseif ($CheckOnly) { Write-Host 'Setup would download the two speaker models.' }
    else {
        Write-Host 'Downloading the speaker models...' -ForegroundColor Cyan
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        New-Item -ItemType Directory -Force $models | Out-Null
        if (-not (Test-Path $split)) {
            $pack = Join-Path $models 'segmentation.tar.bz2'
            Invoke-WebRequest "$base/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2" -OutFile $pack -UseBasicParsing
            & tar -xjf $pack -C $models
            if ($LASTEXITCODE) { throw 'Could not unpack the speaker model.' }
            Remove-Item $pack
        }
        if (-not (Test-Path $voice)) {
            # Downloaded under another name first, so a cut-off file is not mistaken for a whole one.
            Invoke-WebRequest "$base/speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx" -OutFile "$voice.part" -UseBasicParsing
            Move-Item "$voice.part" $voice
        }
    }
    Write-Host 'Done. The speech model itself (about 1.6 GB) downloads the first time you transcribe.' -ForegroundColor Green
    $result = 0
} catch {
    Write-Host "Setup did not finish: $($_.Exception.Message)" -ForegroundColor Red
    $result = 1
}
if (-not $CheckOnly) { [void](Read-Host 'Press Enter to close this window') }
exit $result
