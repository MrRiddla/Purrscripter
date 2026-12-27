"""Transcribes every video listed in a text file, one full path per line.

Usage: batch.py [list.txt]   (default: video_list.txt beside this script)
The transcription itself is done by worker.py, the same as in the window.
"""
import ctypes
import json
import os
import subprocess
import sys
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_LIST = HERE / "video_list.txt"
INSTRUCTIONS = """# Put the full path of each video on its own line, then save this file
# and use "Run a list..." in Purrscripter. Lines starting with # are ignored.
# In File Explorer: select the videos, right-click, "Copy as path", paste here.
"""


def read_list(path):
    data = path.read_bytes()
    if data.startswith((b"\xff\xfe", b"\xfe\xff")):
        text = data.decode("utf-16")
    else:
        try:
            text = data.decode("utf-8-sig")
        except UnicodeDecodeError:
            text = data.decode("cp1252")
    lines = (line.strip().strip('"').strip() for line in text.splitlines())
    return [line for line in lines if line and not line.startswith("#")]


def existing_transcript(video):
    """The transcript this video already has, or None."""
    folder = video.with_name(f"{video.stem}_transcripts") / "transcripts"
    first = folder / f"{video.stem}.txt"
    if first.exists():
        return first
    for number in range(2, 100):
        again = folder / f"{video.stem} ({number}).txt"
        if again.exists():
            return again
    # Where the first version of the app saved them.
    old = video.with_name(f"{video.name}.transcript.txt")
    return old if old.exists() else None


class Worker:
    def __init__(self, log_name):
        self.log_name = log_name
        self.process = None
        self.reviews = []  # one review file per transcript made

    def start(self):
        self.process = subprocess.Popen(
            [sys.executable, str(HERE / "worker.py")],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            env=dict(os.environ, TRANSCRIBER_LOG=str(self.log_name)),
        )

    def close(self):
        if self.process and self.process.poll() is None:
            self.process.stdin.close()  # the worker exits at end of input
            self.process.wait()

    def transcribe(self, video):
        """(True, transcript path) or (False, reason)."""
        if self.process is None or self.process.poll() is not None:
            self.start()
        # No screen captures or extras. Speakers are labelled, with the number of people guessed;
        # names and unclear words are settled after the whole list is done.
        self.process.stdin.write(f"none\tauto\treview,mark\t{video}\n".encode("utf-8"))
        self.process.stdin.flush()
        for raw in self.process.stdout:
            kind, _, text = raw.decode("utf-8", "replace").rstrip("\r\n").partition("|")
            if kind == "PROGRESS":
                print(f"\r    {text}%", end="", flush=True)
            elif kind == "REVIEW":
                self.reviews.append(text)
            elif kind in ("DONE", "ERROR"):
                print("\r", end="")
                return kind == "DONE", text
        self.process.wait()
        print("\r", end="")
        return False, f"the transcriber crashed (exit code {self.process.returncode})"


def needs_input(review):
    """True when a transcript has speakers to name or unclear words."""
    data = json.loads(Path(review).read_text(encoding="utf-8"))
    return any(
        line["number"] is not None or (data["mark"] and any(w[1] < 0.5 for w in line["words"]))
        for line in data["lines"]
    )


def offer_corrections(reviews, default):
    """Hands the finished run to the window. It opens one itself if no window is waiting."""
    reviews = [r for r in reviews if needs_input(r)]
    if not reviews:
        return
    waiting = os.environ.get("PURRSCRIPTER_REVIEW")
    target = Path(waiting) if waiting else default
    temporary = target.with_suffix(".tmp")
    temporary.write_text(json.dumps(reviews), encoding="ascii")
    temporary.replace(target)
    if not waiting:
        subprocess.Popen(
            ["powershell.exe", "-NoProfile", "-STA", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
             "-File", str(HERE / "Transcriber.ps1"), str(target)],
            creationflags=subprocess.CREATE_NO_WINDOW,
        )
    print("\nThe corrections window has the speaker names and unclear words.")


def scan(listing):
    """Prints what a list holds, for the window's checklist."""
    found = []
    for name in read_list(listing):
        video = Path(name.lstrip("!"))
        item = {"path": str(video), "size": None, "seconds": None, "done": False, "online": False}
        try:
            if video.is_absolute() and video.is_file():
                status = video.stat()
                item["size"] = status.st_size
                item["done"] = existing_transcript(video) is not None
                # Reading an online-only OneDrive file would download it, so its length is left out.
                item["online"] = bool(getattr(status, "st_file_attributes", 0) & 0x400000)
                if not item["online"]:
                    import av

                    with av.open(str(video)) as container:
                        if container.duration:
                            item["seconds"] = container.duration / av.time_base
        except Exception:
            pass  # still listed; the run itself reports what is wrong with it
        found.append(item)
    print(json.dumps(found))


def main():
    if sys.argv[1:2] == ["--scan"]:
        try:
            scan(Path(sys.argv[2]))
        except OSError:
            print("[]")
        return 0
    sys.stdout.reconfigure(errors="replace")
    given = sys.argv[1] if len(sys.argv) > 1 else ""
    listing = Path(given) if given else DEFAULT_LIST

    if not listing.exists() and listing == DEFAULT_LIST:
        listing.write_text(INSTRUCTIONS, encoding="utf-8-sig")
    try:
        videos = read_list(listing)
    except OSError as error:
        print(f"Cannot read the list: {error}")
        return 1
    if not videos:
        print(f"No videos are listed in {listing}")
        if listing == DEFAULT_LIST:
            os.startfile(listing)
        return 1

    logs = HERE / "batch_logs"
    logs.mkdir(exist_ok=True)
    stamp = datetime.now().strftime("%Y-%m-%d_%H%M%S")
    log_path = logs / f"batch_{stamp}.log"
    worker = Worker(logs / f"batch_{stamp}_errors.txt")
    counts = {"DONE": 0, "SKIPPED": 0, "FAILED": 0}
    made = {}  # transcript made in this run -> the video it came from

    # Keep Windows from sleeping while the batch runs (ends with this program).
    ctypes.windll.kernel32.SetThreadExecutionState(0x80000001)

    with open(log_path, "w", encoding="utf-8-sig", buffering=1) as log:

        def note(line):
            log.write(line + "\n")
            print(line)

        note(f"Batch started {datetime.now():%Y-%m-%d %H:%M:%S}. List: {listing.resolve()}")
        for number, name in enumerate(videos, 1):
            # "!" marks a file picked to be transcribed again.
            again = name.startswith("!")
            video = Path(name.lstrip("!"))
            print(f"[{number}/{len(videos)}] {video.name}")
            try:
                if not video.is_absolute():
                    result, detail = "FAILED", "not a full path"
                elif not video.is_file():
                    result, detail = "FAILED", "file not found"
                else:
                    found = existing_transcript(video)
                    # talk.mp4 and talk.wav share a folder: one made just now is not the other's.
                    source = made.get(str(found).lower())
                    if found and not again and (source is None or source == str(video).lower()):
                        result, detail = "SKIPPED", f"already has a transcript: {found}"
                    else:
                        ok, detail = worker.transcribe(video)
                        result = "DONE" if ok else "FAILED"
                        if ok:
                            made[detail.lower()] = str(video).lower()
                        else:
                            # The worker saves the words before it labels the voices.
                            saved = existing_transcript(video)
                            if saved and not found:
                                detail += f" (saved without speaker labels: {saved}; delete it to retry)"
            except Exception as error:
                result, detail = "FAILED", f"{type(error).__name__}: {error}"
            counts[result] += 1
            note(f"{result:<8}{video}  |  {detail}")
        worker.close()
        note(
            f"Finished {datetime.now():%Y-%m-%d %H:%M:%S}. "
            f"{counts['DONE']} done, {counts['SKIPPED']} skipped, {counts['FAILED']} failed."
        )
    print(f"\nLog: {log_path}")
    try:
        offer_corrections(worker.reviews, logs / f"batch_{stamp}_review.json")
    except Exception as error:
        print(f"Could not open the corrections window: {error}")
    return 1 if counts["FAILED"] else 0


if __name__ == "__main__":
    sys.exit(main())
