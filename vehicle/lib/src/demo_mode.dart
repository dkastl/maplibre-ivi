// The demo modes: which vehicle the simulation drives, and what the cluster
// shows of the route. One name for the app and the feeder, so both can be
// given the same mode.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'route_drive.dart';

/// A demo mode: a preset of the vehicle and of what the cluster shows.
enum DemoMode {
  /// A car driving round the loop: gauges and the map, no route shown, no
  /// stops.
  freeDrive('drive', 'Free drive'),

  /// A car following its route: the line ahead and the next turn, but no
  /// stops.
  onRoute('route', 'Car on a route'),

  /// An electric shuttle bus: the route, its stops and what happens at
  /// them (requests, doors, pulling out).
  shuttle('shuttle', 'Shuttle bus');

  const DemoMode(this.id, this.label);

  /// The name in settings: `MAPLIBRE_IVI_DEMO`, the feeder's `--mode`.
  final String id;
  final String label;

  /// The cluster shows the route ahead and the next turn.
  bool get showsRoute => this != freeDrive;

  /// The vehicle is a bus: it stops where someone gets off or on, and the
  /// cluster shows the stops and what happens at them.
  bool get busStops => this == shuttle;

  /// The vehicle is electric, unless told otherwise.
  bool get electric => this == shuttle;

  /// The mode for [name] (an [id]; "cluster", the earlier name of the
  /// cluster demo, is the shuttle), or null for an unknown one.
  static DemoMode? parse(String name) {
    if (name == 'cluster') return shuttle;
    for (final DemoMode m in values) {
      if (m.id == name) return m;
    }
    return null;
  }

  /// The simulated drive of this mode along [route]. [electric] overrides
  /// the mode's vehicle; [hazardAtStops], [everyStop], [startsAtStop],
  /// [departEvery], [stopDwell] and [stopTimes] only matter for a bus (see
  /// [RouteDrive]).
  RouteDrive drive(
    DriveRoute route, {
    bool? electric,
    bool hazardAtStops = false,
    bool everyStop = false,
    bool startsAtStop = false,
    Duration? departEvery,
    double cruiseSpeed = 45,
    double openRoadSpeed = 60,
    double stopDwell = 12,
    List<Duration> stopTimes = const <Duration>[],
    Duration tick = const Duration(milliseconds: 50),
    double timeScale = 1,
  }) {
    return RouteDrive(
      route,
      electric: electric ?? this.electric,
      hazardAtStops: busStops && hazardAtStops,
      requestChance: _requestChance,
      waitingChance: _waitingChance,
      everyStop: everyStop,
      startsAtStop: startsAtStop,
      departEvery: departEvery,
      cruiseSpeed: cruiseSpeed,
      openRoadSpeed: openRoadSpeed,
      stopDwell: stopDwell,
      stopTimes: stopTimes,
      tick: tick,
      timeScale: timeScale,
    );
  }

  // A car passes the stops: nobody gets off or on.
  double get _requestChance => busStops ? 0.7 : 0;
  double get _waitingChance => busStops ? 0.5 : 0;

  /// Makes [drive] this mode's vehicle, while it drives; [electric] and
  /// [hazardAtStops] as for [drive]. The stops ahead are decided again.
  void applyTo(RouteDrive drive, {bool? electric, bool hazardAtStops = false}) {
    drive
      ..electric = electric ?? this.electric
      ..hazardAtStops = busStops && hazardAtStops
      ..setStopChances(request: _requestChance, waiting: _waitingChance);
  }
}
