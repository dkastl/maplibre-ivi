// Where the vehicle is on its route, and what comes next: the next turn and
// the next stop.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'route_drive.dart';
import 'route_line.dart';
import 'state.dart';

/// The vehicle's progress along its route at one moment.
class RouteProgress {
  const RouteProgress({
    required this.along,
    required this.offRoute,
    this.nextTurn,
    this.toTurn,
    this.nextStop,
    this.nextStopIndex,
    this.toStop,
    this.atStop = false,
  });

  /// Metres along the route.
  final double along;

  /// Metres from the route line. Above [RouteGuide.offRouteAfter] the
  /// vehicle has left the route, and nothing comes next.
  final double offRoute;

  final RouteTurn? nextTurn;

  /// Metres to the next turn's corner.
  final double? toTurn;

  final RouteStop? nextStop;

  /// The next stop's place in [DriveRoute.stops].
  final int? nextStopIndex;

  /// Metres to the next stop; about 0 while standing at it.
  final double? toStop;

  /// Standing at the next stop.
  final bool atStop;
}

/// Follows a vehicle along a [DriveRoute]: matches each position to the
/// route and finds the next turn and the next stop. Round a loop something
/// always comes next; at the end of an open route nothing does.
class RouteGuide {
  RouteGuide(this.route) : turns = route.line.findTurns();

  final DriveRoute route;
  final List<RouteTurn> turns;

  /// Metres from the route line after which the vehicle counts as off the
  /// route.
  static const double offRouteAfter = 40;

  /// A stop stays the next one until the vehicle is this far past it, so it
  /// doesn't switch while the vehicle stands at it a little beyond the
  /// sign.
  static const double _stopPassedAfter = 12;

  double? _along;

  RouteLine get _line => route.line;

  /// The progress at [s]. Call it with each new position, in order: it uses
  /// the last place to tell apart parts of the route that are close
  /// together.
  RouteProgress update(VehicleState s) {
    final (double x, double y) = _line.toXY(s.latitude, s.longitude);
    final RouteMatch m = _line.match(
      x,
      y,
      heading: s.speed > 3 ? s.heading : null,
      near: _along,
    );
    if (m.distance > offRouteAfter) {
      _along = null;
      return RouteProgress(along: m.along, offRoute: m.distance);
    }
    _along = m.along;
    final double length = _line.length;

    // The first one ahead, or just behind (within [passed] metres).
    (int, double)? next(Iterable<double> places, double passed) {
      (int, double)? best;
      int i = 0;
      for (final double at in places) {
        final double d = _line.loop
            ? (at - m.along + passed) % length - passed
            : at - m.along;
        if (d >= -passed && (best == null || d < best.$2)) best = (i, d);
        i++;
      }
      return best;
    }

    // A turn just passed is not shown any more: the next one is.
    final (int, double)? turn = next(turns.map((RouteTurn t) => t.corner), 0);
    // A stop stays the next one while the vehicle stands at it a little
    // past the sign; once it drives on, the following stop is next.
    final Iterable<double> stopPlaces = route.stops.map(
      (RouteStop r) => r.along,
    );
    (int, double)? stop = next(stopPlaces, _stopPassedAfter);
    if (stop != null && stop.$2 < 0 && s.speed >= 3) stop = next(stopPlaces, 0);
    final double? toStop = stop == null ? null : stop.$2.clamp(0.0, length);
    return RouteProgress(
      along: m.along,
      offRoute: m.distance,
      nextTurn: turn == null ? null : turns[turn.$1],
      toTurn: turn == null ? null : turn.$2.clamp(0.0, length),
      nextStop: stop == null ? null : route.stops[stop.$1],
      nextStopIndex: stop?.$1,
      toStop: toStop,
      atStop:
          toStop != null && stop!.$2.abs() < _stopPassedAfter && s.speed < 3,
    );
  }
}
