#!/bin/bash
# Turns an audiobook (one file, or a folder of tracks) into a matching
# .m4b + .srt pair for the MyBookPlayer iPhone app.
#   bash make_captions.sh "/path/to/book.mp3" ["/path/to/another book folder" ...]
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SUPPORT="$HOME/Library/Application Support/MyPlace"
VENV="$SUPPORT/venv"

if [ "$#" -eq 0 ]; then
  echo "Drag an audiobook file, or a folder of tracks, into this window and press Return:"
  # Plain `read` (no -r) turns the "\ " that Terminal adds back into a space.
  read BOOK
  [ -n "$BOOK" ] || { echo "Nothing chosen."; exit 1; }
  set -- "$BOOK"
fi

if [ ! -f "$VENV/.ready" ]; then
  echo "First-time setup (a few minutes, needs the internet)..."
  mkdir -p "$SUPPORT"
  rm -rf "$VENV" "$SUPPORT/bootstrap"
  /usr/bin/python3 -m venv "$SUPPORT/bootstrap"
  "$SUPPORT/bootstrap/bin/python" -m pip install --quiet --upgrade pip uv
  UV="$SUPPORT/bootstrap/bin/uv"
  "$UV" venv --quiet --python 3.12 "$VENV"
  "$UV" pip install --quiet --python "$VENV/bin/python" mlx-whisper imageio-ffmpeg numpy
  touch "$VENV/.ready"
fi

# caffeinate keeps the Mac from idle-sleeping part way through a long book.
exec caffeinate -i "$VENV/bin/python" "$HERE/make_captions.py" "$@"
