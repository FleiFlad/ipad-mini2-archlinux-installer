#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/1000
case "$1" in
  up)
    wpctl set-mute @DEFAULT_AUDIO_SINK@ 0
    wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+ ;;
  down)
    wpctl set-mute @DEFAULT_AUDIO_SINK@ 0
    wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- ;;
  mute)
    wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
esac
paplay /usr/share/sounds/freedesktop/stereo/audio-volume-change.oga >/dev/null 2>&1 &
