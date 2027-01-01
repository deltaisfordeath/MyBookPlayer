"""Audiobook in, matching .m4b + .srt out. Run it through make_captions.sh."""
import argparse
import json
import re
import shutil
import subprocess
import sys
import textwrap
import time
from pathlib import Path

import numpy as np

MODELS = {
    "best": "mlx-community/whisper-large-v3-turbo",
    "fast": "mlx-community/whisper-small.en-mlx",
}
AUDIO_TYPES = {".mp3", ".m4b", ".m4a", ".aac", ".wav", ".flac", ".ogg", ".opus", ".aiff", ".wma"}
COPY_AS_IS = {".m4b", ".m4a"}      # already has accurate timestamps, so no re-encoding
SPEECH_RATE = 16_000               # what Whisper expects
ENCODE_RATE = 44_100
CHUNK_SECONDS = 10 * 60            # keeps memory use flat however long the book is
CUT_WINDOW_SECONDS = 30            # look this far back for a pause to cut at
MAX_CAPTION_CHARS = 110


class BookError(Exception):
    pass


APP_MODE = False    # set by --json, when the Mac app is running this


def tell(event, text, same_line=False, **data):
    """Progress for a person in Terminal, or as one JSON object per line for the Mac app."""
    if APP_MODE:
        print(json.dumps({"event": event, "text": text.strip(), **data}), flush=True)
    elif same_line:
        print(f"\r  {text}    ", end="", flush=True)
    else:
        print(f"  {text}", flush=True)


def end_line():
    if not APP_MODE:
        print()


def ffmpeg_path():
    import imageio_ffmpeg
    return imageio_ffmpeg.get_ffmpeg_exe()


# ---------- finding the tracks ----------

def natural_key(path):
    return [int(p) if p.isdigit() else p.lower() for p in re.split(r"(\d+)", str(path))]


def find_tracks(source):
    if source.is_file():
        if source.suffix.lower() in {".aax", ".aa", ".aaxc"}:
            raise BookError("This is a copy-protected Audible file, which can't be processed.")
        if source.suffix.lower() not in AUDIO_TYPES:
            raise BookError(f"'{source.name}' isn't an audio file type I know.")
        return [source]
    if source.is_dir():
        tracks = [p for p in source.rglob("*")
                  if p.is_file() and p.suffix.lower() in AUDIO_TYPES and not p.name.startswith(".")]
        if not tracks:
            raise BookError(f"No audio files found in '{source.name}'.")
        return sorted(tracks, key=lambda p: natural_key(p.relative_to(source)))
    raise BookError(f"Can't find '{source}'.")


def signature(tracks):
    return [[str(p), p.stat().st_size, int(p.stat().st_mtime)] for p in tracks]


# ---------- audio ----------

def probe_seconds(ffmpeg, path):
    info = subprocess.run([ffmpeg, "-hide_banner", "-i", str(path)],
                          stdin=subprocess.DEVNULL, capture_output=True).stderr.decode("utf-8", "replace")
    match = re.search(r"Duration: (\d+):(\d+):([\d.]+)", info)
    if not match:
        return 0.0
    return int(match[1]) * 3600 + int(match[2]) * 60 + float(match[3])


def read_tags(ffmpeg, path):
    out = subprocess.run([ffmpeg, "-v", "error", "-i", str(path), "-f", "ffmetadata", "-"],
                         stdin=subprocess.DEVNULL, capture_output=True).stdout.decode("utf-8", "replace")
    tags = {}
    for line in out.splitlines():
        if line.startswith("["):
            break
        key, eq, value = line.partition("=")
        if eq and not line.startswith(";"):
            tags[key.lower()] = re.sub(r"\\(.)", r"\1", value)
    return tags


def decoder(ffmpeg, path, rate):
    return subprocess.Popen(
        [ffmpeg, "-v", "error", "-i", str(path), "-map", "0:a:0",
         "-f", "s16le", "-ac", "1", "-ar", str(rate), "-"],
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)


def escape_meta(text):
    return re.sub(r"([=;#\\\n])", r"\\\1", text)


def build_audio(ffmpeg, tracks, title, work, dest):
    """Writes one .m4b holding every track, with a chapter per track."""
    partial = dest.with_name(dest.name + ".partial")
    if len(tracks) == 1 and tracks[0].suffix.lower() in COPY_AS_IS:
        tell("stage", "Copying audio...")
        shutil.copyfile(tracks[0], partial)
        partial.replace(dest)
        return

    raw = work / "joined.m4a"
    encoder = subprocess.Popen(
        [ffmpeg, "-v", "error", "-y", "-f", "s16le", "-ac", "1", "-ar", str(ENCODE_RATE), "-i", "-",
         "-c:a", "aac", "-b:a", "80k", "-f", "ipod", str(raw)],
        stdin=subprocess.PIPE)
    chapters, samples = [], 0
    try:
        for number, track in enumerate(tracks, 1):
            tell("stage", f"Preparing audio: track {number} of {len(tracks)}", same_line=True)
            start, source = samples, decoder(ffmpeg, track, ENCODE_RATE)
            while block := source.stdout.read(1 << 20):
                encoder.stdin.write(block)
                samples += len(block) // 2
            if source.wait() != 0 or samples == start:
                raise BookError(f"Couldn't read the audio in '{track.name}'. It may be damaged or copy-protected.")
            chapters.append((start, samples, track))
        encoder.stdin.close()
        if encoder.wait() != 0:
            raise BookError("Couldn't write the combined audio file. Is the disk full?")
    finally:
        if encoder.poll() is None:
            encoder.kill()
    end_line()

    command = [ffmpeg, "-v", "error", "-y", "-i", str(raw)]
    if len(tracks) == 1:
        command += ["-i", str(tracks[0]), "-map_metadata", "1", "-map_chapters", "1"]
    else:
        first = read_tags(ffmpeg, tracks[0])
        lines = [";FFMETADATA1", f"title={escape_meta(title)}", f"album={escape_meta(title)}"]
        if first.get("artist"):
            lines.append(f"artist={escape_meta(first['artist'])}")
        for start, end, track in chapters:
            name = read_tags(ffmpeg, track).get("title") or track.stem
            lines += ["[CHAPTER]", f"TIMEBASE=1/{ENCODE_RATE}", f"START={start}", f"END={end}",
                      f"title={escape_meta(name)}"]
        meta = work / "chapters.txt"
        meta.write_text("\n".join(lines) + "\n", encoding="utf-8")
        command += ["-f", "ffmetadata", "-i", str(meta), "-map_metadata", "1", "-map_chapters", "1"]
    command += ["-map", "0:a", "-c", "copy", "-movflags", "+faststart", "-f", "ipod", str(partial)]
    if subprocess.run(command, stdin=subprocess.DEVNULL).returncode != 0:
        raise BookError("Couldn't write the finished audio file.")
    partial.replace(dest)
    raw.unlink()


# ---------- captions ----------

def quiet_cut(samples):
    """Index of the quietest half second near the end, so words aren't cut in two."""
    window = SPEECH_RATE // 2
    tail_start = max(0, len(samples) - CUT_WINDOW_SECONDS * SPEECH_RATE)
    tail = samples[tail_start:].astype(np.float64) ** 2
    if len(tail) <= window:
        return len(samples)
    total = np.concatenate([[0.0], np.cumsum(tail)])
    energy = total[window:] - total[:-window]
    return tail_start + int(np.argmin(energy)) + window // 2


def split_caption(start, end, text):
    """Long captions become several short ones, timed by their share of the letters."""
    if len(text) <= MAX_CAPTION_CHARS:
        return [[start, end, text]]
    parts = textwrap.wrap(text, MAX_CAPTION_CHARS, break_on_hyphens=False)
    letters, out, at = sum(map(len, parts)), [], start
    for part in parts:
        stop = at + (end - start) * len(part) / letters
        out.append([at, stop, part])
        at = stop
    return out


def whisper(samples, model, language):
    import mlx_whisper
    result = mlx_whisper.transcribe(
        samples.astype(np.float32) / 32768.0,
        path_or_hf_repo=model,
        language=language,
        condition_on_previous_text=False,   # stops one mistake repeating for pages
        verbose=None,
    )
    return [(s["start"], s["end"], s["text"]) for s in result["segments"]]


def clock(seconds):
    seconds = int(seconds)
    return f"{seconds // 3600}:{seconds // 60 % 60:02d}:{seconds % 60:02d}"


def save_json(path, data):
    temp = path.with_name(path.name + ".tmp")
    temp.write_text(json.dumps(data), encoding="utf-8")
    temp.replace(path)


def make_captions(ffmpeg, audio, state, state_file, model, language, transcribe=whisper):
    total = probe_seconds(ffmpeg, audio)
    done = state["samples_done"]            # lets an interrupted book pick up where it stopped
    captions = state["captions"]
    if done:
        tell("stage", f"Picking up at {clock(done / SPEECH_RATE)}")
    tell("captions", "Making captions...", done=done / SPEECH_RATE, total=total)
    began, first = time.time(), done

    source = decoder(ffmpeg, audio, SPEECH_RATE)
    skip = done * 2
    while skip:
        block = source.stdout.read(min(skip, 1 << 20))
        if not block:
            break
        skip -= len(block)

    buffer, finished = b"", False
    try:
        while True:
            want = CHUNK_SECONDS * SPEECH_RATE * 2
            while len(buffer) < want and not finished:
                block = source.stdout.read(want - len(buffer))
                finished = not block
                buffer += block
            samples = np.frombuffer(buffer[:len(buffer) // 2 * 2], dtype="<i2")
            if len(samples) == 0:
                break
            cut = len(samples) if finished else quiet_cut(samples)
            offset, limit = done / SPEECH_RATE, cut / SPEECH_RATE
            for start, end, text in transcribe(samples[:cut], model, language):
                text = " ".join(text.split())
                start, end = max(0.0, float(start)), min(float(end), limit)
                if text and end > start:
                    captions += split_caption(round(offset + start, 3), round(offset + end, 3), text)
            done += cut
            buffer = buffer[cut * 2:]
            state["samples_done"] = done
            save_json(state_file, state)

            position = done / SPEECH_RATE
            speed = (done - first) / SPEECH_RATE / max(time.time() - began, 0.001)
            left = max(0.0, total - position) / speed
            tell("captions", f"{clock(position)} of {clock(total)}  ({speed:.0f}x real time, "
                 f"about {clock(left)} left)", same_line=True, done=position, total=total, left=left)
            if finished and not buffer:
                break
    finally:
        source.stdout.close()
        source.wait()
    end_line()
    if done == 0:
        raise BookError("No audio could be read from this file. It may be copy-protected.")
    if not captions:
        raise BookError("No speech was found in this recording.")


def srt_time(seconds):
    ms = round(seconds * 1000)
    return f"{ms // 3_600_000:02d}:{ms // 60_000 % 60:02d}:{ms // 1000 % 60:02d},{ms % 1000:03d}"


def write_srt(captions, path):
    blocks = [f"{i}\n{srt_time(start)} --> {srt_time(end)}\n{text}\n"
              for i, (start, end, text) in enumerate(captions, 1)]
    temp = path.with_name(path.name + ".partial")
    temp.write_text("\n".join(blocks), encoding="utf-8")
    temp.replace(path)


# ---------- putting it together ----------

def clean_name(name):
    return re.sub(r'[/:\\?*"<>|]+', "-", name).strip(" .") or "Audiobook"


def claim_name(out, base, sig):
    """The same book keeps its name; a different book with the same name gets a number."""
    number = 1
    while True:
        name = base if number == 1 else f"{base} ({number})"
        state_file = out / ".work" / name / "state.json"
        if state_file.exists():
            if json.loads(state_file.read_text(encoding="utf-8"))["source"] == sig:
                return name, state_file
        elif not (out / f"{name}.m4b").exists():
            return name, state_file
        number += 1


def process(source, out, model, language, redo=False, transcribe=whisper, tracks=None, name=None):
    """`tracks` joins several loose files into one book; otherwise they're found from `source`."""
    ffmpeg = ffmpeg_path()
    tracks = tracks or find_tracks(source)
    sig = signature(tracks)
    base = clean_name(name or (source.name if source.is_dir() else source.stem))
    name, state_file = claim_name(out, base, sig)
    audio, srt = out / f"{name}.m4b", out / f"{name}.srt"
    if not APP_MODE:
        print(f"\n{name}")
    state_file.parent.mkdir(parents=True, exist_ok=True)

    fresh = {"source": sig, "model": model, "samples_done": 0, "captions": [], "complete": False}
    state = json.loads(state_file.read_text(encoding="utf-8")) if state_file.exists() else fresh
    if redo or state["model"] != model:
        state = fresh
    if state["complete"] and audio.exists() and srt.exists():
        tell("done", "Already done. Add --redo to make it again.", audio=str(audio), captions=str(srt))
        return audio, srt
    if not audio.exists():
        state = fresh
        build_audio(ffmpeg, tracks, base, state_file.parent, audio)
    save_json(state_file, state)
    if not state["complete"]:
        make_captions(ffmpeg, audio, state, state_file, model, language, transcribe)
    write_srt(state["captions"], srt)
    state["complete"] = True
    save_json(state_file, state)
    tell("done", f"Done: {len(state['captions']):,} captions", audio=str(audio), captions=str(srt))
    return audio, srt


def main():
    parser = argparse.ArgumentParser(description="Make captions for audiobooks.")
    parser.add_argument("books", nargs="+", type=Path, help="audio files, or folders of tracks")
    parser.add_argument("--fast", action="store_true", help="smaller, quicker, less accurate model (English only)")
    parser.add_argument("--language", default="en", help="language code, such as en, es or fr (default: en)")
    parser.add_argument("--out", type=Path, default=Path.home() / "My Place Books")
    parser.add_argument("--redo", action="store_true", help="start the captions again from scratch")
    parser.add_argument("--join", metavar="NAME", help="treat all the files given as one book with this name")
    parser.add_argument("--json", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    global APP_MODE
    APP_MODE = args.json
    if args.fast and args.language != "en":
        parser.error("--fast only works for English")
    out = args.out.expanduser()
    out.mkdir(parents=True, exist_ok=True)

    books = [book.expanduser().resolve() for book in args.books]
    jobs = [(book, None, None) for book in books]
    failed = 0
    try:
        if args.join:
            tracks = sorted((track for book in books for track in find_tracks(book)), key=natural_key)
            jobs = [(books[0], tracks, args.join)]
        for source, tracks, name in jobs:
            try:
                process(source, out, MODELS["fast" if args.fast else "best"],
                        args.language, args.redo, tracks=tracks, name=name)
            except BookError as error:
                failed += 1
                end_line()
                tell("error", str(error) if APP_MODE else f"Problem: {error}")
    except BookError as error:      # from sorting out the tracks to join
        tell("error", str(error) if APP_MODE else f"Problem: {error}")
        sys.exit(1)
    except KeyboardInterrupt:
        print("\n\nStopped. Run the same command again to carry on from here.")
        sys.exit(130)
    if failed < len(jobs) and not APP_MODE:
        print(f"\nYour files are in: {out}")
        if sys.platform == "darwin":
            subprocess.run(["open", str(out)])
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
