# Purrscripter

A Vibe-Coded Whisper Based Video Transcribing App, made for batch runs.

Purrscripter turns a pile of recordings into timestamped transcripts without babysitting. Drop in videos or audio, or a text file listing them, and let it run. It works on your own computer with Whisper, so your recordings are never uploaded. When the run is done it asks for the things only a person knows, such as who each speaker is and what was said in the unclear spots, and fixes the saved files in place.

![A run in progress, with a bar for each file and one for the whole run](docs/screenshots/running.png)

## What it does

- Transcripts with timestamps, plus optional paragraphs and `.srt` subtitles
- Speaker labels, with names filled in after the run
- Marks words Whisper was unsure of so you can check them against the audio
- Timestamped screen captures from video
- Runs a list of files, with a checklist before it starts
- Resume view for the last five jobs, showing what was missed
- Renames speakers in a saved transcript dropped onto the window

## Screenshots

### Choose what runs

Drop a list and pick the files. Ones that already have a transcript start switched off.

![Checklist of files with sizes, lengths and Remove buttons](docs/screenshots/checklist.png)

### Finish up

Name the speakers and check the unclear lines after the run, or skip and keep the placeholders.

<img src="docs/screenshots/finish.png" alt="Finish up window with speaker labels and unclear lines" width="640">

Screenshots use made-up sample files.

## Setup

You need Windows 10 or 11, Python 3, and [ffmpeg](https://ffmpeg.org/) on your PATH. It was built with Python 3.14.

Download this repository (Code, then Download ZIP) and unzip it. In PowerShell, from that folder:

```powershell
pip install -r requirements.txt
```

The speech model downloads on first use (about 1.6 GB). "Try again" on an unclear line uses a larger one (about 3 GB).

Speaker labels need two more models:

```powershell
$base = 'https://github.com/k2-fsa/sherpa-onnx/releases/download'
New-Item -ItemType Directory -Force models | Out-Null
Invoke-WebRequest "$base/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2" -OutFile models\segmentation.tar.bz2 -UseBasicParsing
Invoke-WebRequest "$base/speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx" -OutFile models\voice.onnx -UseBasicParsing
tar -xjf models\segmentation.tar.bz2 -C models
Remove-Item models\segmentation.tar.bz2
```

## Run

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\Transcriber.ps1
```

## Credits

- Released under the MIT License by Field Notes Advisory - Clark Riddle
- Vibe coded with Claude Code. Designed by Gemini.
- Success sound effect by [Vadim](https://pixabay.com/users/vadim_makes_sound-54823268/) from Pixabay
- Drop sound effect by [SoundShelfStudio](https://pixabay.com/users/soundshelfstudio-46480698/) from Pixabay

The sounds are under the [Pixabay License](https://pixabay.com/service/license-summary/), not the MIT License. The models and libraries have their own terms.
