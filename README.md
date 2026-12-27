# Purrscripter

A Vibe-Coded Whisper Based Video Transcribing App, made for batch runs.

A drag and drop transcription app for Windows. Recordings are transcribed on your own computer with Whisper; nothing is uploaded.

![Purrscripter mascot](assets/mascot.png)

## What it does

- Transcripts with timestamps, plus optional paragraphs and `.srt` subtitles
- Speaker labels, with names filled in after the run
- Marks words Whisper was unsure of so you can check them against the audio
- Timestamped screen captures from video
- Runs a text file of full video paths, with a checklist before it starts
- Resume view for the last five jobs

## Setup

You need Windows 10 or 11, Python 3, and [ffmpeg](https://ffmpeg.org/) on your PATH. It was built with Python 3.14.

In PowerShell, from the app folder:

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
