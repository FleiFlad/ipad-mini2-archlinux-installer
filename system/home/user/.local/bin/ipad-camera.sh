#!/bin/sh
# Simple fullscreen camera viewer for iPad mini 2 (rear/front switch on relaunch).
# Usage: ipad-camera.sh [rear|front]
export DISPLAY="${DISPLAY:-:0}"
export XAUTHORITY="${XAUTHORITY:-/home/user/.Xauthority}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/1000}"

PIDFILE=/tmp/ipad-camera.pid
CAMFILE=/tmp/ipad-camera.cam
LOG=/tmp/ipad-camera.log

if [ -f "$PIDFILE" ]; then
    oldpid=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$oldpid" ] && kill -0 "$oldpid" 2>/dev/null; then
        oldcam=$(cat "$CAMFILE" 2>/dev/null || echo rear)
        if [ "$oldcam" = rear ]; then newcam=front; else newcam=rear; fi
        kill "$oldpid" 2>/dev/null
        i=0
        while kill -0 "$oldpid" 2>/dev/null && [ "$i" -lt 20 ]; do
            sleep 0.1
            i=$((i + 1))
        done
        kill -9 "$oldpid" 2>/dev/null
        cam="${1:-$newcam}"
    else
        cam="${1:-rear}"
    fi
else
    cam="${1:-rear}"
fi

case "$cam" in
    front) dev=/dev/video1; title="Front camera" ;;
    *)     cam=rear; dev=/dev/video0; title="Rear camera" ;;
esac

[ -e "$dev" ] || { echo "Camera device $dev not found" > "$LOG"; exit 1; }

echo "$$" > "$PIDFILE"
echo "$cam" > "$CAMFILE"
trap 'rm -f "$PIDFILE" "$CAMFILE"' EXIT INT TERM

exec mpv --no-config --fs --vo=x11 --really-quiet \
    --input-conf=/home/user/.local/share/ipad-camera/input.conf \
    --demuxer-lavf-format=video4linux2 \
    --demuxer-lavf-o=input_format=nv12,video_size=1280x720,framerate=30 \
    --force-media-title="$title" --osd-playing-msg="$title" \
    --title="$title" --no-resume-playback \
    "av://v4l2:$dev" > "$LOG" 2>&1
