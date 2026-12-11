#!/usr/bin/env bash
# Sets the route the vehicle follows in a KUKSA.val databroker, as the app
# that plans or assigns routes does; the cluster demo (KUKSA_ADDRESS set)
# switches to it at once.
#
#   tools/set-route.sh --route route.geojson [--address host:port]
#   tools/set-route.sh --clear [--address host:port]
#
# The databroker must load the overlay vehicle/vss/route-overlay.json; see
# tools/drive-feeder.sh for the command.
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VEHICLE="${VEHICLE:-$ROOT/vehicle}"

# Relative route paths are taken from where the script was called.
args=()
while (($#)); do
  if [[ $1 == --route && $# -ge 2 ]]; then
    args+=(--route "$(cd "$(dirname "$2")" && pwd)/$(basename "$2")")
    shift 2
  else
    args+=("$1")
    shift
  fi
done

cd "$VEHICLE"
dart pub get >/dev/null
exec dart run bin/route.dart "${args[@]}"
