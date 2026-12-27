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
| `Vehicle.Body.Lights.DirectionIndicator.Left.IsSignaling` / `.Right.IsSignaling` | boolean | Blinking arrows |
| `Vehicle.Body.Lights.Hazard.IsSignaling` | boolean | Both arrows blinking |
| `Vehicle.Cabin.Door.Row1.PassengerSide.IsOpen` / `Row2.PassengerSide.IsOpen` | boolean | The bus's front and middle door (left side) |
| `Vehicle.Cabin.StopRequest.IsRequested` | boolean | A passenger pressed the stop button (overlay, see below) |
| `Vehicle.TraveledDistance` | uint32, m | Trip counter (from the first value seen) |
| `Vehicle.Powertrain.Range` | uint32, m | Range, under the right gauge |
| `Vehicle.Powertrain.FuelSystem.RelativeLevel` | uint8, % | Fuel bar from E to F (combustion) |
| `Vehicle.Exterior.AirTemperature` | float, °C | Outside temperature |
| `Vehicle.Powertrain.Type` | string attribute: COMBUSTION, HYBRID, ELECTRIC | Which gauges (see [electric drive](#electric-drive)) |
| `Vehicle.Powertrain.ElectricMotor.Power` | int16, kW, below 0 when regenerating | Power gauge |
| `Vehicle.Powertrain.TractionBattery.StateOfCharge.Displayed` | float, % | Battery charge, a battery filled to it (electric) |
| `Vehicle.Cabin.Infotainment.Navigation.Route.GeoJSON` | string, GeoJSON | The route and its stops, set by another app (overlay, see below) |
| `Vehicle.Cabin.Infotainment.Demo.Mode` | string: drive, route, shuttle | The demo mode, set by the app on the centre display (overlay, see [demo modes](#demo-modes)) |

These are VSS 6.0 paths and types, as KUKSA Databroker 0.7.2 loads them by
default (its `ListMetadata` call shows them). The app changes the position
only when a latitude and a longitude of the same update are in (see the
camera section below).

## The route and the drive

`example/assets/routes/imperial-palace-loop.geojson` is a 6.6 km loop on
ordinary roads: Gyoko-dori, Hibiya-dori, Harumi-dori, Uchibori-dori past
Sakuradamon to Hanzomon, Daikancho-dori through Kitanomaru, and back. It was
computed once with OSRM from OpenStreetMap data (© OpenStreetMap
contributors, ODbL). It has six stops, real bus stops from OpenStreetMap on
the side where the bus stops (Japan drives on the left), from 丸の内マイプラザ
to 東京駅丸の内北口; see [the route and its stops](#the-route-ahead-and-the-stops)
for the file format.

The simulation (`vehicle/lib/src/route_drive.dart`) computes a speed profile
along the route: about 45 km/h on city streets, varying along the road by up
to ±30 %, and about 60 km/h (±15 %) on long straight stretches, where the
roads are wide. The route has no road classes, so the distance between
corners (more than 45°) stands in for them: corners about 200 m apart or
closer mean a city street, about 550 m or more an open road, with a blend
in between. The car slows down in bends (at most 1.8 m/s² sideways), brakes
at 1.6 m/s² and speeds up at 1.2 m/s². Each lap, about half of the traffic lights at the
turns are red: the car stops 8 m before the corner for 4 to 14 seconds. It
stops for 12 seconds at a stop of the route when someone gets off or on
(see [at a stop](#at-a-stop); the light at a corner shortly after a stop is
always green), and at the end of each lap for 4 seconds. A car (the `drive`
and `route` [modes](#demo-modes)) passes the stops. An automatic five-speed
gearbox (shifting later when speeding up hard) gives the engine speed, which
rises under load and drops when coasting. A seed makes a drive repeatable
when it is stepped with a fixed time step (as the tests do; live, the steps
follow the clock).
The car stays on the road because it only ever moves along the route line.
Its heading is the direction of the road from 15 m behind to 25 m ahead, so
small kinks in the route line don't swing the heading-up map. A route whose
end is up to 20 m from its start is closed with a straight line.

### Electric drive

Most new shuttle buses are electric, so the cluster can look like one. It
decides from `Vehicle.Powertrain.Type`: ELECTRIC, or a battery charge
reported without a type, gives the electric cluster.

- **Power instead of engine speed.** The left gauge shows the motor's
  power from −150 to 250 kW. Below zero, in green, the motor brakes the bus
  and charges the battery (regeneration).
- **Battery instead of tank.** Under the left gauge, a battery filled to
  the charge, and the percentage. While the motor charges it, a
  green bolt lights in the battery. A car shows a fuel bar from E to F
  instead. Both turn amber at 20 % and red at 10 %.
- **One gear.** P while standing, D while driving, as before.

The simulation (the [shuttle mode](#demo-modes), or `--electric` for the
feeder and `MAPLIBRE_IVI_ELECTRIC=1` for the built-in one) is a small city
bus: about 9 m, 11 t laden, a 250 kW
motor and a 200 kWh battery starting at 82 %. The power is what the wheels
need to speed up, roll and push the air, through the drive's losses (88 %
efficient). Braking gives back 65 % of it, at most 150 kW. Air
conditioning, doors and lights take another 4 kW. One lap uses about
7 kWh, 3.5 % of the battery, or 1.1 kWh/km, which also gives the range.

The turn signals come on 40 m before each turn (the road turning more than
45° within 40 m: crossings and corners, not gentle bends), stay on while the
car waits at a red light, and go off when the turn is done: 4 left and 6 right
turns per lap. A turn right after the start is signalled once the car pulls
away from the stop, not before it.

## The route ahead and the stops

![The next stop: its sign, its name and where the bus stops](images/cluster-route-stop.png)

The cluster shows the route like a navigation system for a shuttle bus:

- **The route ahead** as a blue line on the road, from just behind the
  vehicle to 2 km ahead, below the buildings.
- **The stops** as signs standing at the roadside, where the stop really is:
  a pole with a plate facing the traffic. The next stop is taller and
  yellow, the ones after it (within 2 km) smaller and grey-blue, and the
  stops already passed are gone. From 400 m before the next stop its name
  stands above its sign, in Japanese and English, and the place where the
  bus stops is marked yellow in the lane next to the kerb, from 14 m before
  the sign to 4 m after it.
- **A panel** at the top with the next turn (its direction and distance,
  within 800 m) and the next stop (its name and distance, "here" while
  standing at it). Distances are rounded as a driver reads them.
- **The camera** closes in 60 m before each turn of the route, as it does
  for a turn signal (see [the camera](#the-camera)), so it no longer depends
  on the turn signal alone.

Nothing in the cluster counts down or hurries: the driver needs to know
where to stop, not how fast to get there.

### At a stop

A bus does more at a stop than reach it. The cluster follows the whole
sequence:

1. **Stop request.** When a passenger presses the stop button, the stop
   chip shows 「止まります」 / "Stopping" in the red of the lamp in the bus,
   and the next stop's sign and the place where the bus stops turn red.
2. **The doors.** While the bus stands at the stop, the chip shows the
   doors instead of the distance: 「ドア開」 / "Doors open". The request
   ends as the doors open.
3. **Hazard lights.** Both arrows blink together while the bus stands
   there with the doors open (with the hazard signal on; not standard for
   route buses in Japan, so the feeder does it only on request). They go
   off when the doors close, for the indicator.
4. **Doors closed.** Once the doors have closed again, a green check and
   「ドア閉」 / "Doors closed". It only says that the doors are closed and no
   one asked to stop. It is not a signal to go: when to go is the driver's
   call, after looking.
5. **Pulling out.** The right indicator, from when the doors are closed
   until the bus is back in its lane, 30 m on (left-hand traffic: the bus
   pulls out to the right). A turn within those 30 m is signalled instead.

The simulation plays this at each stop. Before a stop a passenger presses
the button somewhere after the last stop (70 % of the time), and people
wait at the stop (50 %). With neither, the bus passes the stop, as a real
bus does. Standing there, the doors open after 1.5 s and close 3 s before
it leaves. `--hazard-at-stops` (feeder) or `MAPLIBRE_IVI_HAZARD_AT_STOPS=1`
(built-in simulation) turns the hazard lights on while it stands. With the
feeder's `--all-stops` the bus passes no stop.

The doors and hazard lights are standard VSS signals. VSS has no stop
request, so it is a second signal of the overlay (see below). The cluster
reads it apart from the rest: without the overlay, it logs that once and
shows no requests, and all else works as before.

The guide (`RouteGuide` in the `vehicle` package) matches each position to
the route line: the nearest place going the same way, and close ahead of
the last one where the route passes a street twice. From there it finds the
next turn and the next stop. More than 40 m from the line the vehicle counts
as off the route, and the cluster shows no route, no stops and no panel. It
works the same with positions over KUKSA from any feeder. The route comes
from the app's own route file, until another app sets one over KUKSA (see
[the route from another app](#the-route-from-another-app)).

The map gets the route from the app through
`MapLibreMapController.setGeoJson`, which sets the data of a GeoJSON source
of the style (`mlivi_map_set_geojson` in the C API). The driving style
declares the sources and layers (`example/lib/route_view.dart`); the app
sends the line again when the vehicle has moved 20 m and the stops when the
next stop changes, and the data stays across theme changes. In the container
the route costs about 1 ms per frame: 45 to 50 fps while driving instead of
50 to 54.

Stop names in the panel need a Japanese font, which an AGL image may not
have: the example bundles Noto Sans JP, cut down to kana and the common
kanji (1.9 MB, SIL Open Font License; see `example/assets/fonts/`). The map
draws the names with the style's own glyphs.

### The route file

A GeoJSON FeatureCollection: the first LineString is the route (drawn in
the driving direction), and each Point with `"kind": "stop"` is a stop, at
its sign:

```json
{
  "type": "Feature",
  "properties": { "kind": "stop", "name": "日比谷", "name_en": "Hibiya" },
  "geometry": { "type": "Point", "coordinates": [139.7601799, 35.6758106] }
}
```

`name_en` is optional. A stop more than 40 m from the route is refused.
The simulation, the feeder and the cluster all read the same file.

A route whose end is within 20 m of its start is a loop: the vehicle goes
round and round, and something always comes next. Any other line is an open
route, such as a bus trip from its first stop to its last. The line's
Feature can also say so with `"loop": true` or `"loop": false` in its
properties, for example for a trip that ends at its first stop but doesn't
go on (a loop must still end within 20 m of its start). The cluster
shows it the same way up to its end: the next turn and the next stop until
the last one, then nothing, and past the end no line. The simulated drive
needs a loop, since its car goes round and round; the feeder refuses an
open route. When the same open trip runs again and its start is close to its
end, the cluster picks it up from the start without the route being set
again.

### The route from another app

In a car, the route comes from the app that plans or assigns it, for
example a fleet app on the centre display. It hands the route to the
cluster over KUKSA, like every other vehicle signal, so the two apps don't
need to know each other:

```text
fleet app ──PublishValue──▶ KUKSA databroker ──Subscribe──▶ cluster
(tools/set-route.sh)        Navigation.Route.GeoJSON        route, stops, panel
```

VSS has no signal for a route line or its stops, so this repository adds one
in a VSS overlay, `vehicle/vss/overlay.json` (which also holds the stop
request, see [at a stop](#at-a-stop), and the [demo mode](#demo-modes)):
`Vehicle.Cabin.Infotainment.Navigation.Route.GeoJSON`, a string holding the
same GeoJSON as the route file (the line and its stops). An empty string
means no route. The databroker loads the overlay next to the standard VSS
(`--vss vss_release_6.0.json,/overlay/overlay.json`, see
[running it](#running-it)). The value is the whole route at once, about
13 KB for the 6.6 km loop with six stops, sent only when the route changes.

When the cluster reads the vehicle over KUKSA, it also follows this signal:

- **No value** (no app has set a route yet, or the databroker restarted
  and lost it): the cluster keeps the route it shows, at first the bundled
  one. A databroker without the overlay refuses the subscription; the
  cluster logs that once, keeps its route and tries again every 2 s.
- **A route:** the cluster switches to it at once, without a restart: the
  line, the stops, the panel and the camera follow the new route. It may
  be a loop or an open route (see [the route file](#the-route-file)). A
  route that cannot be read is logged and ignored; the one shown stays.
- **An empty string:** no route; the cluster shows no line, stops or panel.

`tools/set-route.sh` sets a route from a file (`--route file.geojson`) or
clears it (`--clear`), as a fleet app would. It checks the file first, the
same way the cluster reads it, so a broken file never reaches the car.

The standard `Navigation.DestinationSet` signals are not used: for a bus or
shuttle the stops matter, not only the end.

## The camera

In the immersive view (see [Map views](#map-views)), a chase camera
(`DriverCamera` in `example/lib/drive.dart`) sits 40 m behind
the car and 16 m up, looking at the road 50 m ahead, through MapLibre
Native's free camera (`MapLibreMapController.lookAt`). It stays above the
street the car drove along, so it doesn't swing through buildings in turns,
and it shows the street towards the horizon. The car stays at a fixed place
on screen, which follows from that geometry.

Like a navigation app, the camera adapts to the drive. In town (up to
20 km/h) and while a turn signal is on, which comes on before each turn, it
is closer and lower (0.8 times those distances), and so it is 60 m before
each turn of the route (when there is one); towards 70 km/h it pulls
back and up to 1.4 times, showing more of the road and the skyline. All
three distances change by one factor, so the car stays at the same place on
screen. The change is gradual: it starts closing in at once and is close
within a few seconds, and it pulls back more slowly, so it never feels
jumpy. Over KUKSA it uses the speed and turn signals of any feeder; a turn
counts as going on for 1.5 s after the signal goes off, so a feeder that
sends the blinking lamp rather than a steady signal works too.

Positions arrive ten times a second from the feeder (twenty from the
built-in drive). The camera keeps the track of reported positions and plays
it back about one and a half updates behind the newest point, so the next
point is nearly always there already: on every screen frame it moves along
the track between two reported points and never leaves it. The playback
times follow the even rhythm of the updates rather than their arrival
times, which jitter, so the car doesn't speed up and slow down on screen.
The delay follows the update rate, up to 2 s, so a 1 Hz GNSS works too.
After a pause of more than 2 s the camera glides from the last point to the
next over the delay; after a jump of more than 100 m it
starts afresh without gliding. The camera's
heading follows the road's, steadier the faster the car goes (time constant
0.4 s standing, 1 s at 60 km/h): the eye sits far behind the car, and small
steps of the heading would otherwise swing it sideways. The frame ticker
runs only while the camera still has somewhere to go.

KUKSA Databroker 0.7.2 sends each value in a message of its own, stamped
when it arrived, and it loses notifications when values arrive at the same
time: with the feeder publishing all values of an update at once, half of
the longitudes never reached the app. The feeder therefore publishes one
value after another, the position last.

The app takes a latitude and a longitude as one position when they come in
one message (as in the first one after subscribing), or when their
timestamps are closer than 40 % of the time between updates, at most 50 ms
(without timestamps on both, their arrival times). It reports that
position at once; the rest of the update is in by then. A lone latitude or
longitude, whose other half was lost, is replaced by the next one, never
paired with an older or newer value: that would put the car up to a metre
beside the road. Other changes (speed while standing) are reported after
40 ms with the last complete position. A feeder that sends only the values
that changed (driving due north, only the latitude) is recognised when at
least three halves of one kind came in a row, the last alone for 60 ms, and
the other has not come for a second. A single lone half (its partner lost,
a slow feeder, the first update after a pause) is never taken alone.

Because the databroker stamps values on arrival, a feeder whose publishes
take longer than that window (a slow link: more than about 40 ms each at
10 Hz) gets no positions through; feed from the same machine or network.

Measured with the route drawn on the map (60 s through KUKSA): every
update arrives, none is off the route, and on screen the route stays within
about 1 px of the arrow at the car's row. Before these fixes, one update in
five had a half-updated position and the route moved up to 15 px beside the
arrow. One glide remains at start-up, when the databroker still holds
values from an earlier run.

Panning, zooming or turning the map stops following; a Follow button brings
the camera back, and it comes back by itself after 15 seconds without
gestures (`MapLibreMap.onUserGesture`).
Meanwhile the arrow stays on the vehicle: the map projects the vehicle's
position to the screen after each camera change
(`MapLibreMapController.trackPoint` and `trackedPoint`), and on flat views
the arrow turns by the vehicle's heading against the map's bearing. When the
vehicle is behind the camera, the arrow is hidden. With a native library
from before these calls, the arrow is hidden while not following.

## Frame rate

With 3D buildings and the camera at about 80°, the view reaches the horizon,
and MapLibre by default loads tiles in full detail all the way there. In our
test container, which renders on the CPU (no GPU), each frame took about
260 ms: 4 frames a second, while the gauges, plain Flutter drawing, stayed
smooth. Measured on the same drive at 1440x540:

| Setting | Map frames a second |
|---|---|
| MapLibre's default tile detail | 4 |
| Without 3D buildings | 16 |
| Half the resolution | 3 to 4 (pixels are not the limit) |
| Tile detail by distance (`MapLibreMap.detailByDistance`) | 30 to 50 |

So both demos load tiles by their distance from the camera: near tiles in
full detail, far ones at a lower zoom. This applies only above 60° of
pitch. To keep the skyline, the driving style draws 3D buildings from zoom
13 (the tiles carry buildings from 13; most styles start them at 14).

Loading more detail farther out does not show more skyline from the chase
camera: with MapLibre's tile detail scale lowered from 1 to 0.1 the picture
stayed the same, while rendering took up to twice as long. The source's
most detailed tiles (zoom 14, about 2 km wide here) already cover the near
city. `MAPLIBRE_IVI_TILE_LOD_SCALE` overrides the scale for such
comparisons (smaller: more detail farther out).

`MAPLIBRE_IVI_STATS=1` logs the map's frame rate and render times every
5 seconds. The map renders only when something changes, so a car waiting at
a light shows a low rate. With a GPU, as on target hardware, the default
detail is likely fast enough too; the distance detail still saves work.

## The map style while driving

While driving, the demo loads a calmer version of its style (`drivingStyle`
in `example/lib/drive.dart`): no labels, since MapLibre draws them over 3D
buildings and from close behind the car they show through walls, and 3D
buildings added if the style has none. The changed style is built once per
style and theme, written to a new temporary file with its relative URLs made
absolute, and loaded from there; if the style cannot be fetched within 10
seconds, the original is used.

In Japan, the 3D buildings can come from PLATEAU instead of OpenStreetMap:
measured heights and roof shapes, for the area around the route. See
[PLATEAU buildings](plateau.md).

### Themes

Three themes, made from one light OpenMapTiles style in
`example/lib/themes.dart`: in the cluster OpenFreeMap "liberty"
(`THEME_BASE_STYLE_URL` at build time for another), in the normal demo its
`STYLE_URL`. Recolouring works by OpenMapTiles layer names, so the base
must be an OpenMapTiles style.

The driving map takes only its style, fonts and icons from OpenFreeMap. Its
tiles come from the server of the OpenStreetMap Japan community, which has
the same OpenMapTiles layers. `MAPLIBRE_IVI_TILES` names another TileJSON
URL, or `0` for the style's own tiles, for example when that server is down.
The credit on the map then no longer names OpenStreetMap Japan; if you name
other tiles, check what credit they ask for. Styles with other tiles and the
[offline map](offline.md) are not changed. It is a community server: please
don't put heavy traffic on it.

| Theme | Look |
|---|---|
| Day | the base style's own colours, a high sun from the south-west |
| Night | dark ground, roads in bright amber, buildings lit in blue from behind the viewer |
| Golden hour | warm ground and buildings, an orange light from a low sun in the west |

Night and golden hour recolour the layers by their role (water, green,
land use, road casing, major and minor roads, paths, rail, buildings) and
drop shaded relief and boundaries. Each theme sets the style's light, which
shades the sides of the 3D buildings. At night the light is anchored to the
screen rather than the map: the building faces turned towards the viewer
are always lit, so the skyline stands out against the dark sky.

![Night](images/cluster-night.png)
![Golden hour](images/cluster-golden.png)
![Day](images/cluster-day.png)

The button at the bottom right of the cluster switches the theme; in the
normal demo, the theme button in the toolbar chooses the theme for driving
(at once while driving, else for the next drive). The
cluster starts at night, the normal demo by day; `MAPLIBRE_IVI_THEME=day`,
`night` or `golden` chooses the start theme.

### Aerial photo

A third button shows the land as an [aerial photo](aerial-photo.md).

### Map views

The button left of the theme button (in the normal demo, right of it in the
toolbar) switches how the map follows the vehicle; the camera glides to the
next view, most of the way within a second:

| View | Camera | `MAPLIBRE_IVI_VIEW` |
| --- | --- | --- |
| Immersive | the chase camera below: low behind the car, looking far ahead | `immersive` (default) |
| Overview | 220 m behind and 280 m up, tilted 45°: more of the area around | `overview` |
| 2D, heading up | straight down from 700 m above a point 100 m ahead, turning with the vehicle | `headingUp` |
| 2D, north up | straight down from 700 m, north at the top; the marker turns | `northUp` |

All views keep following the track, closing in at turns and moving out with
speed (the distances scale together), and pause on a gesture. A switch while
paused follows the vehicle again. The vehicle stays centred left to right;
in 2D heading up it sits at about 71 % of the height, so more road ahead
shows, and 2D north up keeps it in the middle, since "ahead" changes direction at
every turn.
The arrow turns with the vehicle where the map is flat (north up, and the
moment of a turn before the camera follows); on the steep views it points
up. In the 2D views (only there) the route line keeps a minimum width and the stops
show as round markers in their colour, as the 3D signs are mere dots from
that high. With a native library without `lookAt`, all views fall back to the
plain camera on the vehicle and differ only in tilt.

## Demo modes

One setting, `MAPLIBRE_IVI_DEMO`, picks what the demo shows. Each cluster
mode is a preset of the vehicle and of what the cluster shows of the route:

| Mode | Vehicle | Route and next turn | Stops and the stop sequence |
| --- | --- | --- | --- |
| `map` (or unset) | the map demo: places and the car button (not a cluster mode; the feeder has none) | – | – |
| `drive` | a car, combustion | no | no, it passes them |
| `route` | a car, combustion | yes | no, it passes them |
| `shuttle` | an electric bus | yes | yes ([at a stop](#at-a-stop)) |

`cluster`, the earlier name, and the Dart argument `--cluster` are the
shuttle bus. The Dart argument `--mode=drive` (or `route`, `shuttle`, `map`)
picks the mode for one view, in a view's `[view.args] dart`, and wins over
`MAPLIBRE_IVI_DEMO`, which all views of the process share.
`MAPLIBRE_IVI_ELECTRIC=1` or `0` changes the vehicle of any mode (an
electric car on a route, a combustion bus), and
`MAPLIBRE_IVI_HAZARD_AT_STOPS=1` turns on the bus's hazard lights at stops.

Over KUKSA, the app on the centre display can switch the mode while the
demo runs, without a restart. It sets the overlay signal
`Vehicle.Cabin.Infotainment.Demo.Mode` (drive, route or shuttle; the
databroker refuses other values), and both sides follow it:

- **The cluster** shows the route or not, and the stops or not, at once.
  Its gauges follow the vehicle: the powertrain type the feeder sends.
- **The feeder** makes the vehicle the mode's own while driving: a car or
  the electric bus, and the stops ahead decided again (a car passes them
  all). A stop it stands at, and the traffic lights, stay as they are.

Until a mode is set, each side keeps its start mode: `MAPLIBRE_IVI_DEMO` for
the cluster, `--mode drive|route|shuttle` for the feeder (the default is
`shuttle`; `--electric` or `--combustion` changes the vehicle and stays
with every mode). Give both the same start mode: a bus fed to a `route`
cluster stops at stops the cluster doesn't show. Once set, the mode stays
in the databroker until it restarts, so later clusters and feeders take it
up too. `tools/set-mode.sh drive` (or `route`, `shuttle`) sets it, as the
app on the centre display would.

## Running it

Built-in simulation, nothing else needed. The cluster is laid out for
1920x720 and scales to any size; 1440x540 fits a laptop screen:

```bash
MAPLIBRE_IVI_DEMO=shuttle WIDTH=1440 HEIGHT=540 tools/run-example.sh
```

In the normal demo, the car button starts and stops driving, with the same
camera, turn signals and Follow button (`MAPLIBRE_IVI_DRIVE=1` starts at
once).

Through KUKSA, next to the development container:

```bash
podman run -d --name kuksa-databroker \
  --network container:maplibre-ivi-spike \
  -v "$PWD/vehicle/vss:/overlay:ro" \
  ghcr.io/eclipse-kuksa/kuksa-databroker:0.7.2 --insecure \
  --vss vss_release_6.0.json,/overlay/overlay.json
tools/drive-feeder.sh --mode shuttle  # in the container; --time-scale 3 to hurry
KUKSA_ADDRESS=127.0.0.1:55555 MAPLIBRE_IVI_DEMO=shuttle \
  WIDTH=1440 HEIGHT=540 tools/run-example.sh
```

Then, as the app on the centre display would, set another route or clear it
(in the container):

```bash
tools/set-route.sh --route my-route.geojson
tools/set-route.sh --clear
```

or switch the demo mode:

```bash
tools/set-mode.sh route      # a car on its route
tools/set-mode.sh shuttle    # the electric bus with its stops
```

When the app on the centre display runs trips of a timetable, let the bus
begin each lap at the trip's first stop and leave on the clock:

```bash
tools/drive-feeder.sh --mode shuttle --all-stops \
  --start-at 東京駅丸の内北口 --depart-every 30   # leaves at :00 and :30
```

The bus stands at that stop with open doors until then, at first and after
each lap; without `--depart-every` only as long as at any other stop. It
takes the next departure after it arrived, so it may wait nearly the whole
interval. The minutes must divide a day evenly (5, 20, 30, 60, ...), and
count from midnight in the container's time zone (`TZ`).

The simulated bus is quick: 45 km/h on average in town and 60 on long
straight roads, and a lap with every stop takes 11 to 12 minutes. To drive
like a city bus and keep to a timetable of 18 minutes, with a trip every 20:

```bash
tools/drive-feeder.sh --mode shuttle --all-stops \
  --start-at 東京駅丸の内北口 --depart-every 20 --stop-times 2,4,6,9,14 \
  --cruise 28 --open-road 35 --stop-seconds 25
```

`--stop-times` are the minutes after the departure at which the bus leaves
the stops in between, one for each: a bus that is early waits there with
open doors, a late one stands for `--stop-seconds` only. Planned times are
times on the clock: with them, `--time-scale` makes the bus wait longer, not
the lap shorter. A car that becomes a bus on the way (`tools/set-mode.sh`)
keeps to the plan from the next lap on.

The feeder refuses to start (exit 75) while something else already writes
the vehicle position into the databroker, also while it stands at a stop
(another feeder, a simulator or a car): two sources would make the map jump
between two places. It finds out by reading the position's timestamp for
2.5 s before it starts; values left from an earlier run don't count.
`--force` starts it anyway.
Its first start compiles it and prints nothing for up to a minute, so wait
for its first line before starting another.

KUKSA's own CLI shows the values:
`kuksa-databroker-cli get Vehicle.Speed Vehicle.CurrentLocation.Heading`.

## The `vehicle` package

`vehicle/` is a plain Dart package (no Flutter): the VSS paths, the
route with its stops (`DriveRoute`, `RouteLine`), the guide along it
(`RouteGuide`), the simulation, a KUKSA client to subscribe (`KuksaVehicleSignals`, reconnects
after errors) and to publish (`KuksaPublisher`), the route signal
(`KuksaRoute`, `KuksaPublisher.publishRoute`, `bin/route.dart`), and the
feeder
(`bin/feeder.dart`). The gRPC code is generated from KUKSA's `kuksa.val.v2`
protos, which are copied in `vehicle/proto/` (see its README for the source
revision and how to regenerate).

## Next

- The current street name in the cluster (from the map data around the car).
- Check which databroker version and VSS release current AGL images run, and
  read the signals there.
- CARLA through `ihs_carla_bridge` for a driving simulation with traffic.
