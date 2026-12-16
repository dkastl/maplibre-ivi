#!/usr/bin/env bash
# Runs the example app (example/) with libmaplibre_ivi.so on ivi-homescreen in
# headless sway (CPU rendering) and takes screenshots with grim. For the
# container from spike/wl-server; see docs/texture-plugin.md.
set -euo pipefail

WORK="${WORK:-/work}"
HOMESCREEN="${HOMESCREEN:-$WORK/build-ihs/shell/homescreen}"
case "$(uname -m)" in aarch64|arm64) ARCH=arm64 ;; *) ARCH=x64 ;; esac
BUNDLE="${BUNDLE:-$WORK/ivi-homescreen/bundle/plugin-example-debug-$ARCH}"
LIBRARY="${MAPLIBRE_IVI_LIBRARY:-$WORK/plugin-build/libmaplibre_ivi.so}"
OUT_DIR="${OUT_DIR:-$WORK/out-plugin}"
SECONDS_RUN="${SECONDS_RUN:-60}"
SHOTS="${SHOTS:-20 50}"
# Live view: VNC_PORT=5900 serves the screen over VNC; SECONDS_RUN=0 runs
# until stopped (no screenshots).
# wayvnc has no password: VNC_ADDR is 0.0.0.0 so the container's published
# port works; publish it on the host's loopback only (-p 127.0.0.1:5901:5900).
VNC_PORT="${VNC_PORT:-}"
# Window size; the cluster (MAPLIBRE_IVI_DEMO=drive, route or shuttle) wants
# 1920x720.
WIDTH="${WIDTH:-1280}"
HEIGHT="${HEIGHT:-720}"
[[ $WIDTH =~ ^[0-9]+$ && $HEIGHT =~ ^[0-9]+$ ]] || { echo "WIDTH and HEIGHT must be numbers"; exit 1; }
VNC_ADDR="${VNC_ADDR:-0.0.0.0}"
: "${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
export XDG_RUNTIME_DIR

mkdir -p "$OUT_DIR" "$XDG_RUNTIME_DIR"
if pgrep -x homescreen >/dev/null; then
  echo "homescreen already runs; stop it first (pkill -x homescreen; pkill -x sway)"
  exit 1
fi
# Sockets left by a container or machine restart: sway would not reuse them,
# and the new one could not be told apart.
if ! pgrep -x sway >/dev/null; then
  rm -f "$XDG_RUNTIME_DIR"/wayland-* "$XDG_RUNTIME_DIR"/sway-ipc.* "$XDG_RUNTIME_DIR"/wayvncctl
fi
rm -f "$OUT_DIR"/*.png

SWAY_PID="" SHELL_PID="" VNC_PID=""
cleanup() {
  for pid in "$SHELL_PID" "$VNC_PID" "$SWAY_PID"; do
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  done
}
trap cleanup EXIT INT TERM

# shellcheck disable=SC2012
ls "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | sort > "$OUT_DIR/sockets.before" || true
unset WAYLAND_DISPLAY || true
printf 'default_border none\noutput HEADLESS-1 resolution %sx%s\n' "$WIDTH" "$HEIGHT" > "$OUT_DIR/sway.conf"
WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_LIBINPUT_NO_DEVICES=1 \
  WLR_RENDERER=pixman \
  sway -c "$OUT_DIR/sway.conf" > "$OUT_DIR/sway.log" 2>&1 &
SWAY_PID=$!

DISPLAY_NAME=""
for _ in $(seq 1 60); do
  # shellcheck disable=SC2012
  ls "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | sort > "$OUT_DIR/sockets.after" || true
  DISPLAY_NAME="$(comm -13 "$OUT_DIR/sockets.before" "$OUT_DIR/sockets.after" \
    | grep -v '\.lock$' | head -1 || true)"
  [ -n "$DISPLAY_NAME" ] && break
  sleep 0.5
done
[ -n "$DISPLAY_NAME" ] || { echo "sway did not start; see $OUT_DIR/sway.log"; exit 1; }
DISPLAY_NAME="$(basename "$DISPLAY_NAME")"
echo "sway display: $DISPLAY_NAME"

if [ -n "$VNC_PORT" ]; then
  WAYLAND_DISPLAY="$DISPLAY_NAME" wayvnc "$VNC_ADDR" "$VNC_PORT" > "$OUT_DIR/wayvnc.log" 2>&1 &
  VNC_PID=$!
  echo "VNC on port $VNC_PORT"
fi
TIMEOUT=(timeout -k 5 "$SECONDS_RUN")
if [ "$SECONDS_RUN" = 0 ]; then TIMEOUT=(); SHOTS=""; fi

# A fixed mmap threshold returns freed GL buffers to the system; without it
# glibc keeps them and the shell grows by 150-300 MB an hour (issue #64,
# docs/texture-plugin.md, "Memory").
WAYLAND_DISPLAY="$DISPLAY_NAME" MESA_LOADER_DRIVER_OVERRIDE=llvmpipe \
  MALLOC_MMAP_THRESHOLD_="${MALLOC_MMAP_THRESHOLD_:-131072}" \
  MAPLIBRE_IVI_LIBRARY="$LIBRARY" \
  ${TIMEOUT[@]+"${TIMEOUT[@]}"} "$HOMESCREEN" -b "$BUNDLE" \
    --backend=wayland-egl -w "$WIDTH" --height "$HEIGHT" \
    > "$OUT_DIR/homescreen.log" 2>&1 &
SHELL_PID=$!

start=$SECONDS
for t in $SHOTS; do
  while [ $((SECONDS - start)) -lt "$t" ] && kill -0 "$SHELL_PID" 2>/dev/null; do
    sleep 1
  done
  kill -0 "$SHELL_PID" 2>/dev/null || { echo "shell exited before ${t}s"; break; }
  WAYLAND_DISPLAY="$DISPLAY_NAME" grim "$OUT_DIR/frame-${t}s.png" 2>>"$OUT_DIR/grim.log" \
    && echo "captured frame-${t}s.png"
done
wait "$SHELL_PID" 2>/dev/null || true
echo "logs in $OUT_DIR"
