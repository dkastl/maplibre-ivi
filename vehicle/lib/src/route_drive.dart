// A simulated drive along a route: speeds up, slows down for bends, stops
// briefly at the start of each lap, and loops. At the route's stops it
// drives like a bus: stop requests, doors, and pulling out again.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';

import 'route_line.dart';
import 'state.dart';

/// A stop as given in a route file: a name and where the stop sign stands.
class StopPoint {
  const StopPoint(this.name, this.latitude, this.longitude, {this.nameEn});

  final String name;

  /// The name in English, if the file has one.
  final String? nameEn;
  final double latitude, longitude;
}

/// A stop placed on its route.
class RouteStop {
  const RouteStop({
    required this.name,
    this.nameEn,
    required this.latitude,
    required this.longitude,
    required this.along,
    required this.offset,
  });

  final String name;
  final String? nameEn;

  /// Where the stop sign stands.
  final double latitude, longitude;

  /// Where the vehicle stops: metres along the route.
  final double along;

  /// How far the sign is from the route line, metres: positive on the left
  /// (seen in the driving direction), negative on the right.
  final double offset;
}

/// A route as a line of (latitude, longitude) points, with the stops along
/// it: a loop or an open line, such as a trip from its first stop to its
/// last. Without [loop] given, a line whose end is within 20 m of its start
/// is a loop.
class DriveRoute {
  DriveRoute(
    List<(double, double)> points, {
    List<StopPoint> stops = const [],
    List<(double, double)> tunnels = const <(double, double)>[],
    bool? loop,
  }) : loop = loop ?? _endMeetsStart(points),
       _points = (loop ?? _endMeetsStart(points))
           ? _closeLoop(points)
           : points {
    if (points.length < 2) {
      throw ArgumentError('a route needs at least two points');
    }
    if (this.loop && !_endMeetsStart(points)) {
      throw ArgumentError(
        'a loop must end within 20 m of its start, or the vehicle would '
        'jump the gap',
      );
    }
    line = RouteLine(_points, loop: this.loop);
    if (line.length == 0) {
      throw ArgumentError('a route needs points apart from each other');
    }
    this.tunnels = <(double, double)>[
      for (final (double from, double to) in tunnels)
        // Also false for NaN. The end may be a little off: entered by hand.
        if (from >= 0 &&
            from < to &&
            from < line.length &&
            to <= line.length + 20)
          (from, math.min(to, line.length)),
    ];
    _stops = <RouteStop>[for (final StopPoint p in stops) _place(p)]
      ..sort((RouteStop a, RouteStop b) => a.along.compareTo(b.along));
  }

  /// Whether the route is a loop; see [RouteLine.loop].
  final bool loop;

  /// The route in metres.
  late final RouteLine line;

  /// The tunnels: from and to, in metres along the route. Any that don't
  /// lie on it (to 20 m) are left out, as is one across the start of a loop.
  late final List<(double, double)> tunnels;

  /// Whether the place [along] the route is in a tunnel, less than [before]
  /// metres before one or less than [after] metres after one.
  bool nearTunnel(double along, {double before = 0, double after = 0}) =>
      tunnels.any(((double, double) t) {
        final double ahead = line.forward(along, t.$1);
        final double behind = line.forward(t.$2, along);
        return along >= t.$1 && along <= t.$2 ||
            ahead >= 0 && ahead < before ||
            behind >= 0 && behind < after;
      });

  /// The stops, in route order.
  List<RouteStop> get stops => _stops;
  late List<RouteStop> _stops;

  RouteStop _place(StopPoint p) {
    final (double x, double y) = line.toXY(p.latitude, p.longitude);
    final RouteMatch m = line.match(x, y);
    if (m.distance > 40) {
      throw ArgumentError(
        'stop "${p.name}" is ${m.distance.round()} m '
        'from the route (more than 40 m)',
      );
    }
    // Which side: the sign relative to the road's direction there.
    final (double rx, double ry) = line.pointAt(m.along);
    final double h = line.headingAt(m.along);
    final double cross = math.sin(h) * (y - ry) - math.cos(h) * (x - rx);
    return RouteStop(
      name: p.name,
      nameEn: p.nameEn,
      latitude: p.latitude,
      longitude: p.longitude,
      along: m.along,
      offset: cross >= 0 ? m.distance : -m.distance,
    );
  }

  /// Reads the first LineString of a GeoJSON FeatureCollection, Feature or
  /// geometry, and the stops of a FeatureCollection: its Point features
  /// with the property "kind": "stop", a "name" and optionally "name_en".
  /// The line's Feature may say whether it is a loop: "loop": true or
  /// false; without it, the 20 m rule decides (see [DriveRoute]). Its
  /// "tunnels": [[from, to], …] are in metres along the line.
  factory DriveRoute.fromGeoJson(String text) {
    Object? node = jsonDecode(text);
    final List<StopPoint> stops = <StopPoint>[];
    if (node is Map<String, dynamic> && node['type'] == 'FeatureCollection') {
      final List<dynamic> features = node['features'] as List<dynamic>;
      for (final dynamic f in features) {
        final dynamic g = f['geometry'];
        final dynamic props = f['properties'];
        if (g is! Map<String, dynamic> || g['type'] != 'Point') continue;
        if (props is! Map<String, dynamic> || props['kind'] != 'stop') continue;
        final List<dynamic> c = g['coordinates'] as List<dynamic>;
        stops.add(
          StopPoint(
            (props['name'] as String?) ?? 'Stop ${stops.length + 1}',
            (c[1] as num).toDouble(),
            (c[0] as num).toDouble(),
            nameEn: props['name_en'] as String?,
          ),
        );
      }
      node = features.firstWhere(
        (dynamic f) => f['geometry']?['type'] == 'LineString',
        orElse: () => throw const FormatException('no LineString in GeoJSON'),
      );
    }
    bool? loop;
    final List<(double, double)> tunnels = <(double, double)>[];
    while (node is Map<String, dynamic>) {
      switch (node['type']) {
        case 'Feature':
          final dynamic props = node['properties'];
          if (props is Map<String, dynamic> && props['loop'] is bool) {
            loop = props['loop'] as bool;
          }
          if (props is Map<String, dynamic> && props['tunnels'] is List) {
            for (final dynamic t in props['tunnels'] as List<dynamic>) {
              if (t case [final num from, final num to]) {
                tunnels.add((from.toDouble(), to.toDouble()));
              }
            }
          }
          node = node['geometry'];
        case 'LineString':
          final List<(double, double)> points = <(double, double)>[
            for (final dynamic c in node['coordinates'] as List<dynamic>)
              ((c[1] as num).toDouble(), (c[0] as num).toDouble()),
          ];
          return DriveRoute(points, stops: stops, tunnels: tunnels, loop: loop);
        default:
          throw FormatException('no LineString in GeoJSON: ${node['type']}');
      }
    }
    throw const FormatException('not a GeoJSON object');
  }

  final List<(double, double)> _points;

  /// The same loop, beginning (and ending) where a vehicle stands at the
  /// stop [name] (its name in either language).
  DriveRoute startingAt(String name) {
    if (!loop) throw ArgumentError('only a loop can start at any stop');
    final RouteStop start = stops.firstWhere(
      (RouteStop s) => s.name == name || s.nameEn == name,
      orElse: () => throw ArgumentError(
        'no stop "$name" on the route; its stops: '
        '${stops.map((RouteStop s) => s.name).join(', ')}',
      ),
    );
    final double length = line.length;
    double turned(double along) => (along - start.along) % length;
    final DriveRoute route = DriveRoute(
      line.slice(start.along, start.along + length),
      tunnels: <(double, double)>[
        for (final (double from, double to) in tunnels)
          if (from < start.along && to > start.along) ...<(double, double)>[
            (turned(from), length), // across the new start: in two parts
            (0, turned(to)),
          ] else
            (turned(from), turned(from) + to - from),
      ],
      loop: true,
    );
    // Where they were, not matched again: on a street the route drives
    // twice, that could place them on the other pass.
    route._stops = <RouteStop>[
      for (final RouteStop s in stops)
        RouteStop(
          name: s.name,
          nameEn: s.nameEn,
          latitude: s.latitude,
          longitude: s.longitude,
          along: turned(s.along),
          offset: s.offset,
        ),
    ]..sort((RouteStop a, RouteStop b) => a.along.compareTo(b.along));
    return route;
  }

  /// Whether the line's end is within 20 m of its start.
  static bool _endMeetsStart(List<(double, double)> p) {
    if (p.length < 2) return false;
    final (double lat0, double lon0) = p.first;
    final (double lat1, double lon1) = p.last;
    final double dy = (lat1 - lat0) * 111320;
    final double dx = (lon1 - lon0) * 111320 * math.cos(lat0 * math.pi / 180);
    return dx * dx + dy * dy <= 20 * 20;
  }

  /// Ends a loop exactly at its start, so the car doesn't jump the gap.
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
/// realistic rates, a stop of [stopSeconds] at the start of each lap, and
/// one of [stopDwell] seconds at each stop of the route.
///
/// At a stop it drives like a bus in left-hand traffic. Before a stop a
/// passenger may press the stop button ([requestChance]); people may wait
/// there ([waitingChance]); with neither, the bus passes the stop. Standing
/// there, the doors open, which clears the request, and close again; then
/// the right indicator blinks until the bus has pulled out. With
/// [hazardAtStops] the hazard lights blink while it stands. With
/// [everyStop] it passes none.
///
/// With [startsAtStop] the start of each lap is a stop of the route too (see
/// [DriveRoute.startingAt]), and the bus waits there for its planned
/// departure ([departEvery]). With [stopTimes] a bus that is early waits at
/// the other stops too.
class RouteDrive implements VehicleSignals {
  RouteDrive(
    this.route, {
    this.cruiseSpeed = 45,
    this.openRoadSpeed = 60,
    this.maxLateral = 1.8,
    this.maxAccel = 1.2,
    this.maxBrake = 1.6,
    this.stopSeconds = 4,
    this.stopDwell = 12,
    this.tick = const Duration(milliseconds: 50),
    this.timeScale = 1,
    this.redLightChance = 0.5,
    double requestChance = 0.7,
    double waitingChance = 0.5,
    this.hazardAtStops = false,
    this.electric = false,
    this.everyStop = false,
    this.startsAtStop = false,
    this.departEvery,
    this.stopTimes = const <Duration>[],
    int seed = 7,
  }) : _requestChance = requestChance,
       _waitingChance = waitingChance,
       _random = math.Random(seed) {
    // The drive goes round and round: on an open line the car would jump
    // from its end back to its start.
    if (!route.loop) {
      throw ArgumentError(
        'the simulated drive needs a loop: the route\'s end is more than '
        '20 m from its start',
      );
    }
    if (stopTimes.isNotEmpty && stopTimes.length != plannedStops.length) {
      throw ArgumentError(
        '${stopTimes.length} planned times for ${plannedStops.length} stops '
        'after the start: '
        '${plannedStops.map((RouteStop s) => s.name).join(', ')}',
      );
    }
    _prepare();
    _newLap();
  }

  final DriveRoute route;

  /// Average km/h on city streets; it varies along the route by up to
  /// ±30 %, as traffic and the road do.
  final double cruiseSpeed;

  /// Average km/h on long straight stretches (corners about 550 m or more
  /// apart), where the roads are wide; it varies by up to ±15 %. Set on its
  /// own, not relative to [cruiseSpeed].
  final double openRoadSpeed;

  /// The chance that a traffic light at a turn is red, each lap.
  final double redLightChance;

  /// The chance, at each stop and lap, that a passenger asks to get off
  /// there, and that people wait there to get on; see [setStopChances].
  double get requestChance => _requestChance;
  double get waitingChance => _waitingChance;
  double _requestChance;
  double _waitingChance;

  /// Changes the stop chances while driving (another demo mode) and decides
  /// the stops ahead again: a car passes them all, a bus stops where
  /// someone gets off or on. A stop the vehicle stands at, the traffic
  /// lights, and a stop too close to brake for comfortably stay as they
  /// are.
  void setStopChances({required double request, required double waiting}) {
    if (request == _requestChance && waiting == _waitingChance) return;
    final bool wasCar = _isCar;
    _requestChance = request;
    _waitingChance = waiting;
    // A bus again before the lap began: it waits for its departure.
    if (startsAtStop && wasCar && !_isCar && _atLapStart) _standAtStart();
    // The same at a stop with a planned time.
    final double? at = _plannedAt;
    if (wasCar && !_isCar && at != null && _atBusStop && !_atLapStart) {
      final double more = _untilPlanned(at) - _stopLeft;
      if (more > 0) {
        _stopLeft += more;
        _dwell += more;
      }
    }
    final double s = _s;
    // Decided again: the stops it can still brake for within its limit,
    // with 15 m to spare. Nearer ones stay as they were, unless nobody is
    // aboard to get off or waiting to get on (a car): stopping less never
    // brakes harder.
    final double reach = s + _v * _v / (2 * maxBrake) + 15;
    final double from = request == 0 && waiting == 0 ? s : reach;
    _stops.removeWhere(((double, double, bool) st) => !st.$3 && st.$1 > from);
    _presses.removeWhere((double p) => p > from);
    // A car does not wait for a bus's departure.
    if (_isCar && _atBusStop) _stopLeft = math.min(_stopLeft, stopDwell);
    // Nobody in a car presses the stop button.
    if (request == 0 && !_atBusStop) _requested = false;
    double previous = reach;
    for (final RouteStop stop in route.stops) {
      if (stop.along < reach || !_servesStop(stop)) continue;
      if (_decide(stop, previous)) _stops.add((stop.along, stopDwell, false));
      previous = stop.along;
    }
    _sortStops();
  }

  /// The bus stops at every stop, whether someone gets off or on or not
  /// (but at none less than 60 m after or 30 m before the start of the lap,
  /// where it stands anyway).
  final bool everyStop;

  /// The start of each lap is a stop: the bus stands there with open doors
  /// instead of pausing [stopSeconds].
  final bool startsAtStop;

  /// The bus leaves the stop at the start on the clock, at each full
  /// multiple of this since midnight in the system's time zone (30 minutes:
  /// at :00 and :30), and stands there at least [stopDwell]. Null: only
  /// that.
  final Duration? departEvery;

  /// When the bus leaves each of the [plannedStops], counted from when it
  /// left the start of the lap. An early bus waits at the stop until then; a
  /// late one stands there for [stopDwell], as without a plan. Empty: no
  /// plan.
  final List<Duration> stopTimes;

  /// The stops that [stopTimes] are for: those the bus serves between the
  /// start and the end of the lap, in route order.
  late final List<RouteStop> plannedStops = <RouteStop>[
    for (final RouteStop s in route.stops)
      if (_servesStop(s)) s,
  ];

  /// Seconds of driving time until the planned time of the stop [along] the
  /// route; 0 without one, negative when it has passed.
  double _untilPlanned(double along) {
    final int i = stopTimes.isEmpty
        ? -1
        : plannedStops.indexWhere((RouteStop s) => s.along == along);
    if (i < 0) return 0;
    return stopTimes[i].inMicroseconds / 1e6 * timeScale - _lapTime;
  }

  /// Nobody gets off or on: a car (see [DemoMode]).
  bool get _isCar => _requestChance == 0 && _waitingChance == 0;

  /// Stands at the start of a lap: at a stop, or for a short pause.
  void _standAtStart() {
    _atLapStart = true;
    if (!startsAtStop || _isCar) {
      _stopLeft = stopSeconds;
      _busStopAt = null;
      _dwell = 0;
      return;
    }
    _stopLeft = _dwell = math.max(stopDwell, _untilDeparture() * timeScale);
    _busStopAt = _s;
    _atBus = true;
  }

  /// Seconds on the clock until the next planned departure.
  double _untilDeparture() {
    final int every = departEvery?.inMicroseconds ?? 0;
    if (every <= 0) return 0;
    final DateTime now = clock.now();
    final int today = now
        .difference(DateTime(now.year, now.month, now.day))
        .inMicroseconds;
    return (-today % every) / 1e6;
  }

  /// Hazard lights on while standing at a stop.
  bool hazardAtStops;

  /// An electric bus: motor power instead of engine speed, one gear, a
  /// traction battery instead of a tank. A small city bus, about 9 m and
  /// 11 t laden, with a 250 kW motor and a 200 kWh battery. It can change
  /// while driving (another demo mode).
  bool electric;

  static const double _mass = 11000; // kg
  static const double _maxPower = 250; // kW, the motor
  static const double _maxRegen = -150; // kW, braking into the battery
  static const double _battery = 200; // kWh
  static const double _chargeStart = 82; // %
  static const double _auxiliary = 4; // kW: air conditioning, doors, lights
  /// Seconds after stopping until the doors are open, and before leaving
  /// that they are closed again.
  static const double doorsOpenAfter = 1.5;
  static const double doorsClosedBefore = 3;

  /// Metres after a stop that the right indicator stays on, pulling out.
  static const double pullOutDistance = 30;

  /// m/s² allowed sideways in bends.
  final double maxLateral;

  /// m/s² when speeding up and braking.
  final double maxAccel;
  final double maxBrake;

  final double stopSeconds;

  /// Seconds standing at each stop of the route, for people to get on and
  /// off.
  final double stopDwell;
  final Duration tick;

  /// Plays the drive faster (2 = twice as fast) for quick checks.
  final double timeScale;

  static const double _sample = 5; // metres between profile samples

  RouteLine get _line => route.line;
  late final List<double> _profile; // m/s at each sample
  /// Turns: from and to (metres along the route) and the side.
  late final List<(double, double, bool)> _turns;
  double get _length => _line.length;

  final StreamController<VehicleState> _controller =
      StreamController<VehicleState>.broadcast();
  Timer? _timer;
  final Stopwatch _clock = Stopwatch();
  Duration _last = Duration.zero;

  double _s = 0; // position along the route, metres
  double _v = 0; // m/s
  double _stopLeft = 0;
  double _trip = 0; // km driven since the start
  double? _plannedAt; // the stop it reached last, metres along the route
  double _lapTime = 0; // seconds of driving time since it left the start
  double _a = 0; // m/s², the last change of speed
  int _gear = 0;
  double _rpm = 750;
  double _power = 0; // kW, the motor's
  double _used = 0; // kWh from the battery since the start
  bool _atLight = false; // standing at a red light (not at a stop)
  double _dwell = 0; // seconds standing at the current stop, all told
  double? _busStopAt; // the route stop the bus stands at or left last, m
  bool _atBus = false; // standing at a route stop
  bool _atLapStart = false; // standing at the start of the lap
  bool _requested = false; // the stop button was pressed

  /// Where passengers press the stop button this lap: metres along. A
  /// request holds until the doors open at the next stop.
  final List<double> _presses = <double>[];

  final math.Random _random;

  /// Where the car stops this lap, in route order: at red lights and the
  /// route's stops. Metres along, seconds, and whether it is a light.
  final List<(double, double, bool)> _stops = <(double, double, bool)>[];

  /// Whether the bus stands at a route stop now (not at a light or the
  /// lap's start).
  bool get _atBusStop => _atBus && _stopLeft > 0;
  double get _standing => _dwell - _stopLeft; // seconds since it stopped
  bool get _doorsOpen =>
      _atBusStop &&
      _standing >= doorsOpenAfter &&
      _stopLeft > doorsClosedBefore;

  /// Odometer at the start, km, and range with a full tank, km.
  static const double _odometerStart = 12480;
  static const double _fullRange = 520;

  @override
  Stream<VehicleState> get states {
    _start();
    return _controller.stream;
  }

  /// The state now, without starting the clock.
  VehicleState get current => _stateAt(_s, _v);

  void _start() {
    if (_timer != null || _controller.isClosed) return;
    _standAtStart();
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
    _turns = <(double, double, bool)>[
      for (final RouteTurn t in _line.findTurns()) (t.from, t.to, t.right),
    ];
    // City or open road: long stretches between corners are the wide
    // roads. 0 up to 150 m between turn signals (corners about 200 m
    // apart), 1 from 500 m (about 550 m).
    double openAt(double s) {
      if (_turns.isEmpty) return 1;
      double before = double.negativeInfinity, after = double.infinity;
      for (final (double from, double to, bool _) in _turns) {
        if (from <= s && s <= to) return 0;
        if (to < s) before = math.max(before, to);
        if (from > s) after = math.min(after, from);
      }
      // Round the loop.
      if (before == double.negativeInfinity) before = _turns.last.$2 - _length;
      if (after == double.infinity) after = _turns.first.$1 + _length;
      return ((after - before - 150) / 350).clamp(0.0, 1.0);
    }

    // Cruise speed varying along the road: three slow waves with random
    // phases, between about 0.7 and 1.3 times the average.
    final List<double> phase = <double>[
      for (int i = 0; i < 3; i++) _random.nextDouble() * 2 * math.pi,
    ];
    // On open roads half as much (about ±15 %): around 60, not up to 78.
    double cruiseAt(double s) {
      final double open = openAt(s);
      final double wave =
          0.16 * math.sin(2 * math.pi * s / 900 + phase[0]) +
          0.09 * math.sin(2 * math.pi * s / 330 + phase[1]) +
          0.05 * math.sin(2 * math.pi * s / 110 + phase[2]);
      return (cruiseSpeed + (openRoadSpeed - cruiseSpeed) * open) /
          3.6 *
          (1 + wave * (1 - 0.5 * open));
    }

    // Speed limit from curvature: heading change over the next 30 m.
    final int n = (_length / _sample).ceil() + 1;
    final List<double> limit = <double>[
      for (int i = 0; i < n; i++) cruiseAt(i * _sample),
    ];
    for (int i = 0; i < n; i++) {
      final double s = i * _sample;
      final double turn = _angleDiff(
        _line.headingAt(s + 15),
        _line.headingAt(s - 15),
      ).abs();
      if (turn > 1e-3) {
        final double radius = 30 / turn; // arc length / angle
        limit[i] = math.min(limit[i], math.sqrt(maxLateral * radius));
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
    final VehicleState s = advance(dt);
    if (!_controller.isClosed) _controller.add(s);
  }

  /// Moves the simulation on by [dt] seconds of driving time and returns the
  /// new state. The timer behind [states] calls it; tests call it directly.
  VehicleState advance(double dt) {
    if (_stopLeft == 0 && _s == 0 && _v == 0 && _timer == null) {
      _standAtStart(); // first call without the timer: start stopped
    }
    final double before = _v;
    _lapTime = _atLapStart && _stopLeft > 0 ? 0 : _lapTime + dt;
    if (_stopLeft > 0) {
      _stopLeft -= dt;
      _v = 0;
    } else {
      // The next place to stop: a red light, or the end of the lap.
      final double stopAt = _stops.isNotEmpty ? _stops.first.$1 : _length;
      // Brake smoothly into it; a little speed always, so the car gets
      // there.
      final double toStop = math.sqrt(2 * maxBrake * math.max(0, stopAt - _s));
      final double target = math.max(math.min(_profileAt(_s), toStop), 0.3);
      // Follow the profile within the acceleration limits.
      if (_v < target) {
        _v = math.min(target, _v + maxAccel * dt);
      } else {
        _v = math.max(target, _v - maxBrake * dt);
      }
      // Never past the stop, even after a long step (a stall, a big
      // timeScale): the car stops there and nothing is skipped.
      final double moved = math.min(_v * dt, math.max(0.0, stopAt - _s));
      _s += moved;
      _trip += moved / 1000;
      if (_presses.isNotEmpty && _s >= _presses.first) {
        _presses.removeAt(0);
        _requested = true;
      }
      if (_v > 0) _atLight = _atBus = _atLapStart = false;
      if (_s >= stopAt - 0.05) {
        _v = 0;
        if (_stops.isNotEmpty) {
          // Wait for green, or for people to get on and off.
          final (double at, double time, bool light) = _stops.removeAt(0);
          final double wait = light
              ? time
              : math.max(stopDwell, _untilPlanned(at));
          if (!light) _plannedAt = at;
          _stopLeft = wait;
          _atLight = light;
          if (!light) {
            _busStopAt = _s; // where it stands, a hair before the mark
            _dwell = wait;
            _atBus = true;
          }
        } else {
          _s -= _length;
          _standAtStart();
          _newLap();
        }
      }
    }
    // The doors open: whoever pressed the button is getting off.
    if (_doorsOpen) _requested = false;
    if (dt > 0) _a = (_v - before) / dt;
    _updateEngine(_v * 3.6, dt);
    return _stateAt(_s, _v);
  }

  /// Gear and engine speed for [kmh]: changes state, so only [advance] calls
  /// it (the [current] getter must not).
  void _updateEngine(double kmh, double dt) {
    if (electric) {
      _updateMotor(kmh / 3.6, dt);
      return;
    }
    // An automatic gearbox: shifts up at the top of a gear's band, later
    // when speeding up hard, and down a little below it, so it doesn't hunt.
    const List<double> upAt = <double>[0, 18, 32, 46, 62, 999];
    if (kmh < 0.5) {
      _gear = 0;
    } else {
      if (_gear == 0) _gear = 1;
      final double late = _a > 0.6 ? 6 : 0;
      while (_gear < 5 && kmh > upAt[_gear] + late) {
        _gear++;
      }
      while (_gear > 1 && kmh < upAt[_gear - 1] - 4) {
        _gear--;
      }
    }
    const List<double> rpmPerKmh = <double>[0, 110, 62, 44, 34, 28];
    // The engine revs higher under load, lower when coasting or braking,
    // and never quite still.
    final double load = _a.clamp(-1.0, 1.2) * (_a > 0 ? 450 : 200);
    _rpm = _gear == 0
        ? 720 + _random.nextDouble() * 60
        : math.max(
            800,
            900 + kmh * rpmPerKmh[_gear] + load + _random.nextDouble() * 40,
          );
  }

  /// Motor power for speed [v] (m/s) and the last acceleration: what the
  /// wheels need (accelerating, rolling, air) through the drive's losses,
  /// or what braking gives back. Changes state; only [advance] calls it.
  void _updateMotor(double v, double dt) {
    _gear = v < 0.15 ? 0 : 1;
    _rpm = 0;
    final double force = _mass * _a + 0.007 * _mass * 9.81 + 2.7 * v * v;
    final double wheels = force * v / 1000; // kW
    _power = v < 0.15
        ? 0
        : wheels > 0
        ? math.min(wheels / 0.88, _maxPower)
        : math.max(wheels * 0.65, _maxRegen);
    _used += (_power + _auxiliary) * dt / 3600;
  }

  double get _charge => (_chargeStart - _used / _battery * 100).clamp(0, 100);

  /// Decides which traffic lights at the turns are red this lap, and for
  /// how long: the car stops 8 m before the corner. It also stops at each
  /// of the route's stops; a light shortly after one is green.
  void _newLap() {
    _stops.clear();
    _presses.clear();
    double previous = 0; // where the last stop (or the lap) began
    for (final RouteStop stop in route.stops) {
      if (!_servesStop(stop)) continue;
      // Nobody to get off or on: the bus passes.
      if (_decide(stop, previous)) _stops.add((stop.along, stopDwell, false));
      previous = stop.along;
    }
    for (final (double from, double _, bool _) in _turns) {
      final double corner = from + 40;
      if (corner < 60 || corner > _length - 30) continue;
      final bool nearStop = route.stops.any(
        (RouteStop s) => corner - s.along > -20 && corner - s.along < 60,
      );
      if (_random.nextDouble() < redLightChance && !nearStop) {
        _stops.add((corner - 8, 4 + _random.nextDouble() * 10, true));
      }
    }
    _sortStops();
  }

  /// Not right at the lap's start or end, where it stops anyway.
  bool _servesStop(RouteStop stop) =>
      stop.along >= 60 && stop.along <= _length - 30;

  /// Whether the bus stops at [stop]: someone asks to get off, or waits to
  /// get on. The request is pressed somewhere after [previous] (never
  /// before the last stop, or its doors would end it), up to 80 m before
  /// this one.
  bool _decide(RouteStop stop, double previous) {
    final bool request = _random.nextDouble() < _requestChance;
    final bool waiting = _random.nextDouble() < _waitingChance;
    if (request) {
      final double first = previous + 20;
      final double last = math.max(first, stop.along - 80);
      _presses.add(
        math.min(
          first + _random.nextDouble() * (last - first),
          stop.along - 10,
        ),
      );
      _presses.sort();
    }
    return request || waiting || (everyStop && !_isCar);
  }

  void _sortStops() => _stops.sort(
    ((double, double, bool) a, (double, double, bool) b) =>
        a.$1.compareTo(b.$1),
  );

  VehicleState _stateAt(double s, double v) {
    final (double x, double y) = _line.pointAt(s);
    // The direction of the road over 40 m around the car: small kinks in the
    // route line would otherwise swing the heading-up map left and right.
    final double heading = _line.headingAt(s + 5, 20);
    final double kmh = v * 3.6;
    final int gear = _gear;
    final double rpm = _rpm;
    // Blink from shortly before a turn until it is done. A turn right after
    // the lap start is signalled once the car pulls away, not while it rolls
    // to the stop at the end of the lap, as a driver would.
    bool left = false, right = false;
    // Pulling out of a stop: from when the doors are closed until the bus
    // is back in the lane; in left-hand traffic, out to the right.
    final double? stopAt = _busStopAt;
    final bool pullingOut =
        stopAt != null &&
        (_atBusStop
            ? _stopLeft <= doorsClosedBefore
            : s >= stopAt && s - stopAt < pullOutDistance);
    // Keep blinking while waiting at a red light in the turn. A turn right
    // after the stop is signalled instead of pulling out.
    if (v > 0 || _atLight) {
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
    if (pullingOut && !left) right = true;
    final (double lat, double lon) = _line.toLatLon(x, y);
    return VehicleState(
      latitude: lat,
      longitude: lon,
      heading: (heading * 180 / math.pi) % 360,
      speed: kmh,
      engineSpeed: rpm,
      gear: gear,
      indicatorLeft: left,
      indicatorRight: right,
      // Off to signal pulling out, as a driver switches them off.
      hazard: hazardAtStops && _atBusStop && !pullingOut,
      doorFrontOpen: _doorsOpen,
      doorRearOpen: _doorsOpen,
      stopRequested: _requested,
      traveledDistance: _odometerStart + _trip,
      // Electric: what the charge left goes at about 1.1 kWh/km.
      range: electric ? _charge / 100 * _battery / 1.1 : _fuelRange,
      airTemperature: 8,
      powertrain: electric ? Powertrain.electric : Powertrain.combustion,
      motorPower: electric ? _power : null,
      batteryCharge: electric ? _charge : null,
      fuelLevel: electric ? null : _fuelRange / _fullRange * 100,
    );
  }

  /// Combustion: what the fuel left goes, km.
  double get _fuelRange => math.max(0, _fullRange - 40 - _trip * 1.15);

  /// The speed profile at s, interpolated between samples.
  double _profileAt(double s) {
    final double f = (s / _sample).clamp(0, _profile.length - 1.0);
    final int i = f.floor();
    if (i >= _profile.length - 1) return _profile.last;
    return _profile[i] + (_profile[i + 1] - _profile[i]) * (f - i);
  }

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
