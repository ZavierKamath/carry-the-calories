#!/usr/bin/env bash
# Record the native app with a synthetic meal and a separate Postgres session.
set -eu
cd "$(dirname "$0")"
p=${PYMOBILE:-$HOME/pymobile3-venv/bin/pymobiledevice3}
bundle=$($p apps list | python -c 'import json,sys;print(next(k for k in json.load(sys.stdin) if k.endswith(".com.zavierkamath.CarryCalories")))')
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ ${1:-} != --export ]]; then
    "$p" developer dvt launch --userspace "$bundle --showcase"
    sleep 5
fi
for i in {1..60}; do
    if "$p" apps pull "$bundle" Documents/capture.txt "$work/status" >/dev/null 2>&1; then
        status=$(<"$work/status")
        case "$status" in
            Complete*) break;;
            Failed*) echo "$status" >&2; exit 1;;
        esac
    fi
    sleep 2
done
[[ ${status:-} == Complete* ]] || { echo 'No completed recording. Is the phone unlocked?' >&2; exit 1; }
read -r _ offset duration <<<"$status"
"$p" apps pull "$bundle" Documents/Carry.mp4 "$work/window.mp4"
mkdir -p "$HOME/Videos"
video="$HOME/Videos/Carry-$(date +%Y%m%d-%H%M%S).mp4"
ffmpeg -loglevel error -i "$work/window.mp4" -itsoffset "$offset" -i Sample.m4a -map 0:v -map 1:a -c copy -movflags +faststart "$video"
echo "$video"
"$p" developer dvt launch --userspace "$bundle"
