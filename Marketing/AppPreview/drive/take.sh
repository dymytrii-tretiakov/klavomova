#!/bin/zsh
# Records one take: screen video with wall-clock timestamps plus the driver's event log.
#
# Usage (from Marketing/AppPreview):
#   drive/take.sh prepare <en|uk> [--season 2027-01-01]  launch the demo LayoutFlip and TextEdit
#   drive/take.sh scene <1-7|all> <en|uk>                 record the scene(s) into assets/takes/
#   drive/take.sh restore                                 quit the demo LayoutFlip
#
# The app that runs this script needs Accessibility (driver) and Screen Recording (ffmpeg).
set -euo pipefail
cd "${0:A:h}/.."

APP="${LAYOUTFLIP_APP:-$(ls -d ~/Library/Developer/Xcode/DerivedData/LayoutFlip-*/Build/Products/Debug/LayoutFlip.app 2>/dev/null | head -1)}"
BIN=assets/bin/drive
mkdir -p assets/bin assets/takes
if [[ ! -x $BIN || drive/Driver.swift -nt $BIN ]]; then
  swiftc -O -o $BIN drive/Driver.swift
fi

case "${1:-}" in
  prepare)
    [[ -d $APP ]] || { echo "Debug build not found; build the LayoutFlip scheme first or set LAYOUTFLIP_APP" >&2; exit 1; }
    $BIN prepare --lang "${2:?lang}" --app "$APP" "${@:3}"
    ;;
  restore)
    $BIN restore
    ;;
  scene)
    scene="${2:?scene}" lang="${3:?lang}"
    name="$(date +%Y%m%d-%H%M%S)-$lang-scene$scene"
    # The first "Capture screen" device is the main display.
    screen=$(ffmpeg -hide_banner -f avfoundation -list_devices true -i "" 2>&1 | sed -nE 's/.*\[([0-9]+)\] Capture screen 0.*/\1/p' | head -1)
    [[ -n $screen ]] || { echo "no screen capture device; grant Screen Recording" >&2; exit 1; }
    ffmpeg -hide_banner -loglevel error -y -f avfoundation -capture_cursor 1 -framerate 60 \
      -use_wallclock_as_timestamps 1 -i "$screen:none" -copyts \
      -c:v h264_videotoolbox -b:v 60M -realtime 1 "assets/takes/$name.mkv" &
    rec=$!
    sleep 2
    $BIN scene "$scene" --lang "$lang" --log "assets/takes/$name.events.jsonl"
    sleep 1
    kill -INT $rec; wait $rec || true
    start=$(ffprobe -v error -show_entries format=start_time -of csv=p=0 "assets/takes/$name.mkv")
    printf '{"video":"%s.mkv","events":"%s.events.jsonl","video_start_epoch":%s,"lang":"%s","scene":"%s"}\n' \
      "$name" "$name" "$start" "$lang" "$scene" > "assets/takes/$name.json"
    echo "take: assets/takes/$name.mkv (video starts at epoch $start)"
    ;;
  *)
    sed -n '2,10p' "$0"; exit 1
    ;;
esac
