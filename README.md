# Purrscripter

A Vibe-Coded Whisper Based Video Transcribing App, made for batch runs. Now it reads scanned documents too.

**Free. No in-app purchases, no ads.** Honestly, I'm not about that life.

Purrscripter turns a pile of recordings into timestamped transcripts without babysitting. Drop in videos or audio, or a text file listing them, and let it run. It works on your own computer with Whisper, so your recordings are never uploaded. When the run is done it asks for the things only a person knows, such as who each speaker is and what was said in the unclear spots, and fixes the saved files in place.

![A run in progress, with a bar for each file and one for the whole run](docs/screenshots/running.png)

## What it does

- Transcripts with timestamps, plus optional paragraphs and `.srt` subtitles
- Speaker labels, with names filled in after the run
- Marks words Whisper was unsure of so you can check them against the audio
- Timestamped screen captures from video
- Runs a list of files, with a checklist before it starts
- Sorts by order added, name or size, can group by folder, and can hide finished files
- [Lets your AI assistant write that list for you](#let-your-ai-assistant-build-the-list)
- Resume view for the last five jobs, showing what was missed
- "Circle back": a plain-text report of a job to paste to your AI assistant, showing which files got what and where they are
- Renames speakers in a saved transcript dropped onto the window
- [Reads scanned documents and photos of pages](#documents-bad-scans-in-clean-files-out) (new)

## Documents: bad scans in, clean files out

<img src="assets/mascot-documents.png" alt="Purrscripter's documents mascot" width="180" align="right">

**New, and still being tested.** The installer sets it up if you leave its box ticked. It needs Python 3.12 or newer and downloads about 600 MB.

Drop PDFs or photos of pages on the window and get back a searchable PDF, Markdown and JSON.

- Reads on your own computer, so your documents are never uploaded
- Straightens and cleans pages, and can join photos into one document
- Flags the spots it is unsure of, then shows you each one on the page with its line number
- A second reader checks weak pages (needs an NVIDIA graphics card)
- Text still unverified is marked in the Markdown and JSON, so an AI reading them knows not to rely on it
- "Circle back" packages pictures of chosen spots and a prompt for your own AI assistant, and takes its reply back in
- Names files with the date, a number, your own text or both, and remembers your choice
- Redo a single page, split a document, and see past document jobs

A word read wrong with high confidence may not be flagged. Check anything that matters against the page.

![A finished run on two made-up sample photos](docs/screenshots/documents.png)

<img src="docs/screenshots/verify.png" alt="A doubtful spot shown on the page with both readings" width="640">

The second reader (LightOnOCR) is not part of Setup yet. Without it you get one reading per spot.

### Naming the files

The column beside the options sets what goes in front of each document's name:

| Choice | Example |
|---|---|
| Date | `2026_03_14_Lease.pdf` |
| Date + my text | `2026_03_14_AB_Lease.pdf` |
| Number + my text | `1_AB_Lease.pdf`, then `2_AB_...` |
| Typed | Whatever you type, then the file's name |

With a date or a number you can also turn on **Replace the file's name** (`2026_03_14_AB.pdf`). Repeats get `_2`, and earlier output is never overwritten. **Save as default** keeps your choices for next time. Numbering carries on from run to run.

### Circle back

While verifying, tick **Also send to Circle back** and then answer or skip as usual. Your answer stays even if your assistant reads the spot differently, and you're told where it did. With **Log** on, the log records what you did with each spot.

## Let your AI assistant build the list

Use your favorite desktop AI app (one that can see your files) to make the batch file. **Build a list...** in the app shows a detailed prompt with a Copy button, or use this short one:

```text
Make a batch list for Purrscripter. Find every video and audio file in my Videos folder,
including subfolders. Save it as video_list.txt on my Desktop: one full path per line,
copied exactly, nothing else. Don't change the recordings. Show me the list first.
```

Then drop `video_list.txt` on Purrscripter and check the list before it runs. There are [more prompts below](#batch-lists-with-help-from-an-ai-assistant), including one for chat-only local models.

## Screenshots

### Choose what runs

Drop a list and pick the files. Ones that already have a transcript start switched off.

![Checklist of files with sizes, lengths and Remove buttons](docs/screenshots/checklist.png)

### Finish up

Name the speakers and check the unclear lines after the run, or skip and keep the placeholders.

<img src="docs/screenshots/finish.png" alt="Finish up window with speaker labels and unclear lines" width="640">

Screenshots use made-up sample files.

## Two models and "Try again"

| Model | Used for | Download |
|---|---|---|
| Fast (`large-v3-turbo`) | All normal transcribing | About 1.6 GB, on first use |
| Larger (`large-v3`) | Only "Try again", if you choose it | About 3 GB, optional |

**Try again** sits under each unclear line in the Finish up window. It re-listens to just that line with cleaned-up sound and puts the result in the text box, for you to keep or edit.

The first time you press it, Purrscripter asks whether to download the larger model or use the fast one you already have. Nothing large downloads without a yes. If the larger model is already on your computer, it is used without asking.

## Batch lists, with help from an AI assistant

A batch list is a plain `.txt` file with one full path per line. Drop it on the window, or use **Run a list...**. Lines starting with `#` are ignored.

```text
# Spring interviews
C:\Users\you\Videos\Interview part 1.mp4
C:\Users\you\Videos\Interview part 2.mp4
D:\Recordings\Site walkthrough.m4a
```

### If the assistant can open your files

For desktop apps and local agents with file access. Fill in the brackets and paste:

```text
Make a list file for Purrscripter, an app that transcribes recordings and reads documents.

Which files: look in [folder, including subfolders] for [what I want, for example "everything from March"].

The list must be:
- A plain UTF-8 text file named video_list.txt on my Desktop. Not Word, PDF or Markdown.
- One file per line, as the full path from the drive letter, with the extension.
- Only these kinds: recordings (mp4, mov, mkv, avi, webm, m4a, mp3, wav and similar) and documents (pdf, jpg, jpeg, png, tif, tiff, bmp, webp).
- No numbering, bullets, quotes, headings or commentary. A line starting with # is a comment.
- Paths copied exactly. Never guess or invent one.

The file should look like this:

# March files
C:\Users\you\Videos\Interview part 1.mp4
C:\Users\you\Documents\Signed lease.pdf
C:\Users\you\Pictures\Receipt.jpg

Do not move, rename or change any of the files. Before saving, show me the list and how many files it has. If you are unsure whether a file belongs, ask me. If you cannot save files, reply with the list in one code block and I will save it.
```

### If you have already been talking about the files

**Build a list...** has a tick box for this. The prompt is:

```text
Make a list file for Purrscripter, an app that transcribes recordings and reads documents.

Which files: take the files we've discussed in this conversation and [what to do with them, for example "list all of them" or "list only the ones from March"].
Use full paths that appear in this conversation or that you can confirm in a folder listing. If you know a file by name but not where it is, ask me.

The list must be:
- A plain UTF-8 text file named video_list.txt on my Desktop. Not Word, PDF or Markdown.
- One file per line, as the full path from the drive letter, with the extension.
- Only these kinds: recordings (mp4, mov, mkv, avi, webm, m4a, mp3, wav and similar) and documents (pdf, jpg, jpeg, png, tif, tiff, bmp, webp).
- No numbering, bullets, quotes, headings or commentary. A line starting with # is a comment.
- Paths copied exactly. Never guess or invent one.

The file should look like this:

# March files
C:\Users\you\Videos\Interview part 1.mp4
C:\Users\you\Documents\Signed lease.pdf
C:\Users\you\Pictures\Receipt.jpg

Do not move, rename or change any of the files. Before saving, show me the list and how many files it has. If you are unsure whether a file belongs, ask me. If you cannot save files, reply with the list in one code block and I will save it.
```

### If the assistant can only chat

For a local model with no file access. First get the paths yourself: change the folder, then run this in PowerShell. It copies them to the clipboard.

```powershell
Get-ChildItem "$env:USERPROFILE\Videos" -Recurse -File | Where-Object Extension -in '.mp4','.mov','.mkv','.avi','.webm','.m4a','.mp3','.wav','.pdf','.jpg','.jpeg','.png','.tif','.tiff','.bmp','.webp' | ForEach-Object FullName | Set-Clipboard
```

Then paste this, with your paths under it:

```text
Below are file paths. Keep only the ones that match: [which recordings you want].
Reply with a single code block and nothing else: one path per line, copied exactly,
with no numbering, quotes or changes. Do not add any path that is not below.

[paste the paths here]
```

Save the reply as a `.txt` file. If you want every file, you don't need an assistant: paste the paths straight into the text file.

The app shows the checklist before anything runs, so check it there. An assistant that runs online will see your file names.

## Install

Download [Purrscripter-Setup.exe](https://github.com/MrRiddla/Purrscripter/releases/latest) from the latest release and run it. It works on Windows 10 or 11.

The installer adds the app for your user account, with a Start menu entry and an optional desktop icon. A setup window then installs anything missing: Python and FFmpeg (through winget), the speech libraries, the speaker models and, if ticked, the document readers. It needs an internet connection and can take several minutes.

The installer is not code-signed, so Windows may say it protected your PC. Choose **More info**, then **Run anyway**.

To build the installer yourself, install [Inno Setup 6](https://jrsoftware.org/isinfo.php) and compile `installer\Purrscripter.iss`.

## Manual setup

You need Windows 10 or 11, Python 3, and [ffmpeg](https://ffmpeg.org/) on your PATH. It was built with Python 3.14.

Download this repository (Code, then Download ZIP) and unzip it. In PowerShell, from that folder:

```powershell
pip install -r requirements.txt
```

The fast speech model downloads on first use (about 1.6 GB).

Speaker labels need two more models:

```powershell
$base = 'https://github.com/k2-fsa/sherpa-onnx/releases/download'
New-Item -ItemType Directory -Force models | Out-Null
Invoke-WebRequest "$base/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2" -OutFile models\segmentation.tar.bz2 -UseBasicParsing
Invoke-WebRequest "$base/speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx" -OutFile models\voice.onnx -UseBasicParsing
tar -xjf models\segmentation.tar.bz2 -C models
Remove-Item models\segmentation.tar.bz2
```

To add document reading (Python 3.12 or newer):

```powershell
python -m venv documents\venv
documents\venv\Scripts\python.exe -m pip install -r requirements-documents.txt
documents\venv\Scripts\python.exe documents\setup_models.py models
```

## Run

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\Transcriber.ps1
```

## Built with

None of these are included in this repository. Setup downloads them, or you install them yourself.

| Component | What it does here | License |
|---|---|---|
| [Whisper](https://github.com/openai/whisper) by OpenAI | Speech recognition models | MIT |
| [faster-whisper](https://github.com/SYSTRAN/faster-whisper) by SYSTRAN | Runs Whisper | MIT |
| [CTranslate2](https://github.com/OpenNMT/CTranslate2) | Engine under faster-whisper | MIT |
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | Tells speakers apart | Apache 2.0 |
| [pyannote segmentation 3.0](https://huggingface.co/pyannote/segmentation-3.0) | Finds where each voice starts and stops | MIT |
| [WeSpeaker ResNet34](https://github.com/wenet-e2e/wespeaker/blob/master/docs/pretrained.md), trained on VoxCeleb | Matches voices | CC BY 4.0 |
| [PyAV](https://github.com/PyAV-Org/PyAV) | Reads audio and video | BSD 3-Clause |
| [NumPy](https://numpy.org/) | Number handling | BSD 3-Clause and others |
| [FFmpeg](https://ffmpeg.org/) | Screen captures and playback clips | [Its own terms](https://ffmpeg.org/legal.html) |
| [LegereOCR](https://pypi.org/project/legereocr/) | Reads document pages | Apache 2.0 and MIT |
| [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) models | What LegereOCR reads with | Apache 2.0 |
| [UVDoc](https://github.com/tanguymagne/UVDoc) model | Flattens curved pages | MIT |
| [Flattener](https://github.com/deveworld/flattener) and its models | Cleans up photos of pages | Apache 2.0, MIT, OFL 1.1 |
| [LightOnOCR](https://huggingface.co/lightonai/LightOnOCR-3-1B) by LightOn | Optional second reader | Apache 2.0 |
| [ONNX Runtime](https://github.com/microsoft/onnxruntime) and [ONNX](https://github.com/onnx/onnx) | Run the models | MIT, Apache 2.0 |
| [OpenCV](https://opencv.org/) | Picture cleanup | Apache 2.0 |
| [Pillow](https://python-pillow.org/) | Reads and saves pictures | MIT-CMU |
| [pikepdf](https://github.com/pikepdf/pikepdf) | Writes PDFs | MPL 2.0 |
| [pypdfium2](https://github.com/pypdfium2-team/pypdfium2) | Opens PDFs | Apache 2.0, BSD 3-Clause and others |

## Credits

- Released under the MIT License by Field Notes Advisory - Clark Riddle
- Vibe coded with Claude Code. Designed by Gemini.
- Success sound effect by [Vadim](https://pixabay.com/users/vadim_makes_sound-54823268/) from Pixabay
- Drop sound effect by [SoundShelfStudio](https://pixabay.com/users/soundshelfstudio-46480698/) from Pixabay

The sounds are under the [Pixabay License](https://pixabay.com/service/license-summary/), not the MIT License. The models and libraries have their own terms.
