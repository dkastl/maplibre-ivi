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

import 'themes.dart';

const String driveRouteAsset = 'assets/routes/imperial-palace-loop.geojson';

/// The vehicle signal source for this run; see the file comment.
Future<VehicleSignals> openVehicleSignals() async {
  final String? address = Platform.environment['KUKSA_ADDRESS'];
  if (address != null && address.isNotEmpty) {
    return KuksaVehicleSignals(address);
  }
  final String geojson = await rootBundle.loadString(driveRouteAsset);
  return RouteDrive(DriveRoute.fromGeoJson(geojson));
}

/// A chase camera close behind the vehicle, moved on every screen frame.
///
/// Positions arrive several times a second (10 from the feeder, 20 from the
/// built-in drive). The camera glides from where it is
/// to the newest position over the time the last gap took, so it is one
/// update behind but never jumps. The eye sits [back] metres behind the car
/// and [up] metres above it, looking at the road [ahead] metres in front:
/// above the street the car came along, not swinging through buildings.
///
/// Panning, zooming or turning the map pauses following ([following] turns
/// false); it resumes after [resumeAfter] without gestures, or with
/// [resume].
class DriverCamera {
  DriverCamera(
    this.controller, {
    this.back = 40,
    this.up = 16,
    this.ahead = 50,
    this.resumeAfter = const Duration(seconds: 15),
  }) {
    // Runs only while the camera has somewhere to go (see _wake).
    _ticker = Ticker(_onFrame);
  }

  final MapLibreMapController controller;
  final double back, up, ahead;
  final Duration resumeAfter;

  /// Whether the camera follows the vehicle right now.
  final ValueNotifier<bool> following = ValueNotifier<bool>(true);

  /// Where the vehicle appears on screen: 0 is the top of the map, 1 the
  /// bottom; it is always centred left to right.
  double get vehicleY {
    final double below =
        math.atan2(up, back) - math.atan2(up, back + ahead); // radians
    // MapLibre's vertical field of view is 36.87°: tan(half) = 1/3.
    return 0.5 + 1.5 * math.tan(below);
  }

  late final Ticker _ticker;
  final Stopwatch _clock = Stopwatch()..start();
  VehicleState? _from, _to;
  Duration _toAt = Duration.zero;
  double _gapMs = 100; // smoothed time between updates
  Timer? _resume;
  bool _settled = false; // the camera already shows _to
  int _generation = -1; // the map the camera was placed on
  double? _heading; // the camera's own heading, smoothed over time
  Duration _lastFrame = Duration.zero;

  void _wake() {
    _settled = false;
    if (!_ticker.isActive) _ticker.start();
  }

  void update(VehicleState s) {
    final Duration now = _clock.elapsed;
    final VehicleState? to = _to;
    if (to != null &&
        to.latitude == s.latitude &&
        to.longitude == s.longitude &&
        to.heading == s.heading) {
      _to = s; // no move (standing, or other signals changed): no new leg
      if (controller.generation != _generation) _wake(); // a new map
      return;
    }
    if (to == null) {
      _from = s;
    } else {
      _from = _at(now);
      final double gap = (now - _toAt).inMicroseconds / 1000;
      _gapMs = (_gapMs * 0.7 + gap.clamp(30, 500) * 0.3);
    }
    _to = s;
    _toAt = now;
    _wake();
  }

  /// Stops following until [resumeAfter] has passed without another call.
  void pause() {
    following.value = false;
    _ticker.stop();
    _resume?.cancel();
    _resume = Timer(resumeAfter, resume);
  }

  void resume() {
    _resume?.cancel();
    following.value = true;
    _wake();
  }

  void dispose() {
    _ticker.dispose();
    _resume?.cancel();
    following.dispose();
  }

  /// The interpolated position at [now]: lat/lon straight, heading the
  /// shorter way round.
  VehicleState _at(Duration now) {
    final VehicleState from = _from!, to = _to!;
    final double t = ((now - _toAt).inMicroseconds / 1000 / _gapMs).clamp(
      0.0,
      1.0,
    );
    double dh = (to.heading - from.heading) % 360;
    if (dh > 180) dh -= 360;
    return to.copyWith(
      latitude: from.latitude + (to.latitude - from.latitude) * t,
      longitude: from.longitude + (to.longitude - from.longitude) * t,
      heading: (from.heading + dh * t) % 360,
    );
  }

  void _onFrame(Duration _) {
    if (_to == null || !following.value || _settled) {
      _ticker.stop();
      return;
    }
    // Not ready: keep ticking until the map is there.
    if (!controller.isReady) return;
    _generation = controller.generation;
    final Duration now = _clock.elapsed;
    final VehicleState s = _at(now);
    // The camera turns smoothly after the road's heading (time constant
    // 0.5 s): the eye sits far behind the car, so each small step of the
    // heading would otherwise swing it sideways and the road would slide
    // under the car.
    final double dt = ((now - _lastFrame).inMicroseconds / 1e6).clamp(0.0, 0.2);
    _lastFrame = now;
    double dh = (s.heading - (_heading ?? s.heading)) % 360;
    if (dh > 180) dh -= 360;
    _heading = ((_heading ?? s.heading) + dh * (1 - math.exp(-dt / 0.5))) % 360;
    if ((now - _toAt).inMicroseconds / 1000 >= _gapMs && dh.abs() < 0.05) {
      _settled = true;
    }
    final double h = _heading! * math.pi / 180;
    const double mPerDegLat = 111320;
    final double mPerDegLon = 111320 * math.cos(s.latitude * math.pi / 180);
    (double, double) offset(double metres) => (
      s.latitude + metres * math.cos(h) / mPerDegLat,
      s.longitude + metres * math.sin(h) / mPerDegLon,
    );
    final (double eyeLat, double eyeLon) = offset(-back);
    final (double lookLat, double lookLon) = offset(ahead);
    final bool done = controller.lookAt(
      eyeLatitude: eyeLat,
      eyeLongitude: eyeLon,
      eyeAltitude: up,
      targetLatitude: lookLat,
      targetLongitude: lookLon,
    );
    // An older native library: the plain camera.
    if (!done) controller.jumpTo(followCamera(s.copyWith(heading: _heading)));
  }
}

/// The vehicle marker where [camera] shows the vehicle, while following.
class VehicleOverlay extends StatelessWidget {
  const VehicleOverlay({super.key, required this.camera, this.size = 44});

  final DriverCamera camera;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<bool>(
        valueListenable: camera.following,
        builder: (BuildContext context, bool following, _) {
          if (!following) return const SizedBox.shrink();
          return LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) => Stack(
              children: <Widget>[
                Positioned(
                  left: (c.maxWidth - size) / 2,
                  top: c.maxHeight * camera.vehicleY - size / 2,
                  child: VehicleMarker(size: size),
                ),
              ],
            ),
          );
        },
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
/// given (OpenMapTiles styles; see themes.dart). Written to a new temporary
/// file once per style and theme; returns its file:// URL, or [baseUrl]
/// itself if the style cannot be loaded.
Future<String> drivingStyle(String baseUrl, {MapTheme? theme}) =>
    _drivingStyles.putIfAbsent(
      '$baseUrl ${theme?.name}',
      () => _makeDrivingStyle(baseUrl, theme),
    );

Future<String> _makeDrivingStyle(String baseUrl, MapTheme? theme) async {
  final HttpClient http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);
  try {
    final Uri base = Uri.parse(baseUrl);
    final String text = await () async {
      final HttpClientResponse res = await (await http.getUrl(base)).close();
      if (res.statusCode != 200) throw HttpException('${res.statusCode}');
      return res.transform(utf8.decoder).join();
    }().timeout(const Duration(seconds: 10));
    final Map<String, dynamic> style = jsonDecode(text) as Map<String, dynamic>;
    _absoluteUrls(style, base);
    final List<dynamic> layers = style['layers'] as List<dynamic>;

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

    if (theme != null) applyTheme(style, theme);

    // A new file each time: nothing else can be writing it or have made it.
    final Directory dir = await Directory.systemTemp.createTemp(
      'maplibre-ivi-driving-',
    );
    final File file = File('${dir.path}/style.json');
    await file.writeAsString(jsonEncode(style), flush: true);
    return Uri.file(file.path).toString();
  } catch (e) {
    debugPrint('driving style: $e; using $baseUrl');
    _drivingStyles.remove('$baseUrl ${theme?.name}'); // try again next time
    return baseUrl;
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
