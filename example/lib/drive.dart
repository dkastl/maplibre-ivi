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

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_ivi/maplibre_ivi.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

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

/// Moves the map camera with the vehicle. Each move lasts as long as the gap
/// since the previous one, so the camera arrives just as the next position
/// comes in and the motion is continuous rather than stop-and-go.
class CameraFollower {
  CameraFollower(this.controller);

  final MapLibreMapController controller;
  final Stopwatch _since = Stopwatch()..start();
  bool _placed = false;

  void update(VehicleState s) {
    if (!controller.isReady) return;
    final int gap = _since.elapsedMilliseconds;
    if (_placed && gap < 80) return; // at most about 12 moves a second
    _since.reset();
    if (!_placed) {
      controller.jumpTo(followCamera(s));
      _placed = true;
      return;
    }
    controller.easeTo(
      followCamera(s),
      Duration(milliseconds: gap.clamp(80, 300)),
    );
  }
}

/// A calmer version of the style at [baseUrl] for driving: 3D buildings
/// (added if the style has none), and of the labels only the names of
/// larger roads. Written to a temporary file; returns its file:// URL, or
/// [baseUrl] itself if the style cannot be loaded.
Future<String> drivingStyle(String baseUrl) async {
  try {
    final HttpClient http = HttpClient();
    final HttpClientResponse res = await (await http.getUrl(
      Uri.parse(baseUrl),
    )).close().timeout(const Duration(seconds: 10));
    final String text = await res.transform(utf8.decoder).join();
    http.close();
    if (res.statusCode != 200) return baseUrl;
    final Map<String, dynamic> style = jsonDecode(text) as Map<String, dynamic>;
    final List<dynamic> layers = style['layers'] as List<dynamic>;

    // Labels: keep road names, but not of paths and minor streets.
    layers.removeWhere((dynamic l) {
      final Map<String, dynamic> layer = l as Map<String, dynamic>;
      if (layer['type'] != 'symbol') return false;
      final String id = layer['id'] as String;
      return layer['source-layer'] != 'transportation_name' ||
          id.contains('path') ||
          id.contains('minor') ||
          id.contains('shield') ||
          id.contains('ref');
    });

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
        'minzoom': 14,
        'paint': <String, dynamic>{
          'fill-extrusion-color': '#33435c',
          'fill-extrusion-height': <dynamic>['get', 'render_height'],
          'fill-extrusion-base': <dynamic>['get', 'render_min_height'],
          'fill-extrusion-opacity': 0.9,
        },
      });
    }

    final File file = File(
      '${Directory.systemTemp.path}/maplibre-ivi-driving-'
      '${baseUrl.hashCode.toUnsigned(32).toRadixString(16)}.json',
    );
    await file.writeAsString(jsonEncode(style));
    return Uri.file(file.path).toString();
  } catch (e) {
    debugPrint('driving style: $e; using $baseUrl');
    return baseUrl;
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

  void _changed() {
    if (widget.on.value && _timer == null) {
      setState(() => _lit = true);
      // About 85 flashes a minute, as real turn signals.
      _timer = Timer.periodic(const Duration(milliseconds: 350), (_) {
        setState(() => _lit = !_lit);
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
