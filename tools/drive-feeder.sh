#!/usr/bin/env bash
# Feeds a simulated drive into a KUKSA.val databroker as VSS signals. Start
# the demo with KUKSA_ADDRESS=127.0.0.1:55555 to follow it.
#
#   tools/drive-feeder.sh [--address host:port] [--rate hz] [--time-scale x]
#
# The databroker itself, next to the development container (shares its
# localhost):
#   podman run -d --name kuksa-databroker \
#     --network container:maplibre-ivi-spike \
#     ghcr.io/eclipse-kuksa/kuksa-databroker:0.7.2 --insecure
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VEHICLE="${VEHICLE:-$ROOT/vehicle}"
ROUTE="${ROUTE:-$ROOT/example/assets/routes/imperial-palace-loop.geojson}"

cd "$VEHICLE"
dart pub get >/dev/null
exec dart run bin/feeder.dart --route "$ROUTE" "$@"
