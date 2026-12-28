"""Transcription worker for Transcriber.ps1.

Reads one file path per line on stdin. Writes "KIND|text" lines on stdout.
Everything runs on this computer; only the model is downloaded, once.
"""
import json
import os
import site
import subprocess
import sys
import tempfile
import traceback
from datetime import datetime
from pathlib import Path

MODEL = "large-v3-turbo"
CAREFUL_MODEL = "large-v3"  # slower; only for "Try again" on a single line
HERE = Path(__file__).resolve().parent

out = open(sys.stdout.fileno(), "w", encoding="utf-8", buffering=1, closefd=False)
log = open(os.environ.get("TRANSCRIBER_LOG") or HERE / "transcriber.log", "a" if "TRANSCRIBER_LOG" in os.environ else "w", encoding="utf-8", buffering=1)
sys.stdout = sys.stderr = log

os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"

# NVIDIA's pip packages keep their DLLs where Windows does not look.
for base in site.getsitepackages() + [site.getusersitepackages()]:
    for folder in Path(base).glob("nvidia/*/bin"):
        os.environ["PATH"] = f"{folder}{os.pathsep}{os.environ['PATH']}"
        os.add_dll_directory(str(folder))


# The stretch of the current file's bar that progress is mapped onto. When transcribing follows
# screen captures, the captures get the first tenth and the rest gets what is left.
progress_span = (0, 100)


def say(kind, text=""):
    if kind == "PROGRESS":
        low, high = progress_span
        text = low + int(int(text) * (high - low) / 100)
    # Only line breaks are removed: paths may hold double spaces.
    out.write(f"{kind}|{' '.join(str(text).splitlines())}\n")


def load(device, name=MODEL):
    from faster_whisper import WhisperModel

    compute = "int8_float16" if device == "cuda" else "int8"
    try:
        return WhisperModel(name, device=device, compute_type=compute, local_files_only=True)
    except Exception:
        size = "3 GB" if name == CAREFUL_MODEL else "1.6 GB"
        say("STATUS", f"Downloading the speech model (first time only, about {size})...")
        return WhisperModel(name, device=device, compute_type=compute)


def clock(seconds):
    """A time as subtitle files write it."""
    s, ms = divmod(int(round(seconds * 1000)), 1000)
    m, s = divmod(s, 60)
    h, m = divmod(m, 60)
    return f"{h:02}:{m:02}:{s:02},{ms:03}"


def output_folder(video):
    return video.with_name(f"{video.stem}_transcripts")


def output_paths(video):
    """Transcript and subtitle names that do not overwrite anything."""
    number = 1
    while True:
        tag = "" if number == 1 else f" ({number})"
        txt = output_folder(video) / "transcripts" / f"{video.stem}{tag}.txt"
        srt = output_folder(video) / "subtitles" / f"{video.stem}{tag}.srt"
        if not txt.exists() and not srt.exists():
            return txt, srt
        number += 1


def read_audio(video):
    """16 kHz mono samples. faster-whisper 1.2.1's own reader fails with the installed PyAV 19."""
    import numpy

    done = subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-i", str(video),
         "-map", "0:a:0", "-ac", "1", "-ar", "16000", "-f", "f32le", "-"],
        capture_output=True,
        creationflags=subprocess.CREATE_NO_WINDOW,
    )
    if done.returncode:
        raise ValueError(done.stderr.decode("utf-8", "replace")[-400:])
    return numpy.frombuffer(done.stdout, numpy.float32)


def transcribe(model, audio, words, labels):
    # With speaker labels to follow, transcription is the first 80% of the bar.
    share = 80 if labels else 99
    segments, info = model.transcribe(audio, vad_filter=True, beam_size=5, word_timestamps=words)
    done = []
    for seg in segments:
        done.append(seg)
        if info.duration:
            say("PROGRESS", min(share, int(seg.end * share / info.duration)))
    return done


def find_voices(audio, count):
    """Who spoke when, as (start, end, voice). count is "auto" or a number of people."""
    import sherpa_onnx

    models = HERE / "models"
    config = sherpa_onnx.OfflineSpeakerDiarizationConfig(
        segmentation=sherpa_onnx.OfflineSpeakerSegmentationModelConfig(
            pyannote=sherpa_onnx.OfflineSpeakerSegmentationPyannoteModelConfig(
                model=str(models / "sherpa-onnx-pyannote-segmentation-3-0" / "model.onnx")
            ),
            num_threads=4,
        ),
        embedding=sherpa_onnx.SpeakerEmbeddingExtractorConfig(model=str(models / "voice.onnx"), num_threads=4),
        clustering=sherpa_onnx.FastClusteringConfig(
            num_clusters=-1 if count == "auto" else int(count), threshold=0.5
        ),
        min_duration_on=0.3,
        min_duration_off=0.5,
    )
    if not config.validate():
        raise RuntimeError(f"The voice models are missing from {models}")
    def progress(processed, total):
        say("PROGRESS", 80 + int(19 * processed / max(total, 1)))
        return 0

    result = sherpa_onnx.OfflineSpeakerDiarization(config).process(audio, callback=progress).sort_by_start_time()
    return [(turn.start, turn.end, turn.speaker) for turn in result]


def voice_at(turns, start, end):
    """The voice that overlaps this stretch most, or else the nearest one."""
    overlap = {}
    for a, b, voice in turns:
        shared = min(b, end) - max(a, start)
        if shared > 0:
            overlap[voice] = overlap.get(voice, 0) + shared
    if overlap:
        return max(overlap, key=overlap.get)
    middle = (start + end) / 2
    return min(turns, key=lambda t: max(t[0] - middle, middle - t[1]))[2]


def split_by_voice(segments, turns):
    """(start, end, text, speaker number) lines, broken where the voice changes."""
    numbers = {}
    lines = []
    for seg in segments:
        first = True
        for word in seg.words or []:
            voice = voice_at(turns, word.start, word.end)
            number = numbers.setdefault(voice, len(numbers) + 1)
            if not first and lines[-1][3] == number:
                a, _, text, _ = lines[-1]
                lines[-1] = (a, word.end, text + word.word, number)
            else:
                lines.append((word.start, word.end, word.word, number))
            first = False
    return [(a, b, text.strip(), n) for a, b, text, n in lines]


def write_clip(path, audio, start, end):
    import numpy
    import wave

    piece = audio[int(start * 16000) : int(min(end, start + 8) * 16000)]
    with wave.open(str(path), "wb") as clip:
        clip.setnchannels(1)
        clip.setsampwidth(2)
        clip.setframerate(16000)
        clip.writeframes((numpy.clip(piece, -1, 1) * 32767).astype(numpy.int16).tobytes())


def ask_names(lines, audio, video):
    """Shows the window one sample per speaker and waits for {"1": "name", ...}."""
    with tempfile.TemporaryDirectory(prefix="transcriber-") as folder:
        voices = []
        for number in sorted({line[3] for line in lines}):
            start, end, text, _ = max((x for x in lines if x[3] == number), key=lambda x: x[1] - x[0])
            clip = Path(folder) / f"speaker{number}.wav"
            write_clip(clip, audio, start, end)
            voices.append({"number": number, "sample": text[:160], "clip": str(clip)})
        say("NAMES", json.dumps({"file": video.name, "voices": voices}))
        reply = sys.stdin.buffer.readline().decode("utf-8-sig").strip()
    return json.loads(reply or "{}")


def paragraphs(lines):
    """(start, speaker number, text) blocks: one per turn, or split at pauses when there are no speakers."""
    blocks = []
    previous_end = 0
    for start, end, text, number in lines:
        same = bool(blocks) and blocks[-1][1] == number
        if same:
            # A long stretch gets a new paragraph, and so a new timestamp, at a sentence end.
            long = start - blocks[-1][0] > 30 and blocks[-1][2].endswith((".", "?", "!"))
            same = not long and (number is not None or start - previous_end < 2)
        if same:
            blocks[-1] = (blocks[-1][0], number, f"{blocks[-1][2]} {text}")
        else:
            blocks.append((start, number, text))
        previous_end = end
    return blocks


def render(lines, names, wanted):
    """(transcript, subtitles) as text. lines are (start, end, text, speaker number or None)."""

    def said(text, number):
        if number is None:
            return text
        return f"{names.get(str(number)) or f'Speaker {number}'}: {text}"

    if "paragraphs" in wanted:
        blocks, gap = paragraphs(lines), "\n"
    else:
        blocks, gap = [(a, n, t) for a, _, t, n in lines], ""
    transcript = gap.join(f"[{clock(a)[:8]}] {said(t, n)}\n" for a, n, t in blocks) or "(no speech found)\n"
    subtitles = "".join(
        f"{i}\n{clock(a)} --> {clock(b)}\n{said(t, n)}\n\n" for i, (a, b, t, n) in enumerate(lines, 1)
    )
    return transcript, subtitles


def save(txt, srt, lines, names, wanted):
    """wanted may name "paragraphs" and "srt"."""
    transcript, subtitles = render(lines, names, wanted)
    txt.parent.mkdir(parents=True, exist_ok=True)
    txt.write_text(transcript, encoding="utf-8-sig")
    if "srt" in wanted:
        srt.parent.mkdir(parents=True, exist_ok=True)
        srt.write_text(subtitles, encoding="utf-8-sig")


# ---- Review data: kept on disk so names and unclear words can be corrected after a run. ----

SHAKY = 0.5  # a word Whisper is less sure of than this is marked


def plain(words):
    return "".join(w[0] for w in words).strip()


def marked(words):
    """The line with each run of unsure words shown as (unclear: what Whisper guessed)."""
    text, run = "", []
    for word in [*words, None]:
        if word and word[1] < SHAKY:
            run.append(word[0])
            continue
        if run:
            text += f" (unclear: {''.join(run).strip()})"
            run = []
        if word:
            text += word[0]
    return text.strip()


def current_lines(data):
    """The lines as they should read now: corrections first, then placeholders."""
    result = []
    for index, line in enumerate(data["lines"]):
        text = data["texts"].get(str(index))
        if text is None:
            text = (marked if data["mark"] else plain)(line["words"]) if line["words"] else line["text"]
        result.append((line["start"], line["end"], text, line["number"]))
    return result


def review_data(video, txt, srt, wanted, segments, lines):
    words = [word for seg in segments for word in seg.words or []]
    taken = 0
    kept = []
    for start, end, text, number in lines:
        said = []
        # A line is its words joined up, so take words until the line is covered.
        while taken < len(words) and len("".join(w.word for w in said).strip()) < len(text):
            said.append(words[taken])
            taken += 1
        kept.append({
            "start": round(start, 2),
            "end": round(end, 2),
            "number": number,
            "text": text,
            "words": [[w.word, round(float(w.probability), 2), round(w.start, 2), round(w.end, 2)] for w in said],
        })
    return {
        "file": video.name, "media": str(video.resolve()), "txt": str(txt), "srt": str(srt),
        "wanted": wanted, "mark": "mark" in wanted, "names": {}, "texts": {}, "lines": kept,
    }


def write_json(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value), encoding="ascii")
    temporary.replace(path)


def store_review(data, video):
    folder = HERE / "reviews"
    folder.mkdir(exist_ok=True)
    path = folder / f"{datetime.now():%Y-%m-%d_%H%M%S_%f} {video.stem[:60]}.json"
    write_json(path, data)
    return path


def keep_hand_edits(path, expected):
    """If the file is not what the app last wrote, someone edited it: copy it before rewriting."""
    now = path.read_text(encoding="utf-8-sig")
    if now == expected:
        return ""
    number = 1
    while True:
        tag = "" if number == 1 else f" ({number})"
        copy = path.with_name(f"{path.stem}.before-corrections{tag}{path.suffix}")
        if not copy.exists():
            break
        number += 1
    copy.write_bytes(path.read_bytes())
    return str(copy)


def apply(request):
    """Rewrites a transcript (and subtitles) in place with the names and lines typed in."""
    path = Path(request["review"])
    data = json.loads(path.read_text(encoding="utf-8"))
    txt, srt, wanted = Path(data["txt"]), Path(data["srt"]), data["wanted"]
    if not txt.exists():
        raise FileNotFoundError(f"The transcript was moved or deleted: {txt}")
    transcript, subtitles = render(current_lines(data), data["names"], wanted)
    copies = [keep_hand_edits(txt, transcript)]
    if "srt" in wanted and srt.exists():
        copies.append(keep_hand_edits(srt, subtitles))
    data["names"].update(request["names"])
    data["texts"].update(request["texts"])
    save(txt, srt, current_lines(data), data["names"], wanted)
    write_json(path, data)
    return ", ".join(c for c in copies if c)


def add_subtitles(request):
    """Writes the subtitle file for an earlier run from its review data."""
    path = Path(request["review"])
    data = json.loads(path.read_text(encoding="utf-8"))
    srt = Path(data["srt"])
    srt.parent.mkdir(parents=True, exist_ok=True)
    srt.write_text(render(current_lines(data), data["names"], data["wanted"])[1], encoding="utf-8-sig")
    if "srt" not in data["wanted"]:
        data["wanted"].append("srt")
    write_json(path, data)


def second_try(model, request):
    """One stretch again: cleaned-up sound and a wider search. Returns (text, lowest word sureness)."""
    import numpy

    start, end = float(request["start"]), float(request["end"])
    begin = max(0.0, start - 1)
    done = subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-ss", f"{begin:.2f}",
         "-t", f"{end + 1 - begin:.2f}", "-i", request["media"], "-map", "0:a:0",
         "-af", "highpass=f=80,afftdn,loudnorm", "-ac", "1", "-ar", "16000", "-f", "f32le", "-"],
        capture_output=True,
        creationflags=subprocess.CREATE_NO_WINDOW,
    )
    if done.returncode:
        raise ValueError(done.stderr.decode("utf-8", "replace")[-400:])
    audio = numpy.frombuffer(done.stdout, numpy.float32)
    segments, _ = model.transcribe(
        audio, beam_size=10, word_timestamps=True, vad_filter=False, condition_on_previous_text=False
    )
    words = [w for seg in segments for w in seg.words or []
             if start - 0.15 <= begin + (w.start + w.end) / 2 <= end + 0.15]
    return "".join(w.word for w in words).strip(), round(min((float(w.probability) for w in words), default=0), 2)


def media_info(video):
    """(has a picture, has sound)"""
    import av

    with av.open(str(video)) as container:
        # Cover art in an audio file also shows up as a video stream.
        picture = any(
            not (s.disposition & av.stream.Disposition.attached_pic) for s in container.streams.video
        )
        return picture, bool(container.streams.audio)


def ffmpeg(folder, *args, report=None):
    """report is (video length in seconds, highest percent) to send progress while it runs."""
    import tempfile

    # Output names are relative to the folder: ffmpeg would read a % in a full path as a number pattern.
    # Errors go to a file so a full pipe cannot stall ffmpeg while its progress is being read.
    with tempfile.TemporaryFile() as errors:
        running = subprocess.Popen(
            ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-progress", "pipe:1", "-nostats",
             *map(str, args)],
            cwd=folder,
            stdout=subprocess.PIPE,
            stderr=errors,
            creationflags=subprocess.CREATE_NO_WINDOW,
        )
        for line in running.stdout:
            key, _, value = line.decode("ascii", "replace").strip().partition("=")
            if report and report[0] and key == "out_time_us" and value.isdigit():
                say("PROGRESS", min(report[1], int(int(value) / 1_000_000 * report[1] / report[0])))
        if running.wait():
            errors.seek(0)
            raise RuntimeError(errors.read().decode("utf-8", "replace")[-400:])


def stamp(ms):
    h, ms = divmod(ms, 3_600_000)
    m, ms = divmod(ms, 60_000)
    s, ms = divmod(ms, 1000)
    return f"{h:02}h{m:02}m{s:02}.{ms:03}s"


def start_time(video):
    import av

    with av.open(str(video)) as container:
        return (container.start_time or 0) / av.time_base


def time_stamp(offset=0):
    """ffmpeg filter: the picture's position in the video, small, bottom right."""
    return (
        r"drawtext=fontfile='C\:/Windows/Fonts/arial.ttf'"
        + rf":text='%{{pts\:hms\:{offset:.6f}}}'"
        + ":fontsize=h/28:fontcolor=white:box=1:boxcolor=black@0.6:boxborderw=4:x=w-tw-10:y=h-th-10"
    )


def length_of(video):
    import av

    with av.open(str(video)) as container:
        return (container.duration or 0) / av.time_base


def capture(video, mode):
    """mode is "ends" or a number of seconds. Returns the folder of pictures."""
    number = 1
    while True:
        tag = "" if number == 1 else f" ({number})"
        folder = output_folder(video) / f"screenshots{tag}"
        if not folder.exists():
            break
        number += 1
    folder.mkdir(parents=True)
    say("PROGRESS", 0)
    video = video.resolve()
    quality = ("-q:v", "2")

    if mode == "ends":
        ffmpeg(
            folder, "-i", video, "-map", "0:V:0", "-vf", f"setpts=PTS-STARTPTS,{time_stamp()}",
            "-frames:v", "1", "-update", "1", *quality, "first.jpg",
        )
        say("PROGRESS", 50)
        # -copyts keeps the video's own clock, so the last picture shows its real position.
        last = ("-map", "0:V:0", "-vf", time_stamp(-start_time(video)), "-update", "1", *quality, "last.jpg")
        ffmpeg(folder, "-copyts", "-sseof", "-3", "-i", video, *last)
        if not (folder / "last.jpg").exists():
            ffmpeg(folder, "-copyts", "-i", video, *last)
    else:
        every = int(mode)
        pick = f"isnan(prev_selected_t)+gt(floor(t/{every}),floor(prev_selected_t/{every}))"
        # Each file is first named by its own time in milliseconds.
        ffmpeg(
            folder, "-i", video, "-map", "0:V:0",
            "-vf", f"setpts=PTS-STARTPTS,select='{pick}',{time_stamp()},settb=1/1000",
            "-fps_mode", "passthrough", "-enc_time_base", "1/1000", "-frame_pts", "1",
            *quality, "ms%d.jpg",
            report=(length_of(video), 99),
        )
        for picture in list(folder.glob("ms*.jpg")):
            picture.rename(folder / f"{stamp(int(picture.stem[2:]))}.jpg")
    if not any(folder.iterdir()):
        raise RuntimeError("No pictures could be captured.")
    return folder


def installed(name):
    """True when the model is already on this computer."""
    from faster_whisper import download_model

    try:
        return (Path(download_model(name, local_files_only=True)) / "model.bin").exists()
    except Exception:
        return False


def ready_model(name=MODEL):
    import ctranslate2

    device = "cuda" if ctranslate2.get_cuda_device_count() else "cpu"
    say("STATUS", "Loading the speech model...")
    try:
        return device, load(device, name)
    except RuntimeError:
        if device != "cuda":
            raise
        traceback.print_exc()
        say("STATUS", "Not enough room on the graphics card, using processor (slower)...")
        return "cpu", load("cpu", name)


def main():
    model = None
    device = None
    loaded = None  # which model a second try is using
    # readline, not iteration: ask_names reads replies from the same stream.
    for raw in iter(sys.stdin.buffer.readline, b""):
        parts = raw.decode("utf-8-sig").strip().split("\t")
        if len(parts) == 2 and parts[0] in ("apply", "rerun", "subtitles"):
            try:
                request = json.loads(parts[1])
                if parts[0] == "apply":
                    say("APPLIED", apply(request))
                elif parts[0] == "subtitles":
                    add_subtitles(request)
                    say("APPLIED")
                else:
                    # "" means nobody has been asked yet, so nothing large is downloaded without a yes.
                    choice = request.get("model", "")
                    name = MODEL if choice == "fast" else CAREFUL_MODEL
                    if not choice and not installed(name):
                        say("ASK")
                        continue
                    if loaded != name:
                        model = None  # free the other one first
                        device, model = ready_model(name)
                        loaded = name
                    say("STATUS", "Listening again...")
                    try:
                        text, sure = second_try(model, request)
                    except RuntimeError:
                        if device != "cuda":
                            raise
                        traceback.print_exc()
                        device, model = "cpu", load("cpu", name)
                        text, sure = second_try(model, request)
                    say("RERUN", json.dumps({"text": text, "sure": sure}))
            except Exception as error:
                traceback.print_exc()
                say("ERROR", f"{type(error).__name__}: {error}")
            continue
        if len(parts) != 4:
            continue
        mode, speakers, wanted, name = parts
        wanted = wanted.split(",")
        video = Path(name)
        try:
            picture, sound = media_info(video)
            captures = None
            global progress_span
            progress_span = (0, 100)
            if mode != "none" and picture:
                say("STATUS", f"Taking screen captures: {video.name}")
                # When transcribing follows, the captures are the first tenth of the bar.
                if sound and "shots" not in wanted:
                    progress_span = (0, 10)
                captures = capture(video, mode)
                if progress_span[1] == 10:
                    say("PROGRESS", 100)
                    progress_span = (10, 100)
            if "shots" in wanted:  # pictures only, asked for from the Resume view
                if captures:
                    say("DONE", captures)
                else:
                    say("ERROR", "This file has no picture to capture.")
                continue
            if not sound:
                if captures:
                    say("DONE", captures)
                else:
                    say("ERROR", "This file has no sound to transcribe.")
                continue
            if model is None:
                device, model = ready_model()
            say("STATUS", f"Transcribing on {'graphics card' if device == 'cuda' else 'processor'}: {video.name}")
            audio = read_audio(video)
            labels = speakers != "off"
            review = "review" in wanted
            words = labels or review
            try:
                segments = transcribe(model, audio, words, labels)
            except RuntimeError:
                if device != "cuda":
                    raise
                traceback.print_exc()
                say("STATUS", f"Graphics card failed, using processor (slower): {video.name}")
                device = "cpu"
                model = load(device)
                segments = transcribe(model, audio, words, labels)

            lines = [(s.start, s.end, s.text.strip(), None) for s in segments]
            txt, srt = output_paths(video)
            # Saved before labelling, so a failure there does not lose the transcript.
            save(txt, srt, lines, {}, wanted)
            names = {}
            if labels and segments:
                say("STATUS", f"Telling the voices apart: {video.name}")
                turns = find_voices(audio, speakers)
                if turns:
                    lines = split_by_voice(segments, turns)
                    save(txt, srt, lines, {}, wanted)
                    if not review:
                        names = ask_names(lines, audio, video)
                        save(txt, srt, lines, names, wanted)
            if review and segments:
                # Names and unclear words are settled after the run, from this file.
                data = review_data(video, txt, srt, wanted, segments, lines)
                save(txt, srt, current_lines(data), {}, wanted)
                say("REVIEW", store_review(data, video))
            say("DONE", txt)
        except Exception as error:
            traceback.print_exc()
            say("ERROR", f"{type(error).__name__}: {error}")


if __name__ == "__main__":
    main()
