#!/usr/bin/env bash
# Runs the spike inside the container: headless sway (CPU rendering), then
# ivi-homescreen with the ihs_wl_server example app, which launches the
# MapLibre Native GLFW app as a Wayland client and shows it in a Flutter view.
# Takes screenshots with grim into $OUT_DIR.
#
# Based on ivi-homescreen's test/wayland_headless_smoke.sh.
set -euo pipefail

WORK="${WORK:-/work}"
HOMESCREEN="${HOMESCREEN:-$WORK/build-ihs/shell/homescreen}"
BUNDLE="${BUNDLE:-$WORK/ivi-homescreen/bundle/example-debug-arm64}"
OUT_DIR="${OUT_DIR:-$WORK/out}"
SECONDS_RUN="${SECONDS_RUN:-90}"
SHOTS="${SHOTS:-30 60 85}"   # seconds after start

mkdir -p "$OUT_DIR" "$XDG_RUNTIME_DIR"
rm -f "$OUT_DIR"/*.png "$XDG_RUNTIME_DIR"/wayland-ihs-*

# The map client. GLFW ignores XDG_ACTIVATION_TOKEN, so the example's LAUNCH
# (which binds by token) never shows it. Instead we start it ourselves on the
# server's socket, and the view (no APP_ID) shows the first toplevel to map.
cat > "$OUT_DIR/map.sh" <<EOF
#!/bin/sh
exec "$WORK/maplibre-native/build-linux-opengl/platform/glfw/mbgl-glfw" \\
  --style="${MAP_STYLE:-https://tiles.openfreemap.org/styles/liberty}" \\
  --lon="${MAP_LON:-139.7671}" --lat="${MAP_LAT:-35.6812}" \\
  --zoom="${MAP_ZOOM:-16}" --pitch="${MAP_PITCH:-60}" --bearing="${MAP_BEARING:--20}" \\
  --cache="$OUT_DIR/cache.db"
EOF
chmod +x "$OUT_DIR/map.sh"

ls "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | sort > "$OUT_DIR/sockets.before" || true
unset WAYLAND_DISPLAY || true
printf 'default_border none\n' > "$OUT_DIR/sway.conf"
WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_LIBINPUT_NO_DEVICES=1 \
  WLR_RENDERER=pixman \
  sway -c "$OUT_DIR/sway.conf" > "$OUT_DIR/sway.log" 2>&1 &
SWAY_PID=$!
trap 'kill $SWAY_PID 2>/dev/null || true' EXIT

DISPLAY_NAME=""
for _ in $(seq 1 60); do
  ls "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | sort > "$OUT_DIR/sockets.after" || true
  DISPLAY_NAME="$(comm -13 "$OUT_DIR/sockets.before" "$OUT_DIR/sockets.after" \
    | grep -v '\.lock$' | head -1 || true)"
  [ -n "$DISPLAY_NAME" ] && break
  sleep 0.5
done
[ -n "$DISPLAY_NAME" ] || { echo "sway did not start; see $OUT_DIR/sway.log"; exit 1; }
DISPLAY_NAME="$(basename "$DISPLAY_NAME")"
echo "sway display: $DISPLAY_NAME"

WAYLAND_DISPLAY="$DISPLAY_NAME" MESA_LOADER_DRIVER_OVERRIDE=llvmpipe \
  IHS_WL_LOG="${IHS_WL_LOG:-info,smithay=warn}" \
  IHS_WL_STAGING_HEAP="${IHS_WL_STAGING_HEAP:-system}" \
  timeout -k 5 "$SECONDS_RUN" "$HOMESCREEN" -b "$BUNDLE" \
    --backend=wayland-egl -w 1280 --height 720 \
    > "$OUT_DIR/homescreen.log" 2>&1 &
SHELL_PID=$!

# ihs_wl_server names its socket wayland-ihs-N when the shell is a Wayland client.
for _ in $(seq 1 120); do
  grep -q 'Wayland server listening' "$OUT_DIR/homescreen.log" 2>/dev/null && break
  sleep 0.5
done
grep -q 'Wayland server listening' "$OUT_DIR/homescreen.log" \
  || { echo "ihs_wl_server did not start; see $OUT_DIR/homescreen.log"; exit 1; }
WAYLAND_DISPLAY=wayland-ihs-0 MESA_LOADER_DRIVER_OVERRIDE=llvmpipe \
  "$OUT_DIR/map.sh" > "$OUT_DIR/map.log" 2>&1 &

start=$SECONDS
for t in $SHOTS; do
  while [ $((SECONDS - start)) -lt "$t" ]; do sleep 1; done
  WAYLAND_DISPLAY="$DISPLAY_NAME" grim "$OUT_DIR/frame-${t}s.png" 2>>"$OUT_DIR/grim.log" \
    && echo "captured frame-${t}s.png"
done
wait "$SHELL_PID" 2>/dev/null || true
echo "logs in $OUT_DIR"
