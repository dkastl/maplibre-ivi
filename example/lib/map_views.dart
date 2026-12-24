// Map views while driving: where the camera sits relative to the vehicle.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Where the camera's eye sits, in metres from the vehicle: [back] behind
/// it (ahead of it if negative) and [up] above the road, looking at a
/// point [ahead] of it. The distances scale together with speed (see
/// DriverCamera).
class ViewGeometry {
  const ViewGeometry({
    required this.back,
    required this.up,
    required this.ahead,
  });

  final double back, up, ahead;

  /// Where the vehicle appears on screen: 0 is the top of the map, 1 the
  /// bottom; it is always centred left to right.
  double get vehicleY {
    final double below =
        math.atan2(up, back) - math.atan2(up, back + ahead); // radians
    // MapLibre's vertical field of view is 36.87°: tan(half) = 1/3.
    return 0.5 + 1.5 * math.tan(below);
  }

  /// The tilt at the point looked at, in degrees from straight down.
  double get pitch => math.atan2(back + ahead, up) * 180 / math.pi;

  /// Part of the way, [t] from 0 to 1, from this to [to].
  ViewGeometry lerp(ViewGeometry to, double t) => ViewGeometry(
    back: back + (to.back - back) * t,
    up: up + (to.up - up) * t,
    ahead: ahead + (to.ahead - ahead) * t,
  );

  /// Close enough to [other] to stop moving: within 0.5 % (at least
  /// 5 cm), so a long glide ends in about three seconds.
  bool near(ViewGeometry other) {
    bool close(double a, double b) =>
        (a - b).abs() < math.max(0.05, 0.005 * math.max(a.abs(), b.abs()));
    return close(back, other.back) &&
        close(up, other.up) &&
        close(ahead, other.ahead);
  }
}

/// The map views of the centre display while driving (issue #52). Each
/// tap of the switcher goes to the [next] one; the camera glides there.
enum MapView {
  /// Low behind the car, looking far ahead.
  immersive(
    'Immersive',
    Icons.view_in_ar,
    ViewGeometry(back: 40, up: 16, ahead: 50),
  ),

  /// Higher up and about 45° tilted: more of the area around.
  overview(
    'Overview',
    Icons.terrain,
    ViewGeometry(back: 220, up: 280, ahead: 60),
  ),

  /// Flat, turning with the vehicle's heading. The eye is above a point
  /// 100 m ahead of the vehicle, so the vehicle sits low on the screen
  /// (about 71 %) and more of the road ahead shows (issue #59); half a
  /// metre behind that point, so that the map knows which way is up.
  headingUp(
    '2D, heading up',
    Icons.navigation,
    ViewGeometry(back: -99.5, up: 700, ahead: 100),
  ),

  /// Flat, north at the top; the vehicle marker turns instead.
  northUp(
    '2D, north up',
    Icons.explore,
    ViewGeometry(back: 0.5, up: 700, ahead: 0),
    fixedNorth: true,
  );

  const MapView(
    this.label,
    this.icon,
    this.geometry, {
    this.fixedNorth = false,
  });

  final String label;
  final IconData icon;
  final ViewGeometry geometry;

  /// North stays at the top; the camera does not turn with the vehicle.
  final bool fixedNorth;

  /// Seen from straight above: the 2D views.
  bool get flat => geometry.pitch < 10;

  MapView get next => values[(index + 1) % values.length];

  /// The view named by MAPLIBRE_IVI_VIEW (immersive, overview, headingUp,
  /// northUp), else [fallback].
  static MapView fromEnvironment(MapView fallback) {
    final String? name = Platform.environment['MAPLIBRE_IVI_VIEW'];
    return values.where((MapView v) => v.name == name).firstOrNull ?? fallback;
  }
}

/// Switches the land between the drawn map and an aerial photo. Like the
/// view and theme buttons, it shows what the map shows now.
class PhotoButton extends StatelessWidget {
  const PhotoButton({
    super.key,
    required this.photo,
    required this.onPressed,
    this.driving = true,
    this.iconSize,
    this.color,
  });

  final bool photo;

  /// Whether the map follows the choice now, or only once the drive starts.
  final bool driving;
  final VoidCallback onPressed;
  final double? iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip:
        '${driving ? '' : 'While driving: '}'
        '${photo ? 'aerial photo; tap for the drawn map' : 'drawn map; tap for the aerial photo'}',
    onPressed: onPressed,
    iconSize: iconSize,
    color: color,
    icon: Icon(photo ? Icons.satellite_alt : Icons.map),
  );
}

/// The credit for the map data, small; wraps where it is too long for the
/// line. Over the dark [photo] it is light, with a shadow.
class MapCredit extends StatelessWidget {
  const MapCredit(
    this.text, {
    super.key,
    this.photo = false,
    required this.color,
    this.textAlign = TextAlign.center,
  });

  final String text;
  final bool photo;
  final Color color;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: textAlign,
    style: TextStyle(
      fontSize: photo ? 10 : 11,
      height: photo ? 1.2 : null,
      color: photo ? Colors.white.withValues(alpha: 0.85) : color,
      shadows: photo
          ? const <Shadow>[Shadow(blurRadius: 3), Shadow(blurRadius: 3)]
          : null,
    ),
  );
}
