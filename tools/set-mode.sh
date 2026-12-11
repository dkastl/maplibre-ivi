#!/usr/bin/env bash
# Sets the demo mode in a KUKSA.val databroker, as the app on the centre
# display would; the cluster demo (KUKSA_ADDRESS set) and the feeder
# switch to it at once.
#
#   tools/set-mode.sh drive|route|shuttle [--address host:port]
#
# The databroker must load the overlay vehicle/vss/overlay.json; see
# tools/drive-feeder.sh for the command.
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VEHICLE="${VEHICLE:-$ROOT/vehicle}"

cd "$VEHICLE"
dart pub get >/dev/null
exec dart run bin/mode.dart "$@"
