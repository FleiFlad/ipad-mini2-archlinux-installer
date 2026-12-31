#!/bin/sh
# Stop the fullscreen camera viewer if it is running.
PIDFILE=/tmp/ipad-camera.pid
if [ -f "$PIDFILE" ]; then
    pid=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 15 ]; do
            sleep 0.1
            i=$((i + 1))
        done
        kill -9 "$pid" 2>/dev/null
    fi
fi
rm -f "$PIDFILE" /tmp/ipad-camera.cam
exit 0
