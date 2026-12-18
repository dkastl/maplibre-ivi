#!/usr/bin/env bash
# Runs the two-screen demo in headless sway (CPU rendering): the cluster on
# one output and an app for the centre display on a second output below
# it, each in its own ivi-homescreen process. Both read the vehicle signals
# from the same KUKSA databroker, so the centre app can hand a route to the
# cluster (docs/multi-screen.md). For the container from
# spike/wl-server; see docs/texture-plugin.md.
#
#   tools/run-two-screens.sh
#
# The databroker with the overlay and the feeder run first; see
# docs/simulated-drive.md, "Running it".
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -euo pipefail

WORK="${WORK:-/work}"
HOMESCREEN="${HOMESCREEN:-$WORK/build-ihs/shell/homescreen}"
case "$(uname -m)" in aarch64|arm64) ARCH=arm64 ;; *) ARCH=x64 ;; esac
BUNDLE="${BUNDLE:-$WORK/ivi-homescreen/bundle/plugin-example-debug-$ARCH}"
# The centre app: another ivi-homescreen bundle, or the example's normal
# demo when not set.
CENTRE_BUNDLE="${CENTRE_BUNDLE:-$BUNDLE}"
# Flutter's device pixel ratio on the centre display; empty for the shell's
# default (1.0).
CENTRE_PIXEL_RATIO="${CENTRE_PIXEL_RATIO:-}"
MODE="${MODE:-shuttle}"
# The outputs' sizes in pixels, WIDTHxHEIGHT. The cluster is laid out for
# 1920x720 and scales to other sizes; keep its 8:3 shape (1440x540,
# 1280x480) so nothing is stretched.
CLUSTER_SIZE="${CLUSTER_SIZE:-1920x720}"
CENTRE_SIZE="${CENTRE_SIZE:-1920x1080}"
LIBRARY="${MAPLIBRE_IVI_LIBRARY:-$WORK/plugin-build/libmaplibre_ivi.so}"
KUKSA="${KUKSA_ADDRESS:-127.0.0.1:55555}"
OUT_DIR="${OUT_DIR:-$WORK/out-two}"
# 0 runs until stopped; otherwise screenshots of both screens at SHOTS
# seconds, then the demo stops.
SECONDS_RUN="${SECONDS_RUN:-0}"
SHOTS="${SHOTS:-30 60}"
# VNC: the centre display on VNC_PORT, the cluster on CLUSTER_VNC_PORT; each
# takes the input for its own screen. No password: publish the ports on the
# host's loopback only (-p 127.0.0.1:5901:5900 -p 127.0.0.1:5902:5901).
VNC_PORT="${VNC_PORT:-}"
CLUSTER_VNC_PORT="${CLUSTER_VNC_PORT:-}"
VNC_ADDR="${VNC_ADDR:-0.0.0.0}"
: "${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
export XDG_RUNTIME_DIR

case "$MODE" in drive|route|shuttle) ;; *) echo "MODE must be drive, route or shuttle"; exit 1 ;; esac
[[ $SECONDS_RUN =~ ^[0-9]+$ ]] || { echo "SECONDS_RUN must be a number"; exit 1; }
[[ $SHOTS =~ ^[0-9\ ]*$ ]] || { echo "SHOTS must be numbers"; exit 1; }
for size in "$CLUSTER_SIZE" "$CENTRE_SIZE"; do
  [[ $size =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]] || { echo "screen sizes are WIDTHxHEIGHT, not $size"; exit 1; }
done
for port in "$VNC_PORT" "$CLUSTER_VNC_PORT"; do
  [[ -z $port || $port =~ ^[0-9]+$ ]] || { echo "VNC ports must be numbers, not $port"; exit 1; }
done
if [ -n "$VNC_PORT" ] && [ "$VNC_PORT" = "$CLUSTER_VNC_PORT" ]; then
  echo "VNC_PORT and CLUSTER_VNC_PORT must differ"; exit 1
fi
CLUSTER_W="${CLUSTER_SIZE%x*}" CLUSTER_H="${CLUSTER_SIZE#*x}"
CENTRE_W="${CENTRE_SIZE%x*}" CENTRE_H="${CENTRE_SIZE#*x}"
for b in "$BUNDLE" "$CENTRE_BUNDLE"; do
  [ -d "$b/data/flutter_assets" ] || { echo "no bundle at $b"; exit 1; }
done
mkdir -p "$OUT_DIR" "$XDG_RUNTIME_DIR"
if pgrep -x homescreen >/dev/null; then
  echo "homescreen already runs; stop it first (pkill -x homescreen; pkill -x sway)"
  exit 1
fi
# Sockets left by a container or machine restart: sway would not reuse them,
# and the new one could not be told apart.
if ! pgrep -x sway >/dev/null; then
  rm -f "$XDG_RUNTIME_DIR"/wayland-* "$XDG_RUNTIME_DIR"/sway-ipc.* "$XDG_RUNTIME_DIR"/wayvncctl*
fi
rm -f "$OUT_DIR"/*.png

SWAY_PID="" CLUSTER_PID="" CENTRE_PID="" VNC_PID="" CLUSTER_VNC_PID=""
cleanup() {
  for pid in "$CENTRE_PID" "$CLUSTER_PID" "$VNC_PID" "$CLUSTER_VNC_PID" "$SWAY_PID"; do
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  done
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# The cluster above the centre display, as one picture in screenshots. Each
# app goes full screen on its own output, found by its app id.
cat > "$OUT_DIR/sway.conf" <<EOF
default_border none
output HEADLESS-1 resolution $CLUSTER_SIZE position 0 0
output HEADLESS-2 resolution $CENTRE_SIZE position 0 $CLUSTER_H
workspace 1 output HEADLESS-1
workspace 2 output HEADLESS-2
assign [app_id="maplibre-ivi-cluster"] workspace 1
assign [app_id="maplibre-ivi-centre"] workspace 2
for_window [app_id=".*"] fullscreen enable
EOF

# shellcheck disable=SC2012
ls "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | sort > "$OUT_DIR/sockets.before" || true
unset WAYLAND_DISPLAY || true
WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=2 WLR_LIBINPUT_NO_DEVICES=1 \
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
export WAYLAND_DISPLAY="$DISPLAY_NAME"
echo "sway display: $DISPLAY_NAME"

# Each wayvnc needs its own control socket.
if [ -n "$VNC_PORT" ]; then
  wayvnc -S "$XDG_RUNTIME_DIR/wayvncctl" -o HEADLESS-2 "$VNC_ADDR" "$VNC_PORT" \
    > "$OUT_DIR/wayvnc.log" 2>&1 &
  VNC_PID=$!
  echo "VNC on port $VNC_PORT (centre display)"
fi
if [ -n "$CLUSTER_VNC_PORT" ]; then
  wayvnc -S "$XDG_RUNTIME_DIR/wayvncctl-cluster" -o HEADLESS-1 "$VNC_ADDR" "$CLUSTER_VNC_PORT" \
    > "$OUT_DIR/wayvnc-cluster.log" 2>&1 &
  CLUSTER_VNC_PID=$!
  echo "VNC on port $CLUSTER_VNC_PORT (cluster)"
fi

# A fixed mmap threshold returns freed GL buffers to the system (issue #64,
# docs/texture-plugin.md, "Memory").
SHELL_ENV=(env MESA_LOADER_DRIVER_OVERRIDE=llvmpipe
  MALLOC_MMAP_THRESHOLD_="${MALLOC_MMAP_THRESHOLD_:-131072}"
  MAPLIBRE_IVI_LIBRARY="$LIBRARY" KUKSA_ADDRESS="$KUKSA")

"${SHELL_ENV[@]}" "$HOMESCREEN" -b "$BUNDLE" --backend=wayland-egl \
  --app-id maplibre-ivi-cluster -w "$CLUSTER_W" --height "$CLUSTER_H" --dart-arg="--mode=$MODE" \
  > "$OUT_DIR/cluster.log" 2>&1 &
CLUSTER_PID=$!
# One shell at a time: two first frames at once on the CPU make both slow.
sleep 3

CENTRE_ARGS=(--app-id maplibre-ivi-centre -w "$CENTRE_W" --height "$CENTRE_H")
[ -n "$CENTRE_PIXEL_RATIO" ] && CENTRE_ARGS+=(-p "$CENTRE_PIXEL_RATIO")
"${SHELL_ENV[@]}" "$HOMESCREEN" -b "$CENTRE_BUNDLE" --backend=wayland-egl \
  "${CENTRE_ARGS[@]}" > "$OUT_DIR/centre.log" 2>&1 &
CENTRE_PID=$!
echo "cluster ($MODE) and centre display started; logs in $OUT_DIR"

# Stops when one shell exits; cleanup stops the other.
running() {
  kill -0 "$CLUSTER_PID" 2>/dev/null || { echo "the cluster exited; see $OUT_DIR/cluster.log"; return 1; }
  kill -0 "$CENTRE_PID" 2>/dev/null || { echo "the centre app exited; see $OUT_DIR/centre.log"; return 1; }
}
if [ "$SECONDS_RUN" = 0 ]; then
  wait -n "$CENTRE_PID" "$CLUSTER_PID" 2>/dev/null || true
  running || exit 1
  exit 0
fi
start=$SECONDS
for t in $SHOTS; do
  [ "$t" -le "$SECONDS_RUN" ] || break
  while [ $((SECONDS - start)) -lt "$t" ]; do running || exit 1; sleep 1; done
  grim "$OUT_DIR/screens-${t}s.png" 2>>"$OUT_DIR/grim.log" && echo "captured screens-${t}s.png"
done
while [ $((SECONDS - start)) -lt "$SECONDS_RUN" ]; do running || exit 1; sleep 1; done
echo "logs in $OUT_DIR"
