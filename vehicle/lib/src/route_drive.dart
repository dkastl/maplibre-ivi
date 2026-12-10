// A simulated drive along a route: speeds up, slows down for bends, stops
// briefly at the start of each lap, and loops.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'state.dart';

/// A route as a line of (latitude, longitude) points.
class DriveRoute {
  DriveRoute(List<(double, double)> points) : _points = _closeLoop(points) {
    if (points.length < 2) {
      throw ArgumentError('a route needs at least two points');
    }
    // The drive loops: the end must meet the start, or the car would jump.
    final (double lat0, double lon0) = points.first;
    final (double lat1, double lon1) = points.last;
    final double dy = (lat1 - lat0) * 111320;
    final double dx = (lon1 - lon0) * 111320 * math.cos(lat0 * math.pi / 180);
    if (dx * dx + dy * dy > 20 * 20) {
      throw ArgumentError(
        'a route must be a loop: its end is more than 20 m '
        'from its start',
      );
    }
  }

  /// Reads the first LineString of a GeoJSON FeatureCollection, Feature or
  /// geometry.
  factory DriveRoute.fromGeoJson(String text) {
    Object? node = jsonDecode(text);
    while (node is Map<String, dynamic>) {
      switch (node['type']) {
        case 'FeatureCollection':
          node = (node['features'] as List<dynamic>).first;
        case 'Feature':
          node = node['geometry'];
        case 'LineString':
          final List<(double, double)> points = <(double, double)>[
            for (final dynamic c in node['coordinates'] as List<dynamic>)
              ((c[1] as num).toDouble(), (c[0] as num).toDouble()),
          ];
          return DriveRoute(points);
        default:
          throw FormatException('no LineString in GeoJSON: ${node['type']}');
      }
    }
    throw const FormatException('not a GeoJSON object');
  }

  final List<(double, double)> _points;

  /// Ends the line exactly at its start, so the car doesn't jump the gap.
  static List<(double, double)> _closeLoop(List<(double, double)> p) {
    if (p.length < 2 || p.first == p.last) return p;
    return <(double, double)>[...p, p.first];
  }

  List<(double, double)> get points => _points;
}

/// Simulates a car driving [route] (a closed loop) again and again.
///
/// The speed follows a profile computed once: at most [cruiseSpeed], slower
/// in bends (lateral acceleration [maxLateral]), braking and accelerating at
/// realistic rates, and a stop of [stopSeconds] at the start of each lap.
class RouteDrive implements VehicleSignals {
  RouteDrive(
    this.route, {
    this.cruiseSpeed = 45,
    this.maxLateral = 1.8,
    this.maxAccel = 1.2,
    this.maxBrake = 1.6,
    this.stopSeconds = 4,
    this.tick = const Duration(milliseconds: 50),
    this.timeScale = 1,
  }) {
    _prepare();
  }

  final DriveRoute route;

  /// km/h on straight roads.
  final double cruiseSpeed;

  /// m/s² allowed sideways in bends.
  final double maxLateral;

  /// m/s² when speeding up and braking.
  final double maxAccel;
  final double maxBrake;

  final double stopSeconds;
  final Duration tick;

  /// Plays the drive faster (2 = twice as fast) for quick checks.
  final double timeScale;

  static const double _sample = 5; // metres between profile samples

  late final double _lat0;
  late final double _mPerDegLat;
  late final double _mPerDegLon;
  late final List<(double, double)> _xy; // metres east, north
  late final List<double> _cum; // distance along the route, metres
  late final List<double> _profile; // m/s at each sample
  /// Turns: from and to (metres along the route) and the side.
  late final List<(double, double, bool)> _turns;
  late final double _length;

  final StreamController<VehicleState> _controller =
      StreamController<VehicleState>.broadcast();
  Timer? _timer;
  final Stopwatch _clock = Stopwatch();
  Duration _last = Duration.zero;

  double _s = 0; // position along the route, metres
  double _v = 0; // m/s
  double _stopLeft = 0;

  @override
  Stream<VehicleState> get states {
    _start();
    return _controller.stream;
  }

  /// The state now, without starting the clock.
  VehicleState get current => _stateAt(_s, _v);

  void _start() {
    if (_timer != null || _controller.isClosed) return;
    _stopLeft = stopSeconds;
    _clock.start();
    _timer = Timer.periodic(tick, (_) => _step());
  }

  @override
  Future<void> close() async {
    _timer?.cancel();
    _timer = null;
    await _controller.close();
  }

  void _prepare() {
    final List<(double, double)> p = route.points;
    _lat0 = p.first.$1;
    _mPerDegLat = 111320;
    _mPerDegLon = 111320 * math.cos(_lat0 * math.pi / 180);
    _xy = <(double, double)>[
      for (final (double lat, double lon) in p)
        ((lon - p.first.$2) * _mPerDegLon, (lat - _lat0) * _mPerDegLat),
    ];
    _cum = <double>[0];
    for (int i = 1; i < _xy.length; i++) {
      _cum.add(_cum.last + _dist(_xy[i - 1], _xy[i]));
    }
    _length = _cum.last;

    // Speed limit from curvature: heading change over the next 30 m.
    final int n = (_length / _sample).ceil() + 1;
    final double cruise = cruiseSpeed / 3.6;
    final List<double> limit = List<double>.filled(n, cruise);
    for (int i = 0; i < n; i++) {
      final double s = i * _sample;
      final double turn = _angleDiff(
        _headingAt(s + 15),
        _headingAt(s - 15),
      ).abs();
      if (turn > 1e-3) {
        final double radius = 30 / turn; // arc length / angle
        limit[i] = math.min(cruise, math.sqrt(maxLateral * radius));
      }
      limit[i] = math.max(limit[i], 3); // never crawl below ~10 km/h
    }
    // Come to a stop at the end of the lap (the stop before the next one).
    limit[n - 1] = 0;
    // Braking before bends (backwards) and speeding up after them.
    for (int i = n - 2; i >= 0; i--) {
      limit[i] = math.min(
        limit[i],
        math.sqrt(limit[i + 1] * limit[i + 1] + 2 * maxBrake * _sample),
      );
    }
    for (int i = 1; i < n; i++) {
      limit[i] = math.min(
        limit[i],
        math.sqrt(limit[i - 1] * limit[i - 1] + 2 * maxAccel * _sample),
      );
    }
    _profile = limit;
    _turns = _findTurns();
  }

  /// The turns of the route, where the road turns by more than 45° within
  /// 40 m (crossings and corners, not gentle bends). The signal starts 40 m
  /// before the turn and stops when it is done.
  List<(double, double, bool)> _findTurns() {
    const double threshold = 45 * math.pi / 180;
    final List<(double, double, bool)> turns = <(double, double, bool)>[];
    double? first, last;
    bool side = false;
    void finish() {
      // Detection sees a corner about 20 m early (its window reaches 20 m
      // ahead) and about 20 m late: on 40 m before it, off 10 m after it.
      if (first != null) turns.add((first! - 20, last! - 10, side));
      first = null;
    }

    for (double s = 0; s < _length; s += 2) {
      final double turn = _angleDiff(
        _headingAt(s + 20, 10),
        _headingAt(s - 20, 10),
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

  void _step() {
    final Duration now = _clock.elapsed;
    final double dt = (now - _last).inMicroseconds / 1e6 * timeScale;
    _last = now;
    final VehicleState s = advance(dt);
    if (!_controller.isClosed) _controller.add(s);
  }

  /// Moves the simulation on by [dt] seconds of driving time and returns the
  /// new state. The timer behind [states] calls it; tests call it directly.
  VehicleState advance(double dt) {
    if (_stopLeft == 0 && _s == 0 && _v == 0 && _timer == null) {
      _stopLeft = stopSeconds; // first call without the timer: start stopped
    }
    if (_stopLeft > 0) {
      _stopLeft -= dt;
      _v = 0;
    } else {
      // Brake smoothly into the end of the lap; a little speed always, so
      // the car gets there.
      final double toEnd = math.sqrt(2 * maxBrake * math.max(0, _length - _s));
      final double target = math.max(math.min(_profileAt(_s), toEnd), 0.3);
      // Follow the profile within the acceleration limits.
      if (_v < target) {
        _v = math.min(target, _v + maxAccel * dt);
      } else {
        _v = math.max(target, _v - maxBrake * dt);
      }
      _s += _v * dt;
      if (_s >= _length - 0.05) {
        _s -= _length;
        _stopLeft = stopSeconds;
        _v = 0;
      }
    }
    return _stateAt(_s, _v);
  }

  VehicleState _stateAt(double s, double v) {
    final (double x, double y) = _pointAt(s);
    // The direction of the road over 40 m around the car: small kinks in the
    // route line would otherwise swing the heading-up map left and right.
    final double heading = _headingAt(s + 5, 20);
    final double kmh = v * 3.6;
    final int gear = kmh < 0.5
        ? 0
        : kmh < 18
        ? 1
        : kmh < 32
        ? 2
        : kmh < 45
        ? 3
        : kmh < 60
        ? 4
        : 5;
    const List<double> rpmPerKmh = <double>[0, 110, 62, 44, 34, 28];
    final double rpm = gear == 0 ? 750 : 900 + kmh * rpmPerKmh[gear];
    // Blink from shortly before a turn until it is done. A turn right after
    // the lap start is signalled once the car pulls away, not while it rolls
    // to the stop at the end of the lap, as a driver would.
    bool left = false, right = false;
    if (v > 0) {
      for (final (double from, double to, bool isRight) in _turns) {
        if (s >= from && s <= to) {
          if (isRight) {
            right = true;
          } else {
            left = true;
          }
          break;
        }
      }
    }
    return VehicleState(
      latitude: _lat0 + y / _mPerDegLat,
      longitude: route.points.first.$2 + x / _mPerDegLon,
      heading: (heading * 180 / math.pi) % 360,
      speed: kmh,
      engineSpeed: rpm,
      gear: gear,
      indicatorLeft: left,
      indicatorRight: right,
    );
  }

  /// The speed profile at s, interpolated between samples.
  double _profileAt(double s) {
    final double f = (s / _sample).clamp(0, _profile.length - 1.0);
    final int i = f.floor();
    if (i >= _profile.length - 1) return _profile.last;
    return _profile[i] + (_profile[i + 1] - _profile[i]) * (f - i);
  }

  /// Point at distance s (wraps around the loop).
  (double, double) _pointAt(double s) {
    s = s % _length;
    int lo = 0, hi = _cum.length - 1;
    while (hi - lo > 1) {
      final int mid = (lo + hi) >> 1;
      if (_cum[mid] <= s) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final double seg = _cum[hi] - _cum[lo];
    final double t = seg > 0 ? (s - _cum[lo]) / seg : 0;
    return (
      _xy[lo].$1 + (_xy[hi].$1 - _xy[lo].$1) * t,
      _xy[lo].$2 + (_xy[hi].$2 - _xy[lo].$2) * t,
    );
  }

  /// Compass heading in radians (clockwise from north) from s - half to
  /// s + half.
  double _headingAt(double s, [double half = 6]) {
    final (double x0, double y0) = _pointAt(s - half);
    final (double x1, double y1) = _pointAt(s + half);
    return math.atan2(x1 - x0, y1 - y0);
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
}
