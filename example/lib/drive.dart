// Where the demo's vehicle comes from, and how the map follows it.
//
// With KUKSA_ADDRESS set (for example 127.0.0.1:55555) the demo reads the
// vehicle signals from a KUKSA.val databroker, as an app in an AGL car does;
// run tools/drive-feeder.sh to feed a simulated drive into it. Without it,
// the same simulated drive runs inside the app.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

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
