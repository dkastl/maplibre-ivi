#!/usr/bin/env bash
# Feeds a simulated drive into a KUKSA.val databroker as VSS signals. Start
# the demo with KUKSA_ADDRESS=127.0.0.1:55555 to follow it.
#
#   tools/drive-feeder.sh [--mode drive|route|shuttle] [--electric|--combustion]
#                         [--hazard-at-stops] [--all-stops]
#                         [--start-at stop [--depart-every minutes]
#                          [--stop-times m,m,...]]
#                         [--cruise km/h] [--open-road km/h] [--stop-seconds s]
#                         [--address host:port] [--rate hz] [--time-scale x]
#                         [--force]
#
# It refuses to start (exit 75) while something else already writes the
# vehicle position, also while standing; the check takes 2.5 s (--force
# starts it anyway). The first start compiles the feeder
# and prints nothing for up to a minute: wait for its first line rather than
# starting another.
#
# The databroker itself, next to the development container (shares its
# localhost), with the route signal of tools/set-route.sh (run from the
# repository root):
#   podman run -d --name kuksa-databroker \
#     --network container:maplibre-ivi-spike \
#     -v "$PWD/vehicle/vss:/overlay:ro" \
#     ghcr.io/eclipse-kuksa/kuksa-databroker:0.7.2 --insecure \
#     --vss vss_release_6.0.json,/overlay/overlay.json
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VEHICLE="${VEHICLE:-$ROOT/vehicle}"
ROUTE="${ROUTE:-$ROOT/example/assets/routes/imperial-palace-loop.geojson}"

cd "$VEHICLE"
dart pub get >/dev/null
exec dart run bin/feeder.dart --route "$ROUTE" "$@"
