# Simulated drive with vehicle signals

The demos follow a car driving around the Imperial Palace in Tokyo. The car's
position, heading, speed, engine speed and gear reach the map the way they do
in an AGL car: as [COVESA VSS](https://covesa.github.io/vehicle_signal_specification/)
signals in a [KUKSA.val](https://eclipse-kuksa.github.io/kuksa-website/)
databroker. A feeder plays the drive into the databroker, and the app only
reads the databroker, so a real car, CARLA or another simulator can take the
feeder's place without changes to the app.

![The cluster following the simulated drive](images/cluster-drive.png)

```text
route (GeoJSON) ─▶ feeder ──PublishValue──▶ KUKSA databroker ──Subscribe──▶ app
                   (tools/drive-feeder.sh)   (kuksa.val.v2, gRPC)           map + gauges
```

Without a databroker, the app runs the same simulation itself, so the demo
works anywhere.

## Signals

| VSS path | Type, unit | Used for |
| --- | --- | --- |
| `Vehicle.CurrentLocation.Latitude` / `.Longitude` | double, degrees | Camera centre |
| `Vehicle.CurrentLocation.Heading` | double, degrees from north | Camera bearing (heading-up) |
| `Vehicle.Speed` | float, km/h | Speedometer, gear shown (P or D) |
| `Vehicle.Powertrain.CombustionEngine.Speed` | float, rpm | Rev counter |
| `Vehicle.Powertrain.Transmission.CurrentGear` | int8 | Published; not shown yet |
| `Vehicle.Body.Lights.DirectionIndicator.Left.IsSignaling` / `.Right.IsSignaling` | boolean | Blinking arrows in the cluster |

These are VSS 6.0 paths, as KUKSA Databroker 0.7.2 loads them by default.

## The route and the drive

`example/assets/routes/imperial-palace-loop.geojson` is a 6.6 km loop on
ordinary roads: Gyoko-dori, Hibiya-dori, Harumi-dori, Uchibori-dori past
Sakuradamon to Hanzomon, Daikancho-dori through Kitanomaru, and back. It was
computed once with OSRM from OpenStreetMap data (© OpenStreetMap
contributors, ODbL).

The simulation (`vehicle/lib/src/route_drive.dart`) computes a speed profile
along the route: at most 45 km/h, slower in bends (at most 1.8 m/s² sideways),
braking at 1.6 m/s² and speeding up at 1.2 m/s². It brakes to a stop at the
end of each lap and waits 4 seconds before the next. The route must be a loop
(end within 20 m of the start). A simple five-speed gearbox gives the engine speed.
The car stays on the road because it only ever moves along the route line.
Its heading is the direction of the road from 15 m behind to 25 m ahead, so
small kinks in the route line don't swing the heading-up map. A route whose
end is up to 20 m from its start is closed with a straight line.

The turn signals come on 40 m before each turn (the road turning more than
45° within 40 m: crossings and corners, not gentle bends) and go off when the
turn is done: 4 left and 6 right turns per lap. A turn right after the start
is signalled once the car pulls away from the stop, not before it.

## The camera

The map follows the car heading-up, tilted 58° at zoom 17.2. The feeder
publishes ten times a second, one `PublishValue` per signal; the app waits
15 ms after the first change so the signals of one update arrive together.
Each new position starts a linear camera move (`MapLibreMapController.easeTo`)
that lasts as long as the gap since the previous one (80 to 300 ms), so the
camera arrives just as the next position comes in and moves without stops.

## The map style while driving

While driving, the demo loads a calmer version of its style (`drivingStyle`
in `example/lib/drive.dart`): of the labels only the names of larger roads
stay (no shops, places, house numbers, shields, one-way arrows or footpath
names), and 3D buildings are added if the style has none (the cluster's dark
"fiord" style has none). The label filter only applies to OpenMapTiles
styles. The changed style is built once per style, written to a new
temporary file with its relative URLs made absolute, and loaded from there;
if the style cannot be fetched within 10 seconds, the original is used.

## Running it

Built-in simulation, nothing else needed:

```bash
MAPLIBRE_IVI_DEMO=cluster WIDTH=1920 HEIGHT=720 tools/run-example.sh
```

In the normal demo, the car button starts and stops following
(`MAPLIBRE_IVI_DRIVE=1` starts at once).

Through KUKSA, next to the development container:

```bash
podman run -d --name kuksa-databroker \
  --network container:maplibre-ivi-spike \
  ghcr.io/eclipse-kuksa/kuksa-databroker:0.7.2 --insecure
tools/drive-feeder.sh            # in the container; --time-scale 3 to hurry
KUKSA_ADDRESS=127.0.0.1:55555 MAPLIBRE_IVI_DEMO=cluster \
  WIDTH=1920 HEIGHT=720 tools/run-example.sh
```

KUKSA's own CLI shows the values:
`kuksa-databroker-cli get Vehicle.Speed Vehicle.CurrentLocation.Heading`.

## The `vehicle` package

`vehicle/` is a plain Dart package (no Flutter): the VSS paths, the
simulation, a KUKSA client to subscribe (`KuksaVehicleSignals`, reconnects
after errors) and to publish (`KuksaPublisher`), and the feeder
(`bin/feeder.dart`). The gRPC code is generated from KUKSA's `kuksa.val.v2`
protos, which are copied in `vehicle/proto/` (see its README for the source
revision and how to regenerate).

## Next

- A view from the driver's seat: MapLibre Native's free camera (eye position
  and orientation), with the plugin API noted in #10.
- Check which databroker version and VSS release current AGL images run, and
  read the signals there.
- CARLA through `ihs_carla_bridge` for a driving simulation with traffic.
