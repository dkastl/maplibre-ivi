// A route line in metres: distances along it, points and headings at a
// distance, its turns, and where a position lies on it.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:math' as math;

/// A turn of a route: a crossing or corner where the road turns by more
/// than 45° within 40 m (not a gentle bend).
class RouteTurn {
  const RouteTurn({
    required this.from,
    required this.to,
    required this.right,
    required this.angle,
  });

  /// Where a driver signals: from 40 m before the corner (metres along the
  /// route) to 10 m after it.
  final double from, to;

  /// Whether it turns right.
  final bool right;

  /// How far it turns, in degrees (always positive).
  final double angle;

  /// The corner itself, metres along the route.
  double get corner => from + 40;
}

/// Where a position lies on a route line.
class RouteMatch {
  const RouteMatch({required this.along, required this.distance});

  /// Metres along the route.
  final double along;

  /// Metres from the line.
  final double distance;
}

/// A route as a line in metres east and north of its first point: a loop
/// (the end meets the start, and distances wrap round) or an open line
/// from a first to a last place.
class RouteLine {
  RouteLine(List<(double, double)> points, {this.loop = true})
    : _lat0 = points.first.$1,
      _lon0 = points.first.$2,
      _mPerDegLon = 111320 * math.cos(points.first.$1 * math.pi / 180) {
    xy = <(double, double)>[
      for (final (double lat, double lon) in points) toXY(lat, lon),
    ];
    cum = <double>[0];
    for (int i = 1; i < xy.length; i++) {
      cum.add(cum.last + _dist(xy[i - 1], xy[i]));
    }
    length = cum.last;
  }

  /// Whether the line is a loop. On an open line, distances stop at its
  /// ends, and nothing lies beyond them.
  final bool loop;

  static const double _mPerDegLat = 111320;
  final double _lat0, _lon0, _mPerDegLon;

  /// The points, metres east and north of the first one.
  late final List<(double, double)> xy;

  /// The distance along the line at each point, metres.
  late final List<double> cum;
  late final double length;

  (double, double) toXY(double latitude, double longitude) =>
      ((longitude - _lon0) * _mPerDegLon, (latitude - _lat0) * _mPerDegLat);

  /// Latitude and longitude of a point in metres.
  (double, double) toLatLon(double x, double y) =>
      (_lat0 + y / _mPerDegLat, _lon0 + x / _mPerDegLon);

  /// Metres from [from] forward to [to]: round a loop always 0 or more; on
  /// an open line negative when [to] lies behind.
  double forward(double from, double to) =>
      loop ? (to - from) % length : to - from;

  /// Point at distance [s], metres (wraps around a loop; on an open line
  /// held at its ends).
  (double, double) pointAt(double s) {
    s = loop ? s % length : s.clamp(0.0, length);
    int lo = 0, hi = cum.length - 1;
    while (hi - lo > 1) {
      final int mid = (lo + hi) >> 1;
      if (cum[mid] <= s) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final double seg = cum[hi] - cum[lo];
    final double t = seg > 0 ? (s - cum[lo]) / seg : 0;
    return (
      xy[lo].$1 + (xy[hi].$1 - xy[lo].$1) * t,
      xy[lo].$2 + (xy[hi].$2 - xy[lo].$2) * t,
    );
  }

  /// Compass heading in radians (clockwise from north) from s - half to
  /// s + half.
  /// Near the ends of an open line the stretch moves inside the line.
  double headingAt(double s, [double half = 6]) {
    double a = s - half, b = s + half;
    if (!loop) {
      a = a.clamp(0.0, math.max(0.0, length - 2 * half));
      b = math.min(a + 2 * half, length);
    }
    final (double x0, double y0) = pointAt(a);
    final (double x1, double y1) = pointAt(b);
    return math.atan2(x1 - x0, y1 - y0);
  }

  /// The line from [from] to [to] metres (wrapping around a loop; cut at
  /// the ends of an open line), as latitude and longitude.
  List<(double, double)> slice(double from, double to) {
    if (!loop) {
      from = from.clamp(0.0, length);
      to = to.clamp(0.0, length);
    }
    final List<(double, double)> out = <(double, double)>[
      toLatLon(pointAt(from).$1, pointAt(from).$2),
    ];
    if (to <= from) return out;
    // The points in between, lap by lap.
    final double lap0 = (from / length).floorToDouble() * length;
    for (double lap = lap0; lap < to; lap += length) {
      for (int i = 0; i < cum.length; i++) {
        final double s = lap + cum[i];
        if (s <= from) continue;
        if (s >= to) break;
        out.add(toLatLon(xy[i].$1, xy[i].$2));
      }
    }
    final (double x, double y) = pointAt(to);
    out.add(toLatLon(x, y));
    return out;
  }

  /// Where the point ([x], [y]) in metres lies on the line: the nearest
  /// place, among those going the same way as [heading] (compass degrees)
  /// if given. With [near] (metres along, the last known place), places
  /// close ahead of it win over equally near ones elsewhere, as where the
  /// route passes the same street twice.
  RouteMatch match(double x, double y, {double? heading, double? near}) {
    RouteMatch? best;
    double bestScore = double.infinity;
    for (int i = 0; i < xy.length - 1; i++) {
      final (double ax, double ay) = xy[i];
      final (double bx, double by) = xy[i + 1];
      final double dx = bx - ax, dy = by - ay;
      final double len2 = dx * dx + dy * dy;
      if (len2 == 0) continue;
      final double t = (((x - ax) * dx + (y - ay) * dy) / len2).clamp(0.0, 1.0);
      final double px = ax + dx * t, py = ay + dy * t;
      final double d = math.sqrt((x - px) * (x - px) + (y - py) * (y - py));
      double score = d;
      if (heading != null) {
        final double h = math.atan2(dx, dy) * 180 / math.pi;
        if (angleDegrees(h, heading).abs() > 100) score += 1000;
      }
      final double along = cum[i] + math.sqrt(len2) * t;
      if (near != null) {
        // Metres ahead of the last place (round a loop).
        double ahead = forward(near, along);
        if (loop && ahead > length - 30) {
          ahead -= length; // a little back is fine
        } else if (!loop && near > length - 30 && along < 60) {
          // At the end of an open line the same trip may start again, from
          // a start close to the end (another bay of the same terminal).
          ahead = 0;
        }
        if (ahead < -30 || ahead > 300) score += 60;
      }
      if (score < bestScore) {
        bestScore = score;
        best = RouteMatch(along: along, distance: d);
      }
    }
    return best ?? const RouteMatch(along: 0, distance: double.infinity);
  }

  /// The turns of the line, in order. The signal starts 40 m before the
  /// turn and stops when it is done.
  List<RouteTurn> findTurns() {
    const double threshold = 45 * math.pi / 180;
    final List<RouteTurn> turns = <RouteTurn>[];
    double? first, last;
    bool side = false;
    void finish() {
      // Detection sees a corner about 20 m early (its window reaches 20 m
      // ahead) and about 20 m late: on 40 m before it, off 10 m after it.
      if (first != null) {
        final double from = first! - 20;
        final double corner = from + 40;
        final double angle = _angleDiff(
          headingAt(math.max(corner + 30, last! + 10), 10),
          headingAt(corner - 30, 10),
        ).abs();
        turns.add(
          RouteTurn(
            from: from,
            to: last - 10,
            right: side,
            angle: angle * 180 / math.pi,
          ),
        );
      }
      first = null;
    }

    for (double s = 0; s < length; s += 2) {
      final double turn = _angleDiff(
        headingAt(s + 20, 10),
        headingAt(s - 20, 10),
      );
      if (turn.abs() <= threshold) continue;
      final bool isRight = turn > 0;
      if (first != null && isRight == side && s - last! <= 30) {
        last = s;
      } else {
        finish();
        first = s;
        last = s;
        side = isRight;
      }
    }
    finish();
    return turns;
  }

  static double _dist((double, double) a, (double, double) b) =>
      math.sqrt(math.pow(b.$1 - a.$1, 2) + math.pow(b.$2 - a.$2, 2));

  static double _angleDiff(double a, double b) {
    double d = a - b;
    while (d > math.pi) {
      d -= 2 * math.pi;
    }
    while (d < -math.pi) {
      d += 2 * math.pi;
    }
    return d;
  }

  /// a - b in degrees, between -180 and 180.
  static double angleDegrees(double a, double b) {
    double d = (a - b) % 360;
    if (d > 180) d -= 360;
    return d;
  }
}
