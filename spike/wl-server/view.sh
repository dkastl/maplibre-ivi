#!/usr/bin/env bash
# Live view of the spike: headless sway with a VNC server (wayvnc), then
# ivi-homescreen with the ihs_wl_server example app and the MapLibre client.
# Connect from the host with a VNC viewer to localhost:5900.
# wayvnc runs without a password: publish the port on the host's loopback
# only (podman run -p 127.0.0.1:5900:5900 ...).
# Runs until stopped (Ctrl-C, or kill the container process).
# See docs/immersive-look.md.
set -euo pipefail

WORK="${WORK:-/work}"
HOMESCREEN="${HOMESCREEN:-$WORK/build-ihs/shell/homescreen}"
BUNDLE="${BUNDLE:-$WORK/ivi-homescreen/bundle/example-debug-arm64}"
OUT_DIR="${OUT_DIR:-$WORK/view}"
WIDTH="${WIDTH:-1280}"
HEIGHT="${HEIGHT:-720}"

mkdir -p "$OUT_DIR" "$XDG_RUNTIME_DIR"
rm -f "$XDG_RUNTIME_DIR"/wayland-*

cat > "$OUT_DIR/map.sh" <<EOF
#!/bin/sh
exec "${MLN_BIN:-$WORK/maplibre-native/build-linux-opengl/platform/glfw/mbgl-glfw}" \\
  --style="${MAP_STYLE:-https://tiles.openfreemap.org/styles/liberty}" \\
  --lon="${MAP_LON:-139.7671}" --lat="${MAP_LAT:-35.6812}" \\
  --zoom="${MAP_ZOOM:-15.6}" --pitch="${MAP_PITCH:-70}" --maxPitch=75 --bearing="${MAP_BEARING:--20}" \\
  --cache="$OUT_DIR/cache.db"
EOF
chmod +x "$OUT_DIR/map.sh"

printf 'default_border none\noutput HEADLESS-1 mode %sx%s\n' "$WIDTH" "$HEIGHT" > "$OUT_DIR/sway.conf"
WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_LIBINPUT_NO_DEVICES=1 \
  WLR_RENDERER=pixman \
  sway -c "$OUT_DIR/sway.conf" > "$OUT_DIR/sway.log" 2>&1 &
PIDS=($!)
trap 'kill "${PIDS[@]}" 2>/dev/null || true' EXIT

for _ in $(seq 1 60); do [ -S "$XDG_RUNTIME_DIR/wayland-1" ] && break; sleep 0.5; done
[ -S "$XDG_RUNTIME_DIR/wayland-1" ] || { echo "sway did not start; see $OUT_DIR/sway.log"; exit 1; }
export WAYLAND_DISPLAY=wayland-1

wayvnc 0.0.0.0 5900 > "$OUT_DIR/wayvnc.log" 2>&1 &
PIDS+=($!)

MESA_LOADER_DRIVER_OVERRIDE=llvmpipe IHS_WL_STAGING_HEAP="${IHS_WL_STAGING_HEAP:-system}" \
  "$HOMESCREEN" -b "$BUNDLE" --backend=wayland-egl -w "$WIDTH" --height "$HEIGHT" \
  > "$OUT_DIR/homescreen.log" 2>&1 &
PIDS+=($!)

for _ in $(seq 1 120); do
  grep -q 'Wayland server listening' "$OUT_DIR/homescreen.log" 2>/dev/null && break
  sleep 0.5
done
grep -q 'Wayland server listening' "$OUT_DIR/homescreen.log" \
  || { echo "ihs_wl_server did not start; see $OUT_DIR/homescreen.log"; exit 1; }
WAYLAND_DISPLAY=wayland-ihs-0 MESA_LOADER_DRIVER_OVERRIDE=llvmpipe \
  "$OUT_DIR/map.sh" > "$OUT_DIR/map.log" 2>&1 &
PIDS+=($!)

echo "running: connect a VNC viewer to localhost:5900"
wait
