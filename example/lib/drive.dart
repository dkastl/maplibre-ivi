// Where the demo's vehicle comes from, and how the map follows it.
//
// With KUKSA_ADDRESS set (for example 127.0.0.1:55555) the demo reads the
// vehicle signals from a KUKSA.val databroker, as an app in an AGL car does;
// run tools/drive-feeder.sh to feed a simulated drive into it. Without it,
// the same simulated drive runs inside the app.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_ivi/maplibre_ivi.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

import 'aerial.dart';
import 'elevation.dart';
import 'map_views.dart';
import 'offline.dart';
import 'plateau.dart';
import 'route_view.dart';
import 'themes.dart';
import 'tiles.dart';
import 'trees.dart';

/// The routes the demo can drive, by the name MAPLIBRE_IVI_ROUTE takes.
const Map<String, String> driveRoutes = <String, String>{
  'tokyo': 'assets/routes/imperial-palace-loop.geojson',
  'hakone': 'assets/routes/hakone-loop.geojson',
  'hakone-tunnel': 'assets/routes/hakone-tunnel.geojson',
};

/// The route of this run: MAPLIBRE_IVI_ROUTE, else Tokyo.
final String driveRouteAsset = () {
  final String? name = Platform.environment['MAPLIBRE_IVI_ROUTE'];
  final String? asset = driveRoutes[name];
  if (asset == null && name != null && name.isNotEmpty) {
    debugPrint('no route "$name", only ${driveRoutes.keys.join(', ')}');
  }
  return asset ?? driveRoutes['tokyo']!;
}();

/// The route another app sets over KUKSA (see `vehicle/bin/route.dart`),
/// when the demo reads the vehicle from KUKSA; null otherwise.
KuksaRoute? openRouteSignal() {
  final String? address = Platform.environment['KUKSA_ADDRESS'];
  if (address == null || address.isEmpty) return null;
  return KuksaRoute(address);
}

/// The demo mode the app on the centre display sets over KUKSA (see
/// `vehicle/bin/mode.dart`), when the demo reads the vehicle from KUKSA;
/// null otherwise.
KuksaDemoMode? openDemoModeSignal() {
  final String? address = Platform.environment['KUKSA_ADDRESS'];
  if (address == null || address.isEmpty) return null;
  return KuksaDemoMode(address);
}

/// The demo's route, with its stops.
Future<DriveRoute> loadDriveRoute() async =>
    DriveRoute.fromGeoJson(await rootBundle.loadString(driveRouteAsset));

/// The vehicle signal source for this run; see the file comment. The
/// built-in drive drives [route], loaded if not given, as [mode]'s vehicle;
/// `MAPLIBRE_IVI_ELECTRIC` (1 or 0) and `MAPLIBRE_IVI_HAZARD_AT_STOPS=1`
/// change it.
Future<VehicleSignals> openVehicleSignals(
  DemoMode mode, [
  DriveRoute? route,
]) async {
  final String? address = Platform.environment['KUKSA_ADDRESS'];
  if (address != null && address.isNotEmpty) {
    return KuksaVehicleSignals(address);
  }
  final String? electric = Platform.environment['MAPLIBRE_IVI_ELECTRIC'];
  return mode.drive(
    route ?? await loadDriveRoute(),
    electric: electric == null ? null : electric == '1',
    hazardAtStops: Platform.environment['MAPLIBRE_IVI_HAZARD_AT_STOPS'] == '1',
  );
}

/// A chase camera close behind the vehicle, moved on every screen frame.
///
/// Positions arrive several times a second (10 from the feeder, 20 from the
/// built-in drive). The camera plays back the track of reported positions
/// a little behind the newest one, at the updates' even rhythm, so it moves
/// smoothly and never leaves the track. The eye sits [back] metres behind the car
/// (ahead of it in 2D heading up, see MapView) and [up] metres above it,
/// looking at the road [ahead] metres in front:
/// above the street the car came along, not swinging through buildings.
///
/// Like a navigation app, the camera adapts to the drive: closer and lower
/// in town and before a turn (a turn signal on, or [turnAhead]), farther and
/// higher at speed, where it shows more of the road and the skyline. All
/// three distances change by one factor ([closest] to [farthest]), so the
/// car stays at the same place on screen, and slowly, over a few seconds.
///
/// Panning, zooming or turning the map pauses following ([following] turns
/// false); it resumes after [resumeAfter] without gestures, or with
/// [resume].
class DriverCamera {
  DriverCamera(
    this.controller, {
    MapView view = MapView.immersive,
    this.closest = 0.8,
    this.farthest = 1.4,
    this.resumeAfter = const Duration(seconds: 15),
  }) : _view = view,
       _geometry = view.geometry {
    // Runs only while the camera has somewhere to go (see _wake).
    _ticker = Ticker(_onFrame);
    vehicleOnScreen.value = _geometry.vehicleY;
  }

  final MapLibreMapController controller;

  /// The view (issue #52); a new one, and the camera glides there.
  MapView get view => _view;
  set view(MapView v) {
    if (v == _view) return;
    _view = v;
    _wake();
  }

  MapView _view;

  /// The colour distant hills fade into, if the map draws 3D terrain.
  set haze(Color c) {
    _haze = c;
    _hazeGeneration = -1;
    _wake();
  }

  /// The route the vehicle drives, for its tunnels: over 3D terrain the map
  /// needs to know them, and a low view rises above the hill.
  set route(DriveRoute? r) {
    _tunnelRoute = r == null || r.tunnels.isEmpty ? null : r;
    _tunnelGeneration = -1;
    _wake();
  }

  DriveRoute? _tunnelRoute;
  int _tunnelGeneration = -1; // the map the tunnels were sent to

  /// Whether the vehicle is in a tunnel, about to enter one (the camera
  /// needs two seconds to rise) or has only just left it (the eye is still
  /// behind the vehicle, over the hill).
  bool _atTunnel(VehicleState s) {
    final DriveRoute? r = _tunnelRoute;
    if (r == null || !mapDrawsTerrain || !terrainWanted) return false;
    final (double x, double y) = r.line.toXY(s.latitude, s.longitude);
    final RouteMatch m = r.line.match(x, y);
    if (m.distance > 30) return false;
    // Before it: about 2 s more at speed.
    return r.nearTunnel(m.along, before: 50 + s.speed, after: 50);
  }

  /// The tunnel lines, a point every 10 metres.
  static List<List<(double, double)>> _tunnelLines(DriveRoute r) =>
      <List<(double, double)>>[
        for (final (double from, double to) in r.tunnels)
          <(double, double)>[
            for (double d = from; d < to; d += 10) _latLon(r.line, d),
            _latLon(r.line, to),
          ],
      ];

  static (double, double) _latLon(RouteLine line, double along) {
    final (double x, double y) = line.pointAt(along);
    return line.toLatLon(x, y);
  }

  Color? _haze;
  int _hazeGeneration = -1; // the map [_haze] was sent to

  /// The geometry on the way to [view]'s, smoothed over time.
  ViewGeometry _geometry;

  /// The distance factor at walking pace or with a turn signal on, and at
  /// 70 km/h and faster.
  final double closest, farthest;
  final Duration resumeAfter;

  /// A turn is close ahead on the route; the camera closes in as for a
  /// turn signal. Set from the route guidance, if there is a route.
  bool turnAhead = false;

  /// Whether the camera follows the vehicle right now.
  final ValueNotifier<bool> following = ValueNotifier<bool>(true);

  /// Where the vehicle appears on screen: 0 is the top of the map, 1 the
  /// bottom; it is always centred left to right. Moves while the camera
  /// glides to another view.
  final ValueNotifier<double> vehicleOnScreen = ValueNotifier<double>(0.5);

  /// How far the vehicle marker turns from pointing up, in degrees
  /// clockwise: the vehicle's heading against the camera's (north up, and
  /// the moment of a turn before the camera follows).
  final ValueNotifier<double> markerTurn = ValueNotifier<double>(0);

  /// Where the map shows the vehicle while not [following], in logical
  /// pixels from the map's top left (issue #61); null while following, if
  /// the vehicle is behind the camera, or with a library that can't tell.
  final ValueNotifier<Offset?> vehicleOnMap = ValueNotifier<Offset?>(null);

  /// False from a pause until the map has first placed the vehicle
  /// ([vehicleOnMap]); meanwhile the marker stays where it was while
  /// following, so it does not blink as a gesture starts.
  final ValueNotifier<bool> placedOnMap = ValueNotifier<bool>(false);

  late final Ticker _ticker;
  final Stopwatch _clock = Stopwatch()..start();

  // The track of reported positions, each with an even playback time (see
  // update), oldest first; the camera plays it back a little behind the
  // newest point.
  final List<(double, VehicleState)> _track = <(double, VehicleState)>[];
  double _gapMs = 100; // smoothed time between updates
  Timer? _resume;
  bool _settled = false; // the camera shows the newest point
  int _generation = -1; // the map the camera was placed on
  double? _heading; // the camera's own heading, smoothed over time
  double? _distance; // the distance factor, smoothed over time
  double _turnUntilMs = -1e9; // a turn signal was on until shortly before
  Duration _lastFrame = Duration.zero;
  // The point the map follows on screen while not following, and the map
  // it was sent to.
  (double, double)? _tracked;
  int _trackedGeneration = -1;

  void _wake() {
    _settled = false;
    if (!_ticker.isActive) _ticker.start();
  }

  double get _nowMs => _clock.elapsedMicroseconds / 1000;

  /// How far behind the newest point the camera plays the track: one and a
  /// half updates, so the next point is nearly always already there.
  double get _delayMs => (_gapMs * 1.5).clamp(60, 2000);

  void update(VehicleState s) {
    final double now = _nowMs;
    if (_track.isNotEmpty) {
      final VehicleState last = _track.last.$2;
      if (last.latitude == s.latitude &&
          last.longitude == s.longitude &&
          last.heading == s.heading) {
        // No move (standing, or other signals changed): no new point.
        _track.last = (_track.last.$1, s);
        if (controller.generation != _generation) _wake(); // a new map
        return;
      }
    }
    // An even playback time: updates arrive with some jitter, and played
    // back at their arrival times the car would speed up and slow down.
    // Follow the expected rhythm and lean a little towards the arrival
    // time. Any rate adapts, also a 1 Hz GNSS.
    double at = now;
    if (_track.isNotEmpty) {
      double previous = _track.last.$1;
      final double gap = now - previous;
      if (gap > 2000) {
        // After a pause (standing, a lost connection): move the last point
        // to where playback holds it now, so playback glides from it to the
        // new one over the delay instead of jumping most of the way at once
        // (or stepping back).
        final double before = _track.length > 1
            ? _track[_track.length - 2].$1
            : double.negativeInfinity;
        previous = math.max(now - _delayMs, before + 1);
        _track.last = (previous, _track.last.$2);
      } else {
        _gapMs = _gapMs * 0.9 + gap.clamp(30, 1500) * 0.1;
        at = math.min(now, 0.8 * (previous + _gapMs) + 0.2 * now);
      }
      at = math.max(at, previous + 1);
      // A jump (a new route, a lap restart far away): no gliding across.
      if (_metres(_track.last.$2, s) > 100) {
        _track.clear();
        _heading =
            null; // the camera turns at once, not round from the old place
      }
    }
    _track.add((at, s));
    // Keep what playback can still need.
    while (_track.length > 2 && _track[1].$1 < now - _delayMs - 2000) {
      _track.removeAt(0);
    }
    _wake();
  }

  static double _metres(VehicleState a, VehicleState b) {
    const double mPerDegLat = 111320;
    final double mPerDegLon = 111320 * math.cos(a.latitude * math.pi / 180);
    return math.sqrt(
      math.pow((a.latitude - b.latitude) * mPerDegLat, 2) +
          math.pow((a.longitude - b.longitude) * mPerDegLon, 2),
    );
  }

  /// Stops following until [resumeAfter] has passed without another call.
  void pause() {
    if (following.value) placedOnMap.value = false;
    following.value = false;
    // Keeps ticking: the marker stays on the vehicle while the map is moved
    // by hand (until resume, after resumeAfter at the latest).
    _wake();
    _resume?.cancel();
    _resume = Timer(resumeAfter, resume);
  }

  void resume() {
    _resume?.cancel();
    if (_tracked != null) controller.trackPoint(null, null);
    _tracked = null;
    vehicleOnMap.value = null;
    following.value = true;
    _wake();
  }

  void dispose() {
    _ticker.dispose();
    _resume?.cancel();
    following.dispose();
    vehicleOnScreen.dispose();
    markerTurn.dispose();
    vehicleOnMap.dispose();
    placedOnMap.dispose();
  }

  /// The position on the track at playback time [ms]: between the two
  /// reported points around it (straight, heading the shorter way round),
  /// so it never leaves the reported track; held at the newest point when
  /// playback catches up.
  VehicleState _at(double ms) {
    if (ms >= _track.last.$1) return _track.last.$2;
    if (ms <= _track.first.$1) return _track.first.$2;
    int i = _track.length - 2;
    while (i > 0 && _track[i].$1 > ms) {
      i--;
    }
    final (double t0, VehicleState from) = _track[i];
    final (double t1, VehicleState to) = _track[i + 1];
    final double t = ((ms - t0) / (t1 - t0)).clamp(0.0, 1.0);
    double dh = (to.heading - from.heading) % 360;
    if (dh > 180) dh -= 360;
    return to.copyWith(
      latitude: from.latitude + (to.latitude - from.latitude) * t,
      longitude: from.longitude + (to.longitude - from.longitude) * t,
      heading: (from.heading + dh * t) % 360,
      speed: from.speed + (to.speed - from.speed) * t,
    );
  }

  /// While the map is moved by hand: the map follows the vehicle's position
  /// on screen, and the marker goes where the map last showed it, turned by
  /// the vehicle's heading against the map's bearing.
  void _onFreeFrame() {
    if (!controller.isReady || !controller.canTrackPoints) {
      vehicleOnMap.value = null;
      placedOnMap.value = true;
      _ticker.stop();
      return;
    }
    final VehicleState s = _at(_nowMs - _delayMs);
    final (double, double) at = (s.latitude, s.longitude);
    if (at != _tracked || controller.generation != _trackedGeneration) {
      controller.trackPoint(s.latitude, s.longitude);
      _tracked = at;
      _trackedGeneration = controller.generation;
    }
    final TrackedPoint? p = controller.trackedPoint();
    // Not projected yet: the marker stays where it was.
    if (p == null || p.pending) return;
    vehicleOnMap.value = p.position;
    placedOnMap.value = true;
    // As while following: a flat turn only on flat views.
    double turn = (s.heading - p.bearing) % 360;
    if (turn > 180) turn -= 360;
    markerTurn.value = turn * ((60 - p.pitch) / 30).clamp(0.0, 1.0);
  }

  void _onFrame(Duration _) {
    if (_track.isEmpty) {
      _ticker.stop();
      return;
    }
    if (!following.value) {
      _onFreeFrame();
      return;
    }
    if (_settled) {
      _ticker.stop();
      return;
    }
    // Not ready: keep ticking until the map is there.
    if (!controller.isReady) return;
    _generation = controller.generation;
    if (_haze case final Color c when _hazeGeneration != _generation) {
      controller.setHaze(c, hazeDistance);
      _hazeGeneration = _generation;
    }
    if (_tunnelGeneration != _generation) {
      final DriveRoute? r = _tunnelRoute;
      controller.setTunnels(
        r == null ? const <List<(double, double)>>[] : _tunnelLines(r),
      );
      _tunnelGeneration = _generation;
    }
    final Duration now = _clock.elapsed;
    final double playAt = _nowMs - _delayMs;
    final VehicleState s = _at(playAt);
    // The camera turns smoothly after the road's heading: the eye sits far
    // behind the car, so each small step of the heading would otherwise
    // swing it sideways. The faster the car, the gentler its turns, so the
    // steadier the camera: 0.4 s standing, 1 s at 60 km/h.
    final double dt = ((now - _lastFrame).inMicroseconds / 1e6).clamp(0.0, 0.2);
    _lastFrame = now;
    // North up: the camera turns to north (gliding there after a switch)
    // and stays; the marker turns instead.
    final double headingGoal = _view.fixedNorth ? 0 : s.heading;
    final double tau = _view.fixedNorth
        ? 0.8
        : 0.4 + s.speed.clamp(0.0, 120.0) / 100;
    double dh = (headingGoal - (_heading ?? headingGoal)) % 360;
    if (dh > 180) dh -= 360;
    _heading =
        ((_heading ?? headingGoal) + dh * (1 - math.exp(-dt / tau))) % 360;
    // To another view: over about a second.
    final ViewGeometry goal = _view == MapView.immersive && _atTunnel(s)
        ? MapView.overview.geometry
        : _view.geometry;
    final bool arrived = _geometry.near(goal);
    _geometry = arrived ? goal : _geometry.lerp(goal, 1 - math.exp(-dt / 0.6));
    vehicleOnScreen.value = _geometry.vehicleY;
    // Flat views only: on a steep view a flat turn of the arrow reads
    // wrong, and the small lag of the camera would only make it wobble.
    double turn = (s.heading - _heading!) % 360;
    if (turn > 180) turn -= 360;
    markerTurn.value = turn * ((60 - _geometry.pitch) / 30).clamp(0.0, 1.0);
    // The distance factor: from closest at 20 km/h to farthest at 70.
    // A feeder may send the lamp's on/off rather than a steady signal:
    // count a turn as going on for 1.5 s after the signal goes off.
    if (s.indicatorLeft || s.indicatorRight || turnAhead) {
      _turnUntilMs = _nowMs + 1500;
    }
    final bool turning = _nowMs < _turnUntilMs;
    final double target = turning
        ? closest
        : closest +
              (farthest - closest) * ((s.speed - 20) / 50).clamp(0.0, 1.0);
    final double d0 = _distance ?? target;
    final double dd = target - d0;
    // Closer within about 1.5 s (before a turn), farther over 4 s.
    _distance = d0 + dd * (1 - math.exp(-dt / (dd < 0 ? 1.5 : 4)));
    if (playAt >= _track.last.$1 &&
        dh.abs() < 0.05 &&
        dd.abs() < 0.002 &&
        arrived) {
      _settled = true;
    }
    final double h = _heading! * math.pi / 180;
    const double mPerDegLat = 111320;
    final double mPerDegLon = 111320 * math.cos(s.latitude * math.pi / 180);
    (double, double) offset(double metres) => (
      s.latitude + metres * math.cos(h) / mPerDegLat,
      s.longitude + metres * math.sin(h) / mPerDegLon,
    );
    final double k = _distance!;
    final ViewGeometry g = _geometry;
    // The look point is ahead along the camera's heading, so the vehicle
    // stays on the screen's centre line in every view.
    final (double eyeLat, double eyeLon) = offset(-g.back * k);
    final (double lookLat, double lookLon) = offset(g.ahead * k);
    final bool done = controller.lookAt(
      eyeLatitude: eyeLat,
      eyeLongitude: eyeLon,
      eyeAltitude: g.up * k,
      targetLatitude: lookLat,
      targetLongitude: lookLon,
    );
    // An older native library: the plain camera, at a fixed distance.
    if (!done) {
      // The vehicle is at the centre there, whatever the view.
      vehicleOnScreen.value = 0.5;
      controller.jumpTo(
        followCamera(
          s.copyWith(heading: _heading),
          pitch: math.min(g.pitch, 58),
        ),
      );
    }
  }
}

/// The vehicle marker where [camera] shows the vehicle: at its place on
/// screen while following, and over the vehicle on the map while the map
/// is moved by hand (issue #61).
class VehicleOverlay extends StatelessWidget {
  const VehicleOverlay({super.key, required this.camera, this.size = 44});

  final DriverCamera camera;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) => ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            camera.following,
            camera.vehicleOnScreen,
            camera.vehicleOnMap,
            camera.placedOnMap,
            camera.markerTurn,
          ]),
          builder: (BuildContext context, _) {
            final Offset? at =
                camera.following.value || !camera.placedOnMap.value
                ? Offset(
                    c.maxWidth / 2,
                    c.maxHeight * camera.vehicleOnScreen.value,
                  )
                : camera.vehicleOnMap.value;
            if (at == null) return const SizedBox.shrink();
            return Stack(
              children: <Widget>[
                Positioned(
                  left: at.dx - size / 2,
                  top: at.dy - size / 2,
                  child: Transform.rotate(
                    angle: camera.markerTurn.value * math.pi / 180,
                    child: RepaintBoundary(child: VehicleMarker(size: size)),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A button that brings the camera back to the vehicle; shown while the
/// map is not following.
class FollowButton extends StatelessWidget {
  const FollowButton({super.key, required this.camera});

  final DriverCamera camera;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: camera.following,
      builder: (BuildContext context, bool following, _) => following
          ? const SizedBox.shrink()
          : FloatingActionButton.extended(
              onPressed: camera.resume,
              icon: const Icon(Icons.navigation),
              label: const Text('Follow'),
            ),
    );
  }
}

final Map<String, Future<String>> _drivingStyles = <String, Future<String>>{};

/// A calmer version of the style at [baseUrl] for driving: 3D buildings
/// (added if the style has none), no labels, and recoloured for [theme] if
/// given (OpenMapTiles styles; see themes.dart), with the land as an aerial
/// [photo] if wanted. Written to a new temporary file once per combination;
/// returns its file:// URL, or [baseUrl] itself if the style cannot be
/// loaded.
Future<String> drivingStyle(
  String baseUrl, {
  MapTheme? theme,
  bool photo = false,
}) => _drivingStyles.putIfAbsent(
  '$baseUrl ${theme?.name} $photo',
  () => _makeDrivingStyle(baseUrl, theme, photo),
);

Future<String> _makeDrivingStyle(
  String baseUrl,
  MapTheme? theme,
  bool photo,
) async {
  final HttpClient http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);
  // With an offline data folder, its style stands in for [baseUrl].
  String source = baseUrl;
  try {
    source = await baseStyle(baseUrl);
    final Uri base = Uri.parse(source);
    final String text = await readStyle(
      base,
      http,
    ).timeout(const Duration(seconds: 10));
    final Map<String, dynamic> style = jsonDecode(text) as Map<String, dynamic>;
    _absoluteUrls(style, base);
    useTiles(style);
    final List<dynamic> layers = style['layers'] as List<dynamic>;

    // The labels' font, for the route's stop names (route_view.dart).
    final List<dynamic>? font = layers
        .cast<Map<String, dynamic>>()
        .map((Map<String, dynamic> l) => l['layout']?['text-font'])
        .whereType<List<dynamic>>()
        .where((List<dynamic> f) => f.every((dynamic e) => e is String))
        .firstOrNull;

    // No labels: MapLibre draws them over 3D buildings, so from close
    // behind the car they show through walls.
    layers.removeWhere(
      (dynamic l) => (l as Map<String, dynamic>)['type'] == 'symbol',
    );

    // 3D buildings, below the labels.
    final bool has3d = layers.any(
      (dynamic l) => (l as Map<String, dynamic>)['type'] == 'fill-extrusion',
    );
    final Map<String, dynamic>? building = layers
        .cast<Map<String, dynamic>>()
        .where((Map<String, dynamic> l) => l['source-layer'] == 'building')
        .firstOrNull;
    if (!has3d && building != null) {
      final int at = layers.indexWhere(
        (dynamic l) => (l as Map<String, dynamic>)['type'] == 'symbol',
      );
      layers.insert(at < 0 ? layers.length : at, <String, dynamic>{
        'id': 'building-3d',
        'type': 'fill-extrusion',
        'source': building['source'],
        'source-layer': 'building',
        if (building['filter'] != null) 'filter': building['filter'],
        'minzoom': 14,
        'paint': <String, dynamic>{
          'fill-extrusion-color': '#33435c',
          'fill-extrusion-height': <dynamic>[
            'coalesce',
            <dynamic>['get', 'render_height'],
            <dynamic>['get', 'height'],
            10,
          ],
          'fill-extrusion-base': <dynamic>[
            'coalesce',
            <dynamic>['get', 'render_min_height'],
            <dynamic>['get', 'min_height'],
            0,
          ],
          'fill-extrusion-opacity': 0.9,
        },
      });
    }

    // 3D buildings from zoom 13, where the tiles start to carry them: at a
    // steep pitch, distant tiles load at a lower zoom (see the native
    // tile level of detail), and the skyline would vanish at 14.
    for (final Map<String, dynamic> l in layers.cast<Map<String, dynamic>>()) {
      if (l['type'] == 'fill-extrusion' && ((l['minzoom'] as num?) ?? 0) > 13) {
        l['minzoom'] = 13;
      }
    }

    usePlateauBuildings(style);
    if (theme != null) {
      applyTheme(
        style,
        theme,
        shadows:
            mapDrawsShadows &&
            Platform.environment['MAPLIBRE_IVI_SHADOWS'] != '0',
      );
    }
    addHillshade(style, theme: theme);
    // The model layer doesn't lift its models onto the terrain yet: trees
    // would stand at sea level, inside the hills.
    final bool terrain = mapDrawsTerrain && addTerrain(style);
    if (photo) addAerialPhoto(style, theme: theme);
    if (mapDrawsModels && !terrain) addTrees(style, theme: theme);
    addRouteLayers(style, font: font);

    // A new file each time: nothing else can be writing it or have made it.
    final Directory dir = await Directory.systemTemp.createTemp(
      'maplibre-ivi-driving-',
    );
    final File file = File('${dir.path}/style.json');
    await file.writeAsString(jsonEncode(style), flush: true);
    return Uri.file(file.path).toString();
  } catch (e) {
    _drivingStyles.remove(
      '$baseUrl ${theme?.name} $photo',
    ); // try again next time
    // With a data folder whose style can't be read, stay offline: a blank
    // map, not the online one.
    if (offlineData != null && source == baseUrl) {
      debugPrint('driving style: $e; offline data unreadable, blank map');
      return blankStyle();
    }
    debugPrint('driving style: $e; using $source');
    return source;
  } finally {
    http.close(force: true);
  }
}

/// Makes the style's relative URLs absolute, since it is loaded from a file.
/// Plain string joins where URLs hold {placeholders}, which Uri would encode.
void _absoluteUrls(Map<String, dynamic> style, Uri base) {
  String abs(String url) {
    if (url.contains('://')) return url;
    final String prefix = base.resolve('.').toString();
    if (url.startsWith('/')) return '${base.origin}$url';
    return '$prefix$url';
  }

  for (final String key in <String>['sprite', 'glyphs']) {
    if (style[key] is String) style[key] = abs(style[key] as String);
  }
  final Object? sources = style['sources'];
  if (sources is Map<String, dynamic>) {
    for (final Object? source in sources.values) {
      if (source is! Map<String, dynamic>) continue;
      if (source['url'] is String) source['url'] = abs(source['url'] as String);
      if (source['data'] is String) {
        source['data'] = abs(source['data'] as String);
      }
      if (source['tiles'] is List<dynamic>) {
        source['tiles'] = <String>[
          for (final Object? t in source['tiles'] as List<dynamic>)
            abs(t! as String),
        ];
      }
    }
  }
}

/// A turn signal arrow that blinks while [on] is true.
class TurnSignal extends StatefulWidget {
  const TurnSignal({super.key, required this.on, required this.right});

  final ValueListenable<bool> on;
  final bool right;

  @override
  State<TurnSignal> createState() => _TurnSignalState();
}

class _TurnSignalState extends State<TurnSignal> {
  Timer? _timer;
  bool _lit = false;

  @override
  void initState() {
    super.initState();
    widget.on.addListener(_changed);
    _changed();
  }

  @override
  void didUpdateWidget(TurnSignal old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) {
      old.on.removeListener(_changed);
      widget.on.addListener(_changed);
      _changed();
    }
  }

  void _changed() {
    if (widget.on.value && _timer == null) {
      setState(() => _lit = true);
      // About 85 flashes a minute, as real turn signals.
      _timer = Timer.periodic(const Duration(milliseconds: 350), (_) {
        if (mounted) setState(() => _lit = !_lit);
      });
    } else if (!widget.on.value && _timer != null) {
      _timer!.cancel();
      _timer = null;
      setState(() => _lit = false);
    }
  }

  @override
  void dispose() {
    widget.on.removeListener(_changed);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Transform.flip(
      flipX: !widget.right,
      child: Icon(
        Icons.forward,
        size: 64,
        color: _lit ? const Color(0xFF3DDC84) : const Color(0xFF1B2A22),
      ),
    );
  }
}

/// Heading-up camera on the vehicle.
MapCamera followCamera(
  VehicleState s, {
  double zoom = 17.2,
  double pitch = 58,
}) {
  return MapCamera(
    latitude: s.latitude,
    longitude: s.longitude,
    zoom: zoom,
    bearing: s.heading,
    pitch: pitch,
  );
}

/// The own vehicle: an arrow pointing up, drawn over the map's centre.
class VehicleMarker extends StatelessWidget {
  const VehicleMarker({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: Size.square(size), painter: _ArrowPainter());
  }
}

class _ArrowPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Path arrow = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(size.width / 2, size.height * 0.72)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawShadow(arrow, Colors.black, 6, false);
    canvas.drawPath(arrow, Paint()..color = const Color(0xFF2E9BFF));
    canvas.drawPath(
      arrow,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
