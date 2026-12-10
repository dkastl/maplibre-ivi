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
  DriveRoute(List<(double, double)> points) : _points = points {
    if (points.length < 2) {
      throw ArgumentError('a route needs at least two points');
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
  List<(double, double)> get points => _points;
}

/// Simulates a car driving [route] in a loop.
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
    if (_timer != null) return;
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
  }

  void _step() {
    final Duration now = _clock.elapsed;
    final double dt = (now - _last).inMicroseconds / 1e6 * timeScale;
    _last = now;
    if (_stopLeft > 0) {
      _stopLeft -= dt;
      _v = 0;
    } else {
      final double target = _profileAt(_s);
      // Follow the profile within the acceleration limits.
      if (_v < target) {
        _v = math.min(target, _v + maxAccel * dt);
      } else {
        _v = math.max(target, _v - maxBrake * dt);
      }
      _s += _v * dt;
      if (_s >= _length) {
        _s -= _length;
        _stopLeft = stopSeconds;
        _v = 0;
      }
    }
    if (!_controller.isClosed) _controller.add(_stateAt(_s, _v));
  }

  VehicleState _stateAt(double s, double v) {
    final (double x, double y) = _pointAt(s);
    // Look along the road a little ahead and behind: a steadier heading.
    final double heading = _headingAt(s + 4);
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
    return VehicleState(
      latitude: _lat0 + y / _mPerDegLat,
      longitude: route.points.first.$2 + x / _mPerDegLon,
      heading: (heading * 180 / math.pi) % 360,
      speed: kmh,
      engineSpeed: rpm,
      gear: gear,
    );
  }

  double _profileAt(double s) {
    final int i = (s / _sample).floor().clamp(0, _profile.length - 1);
    return _profile[i];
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

  /// Compass heading in radians (clockwise from north) between s-6 and s+6.
  double _headingAt(double s) {
    final (double x0, double y0) = _pointAt(s - 6);
    final (double x1, double y1) = _pointAt(s + 6);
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
