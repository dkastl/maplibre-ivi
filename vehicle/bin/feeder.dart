// Replays a route into a KUKSA.val databroker as vehicle signals (VSS), at
// realistic speed, so the map demos drive without a car.
//
//   dart run maplibre_ivi_vehicle:feeder --route route.geojson \
//       [--mode drive|route|shuttle] [--electric|--combustion]
//       [--hazard-at-stops] [--all-stops]
//       [--start-at stop [--depart-every minutes] [--stop-times m,m,...]]
//       [--cruise km/h] [--open-road km/h] [--stop-seconds s]
//       [--address 127.0.0.1:55555] [--rate 10] [--time-scale 1] [--force]
//
// The mode is the vehicle of the demo mode of the same name (see
// DemoMode): a car that passes the stops (drive, route) or an electric bus
// that stops where someone gets off or on (shuttle, the default).
// --electric or --combustion changes the vehicle; --hazard-at-stops turns
// on the bus's hazard lights while it stands at a stop, and with --all-stops
// it passes none. --start-at begins each lap at that stop (its name), and
// --depart-every makes the bus wait there and leave on the clock: 30 at :00
// and :30, as the trips of a timetable do. --stop-times are the minutes
// after that at which it leaves the stops in between: a bus that is early
// waits there. --cruise and --open-road are the average speeds in town and on
// long straight roads (45 and 60), --stop-seconds how long it stands at a stop
// (12). When the app on the
// centre display sets the demo mode in the databroker (tools/set-mode.sh),
// the feeder follows it while driving; --mode is the vehicle until then.
//
// It refuses to start (exit 75) while something else already writes the
// vehicle position, also while standing (another feeder, a simulator or a
// car): two sources make the map jump between two places. The check takes
// 2.5 s. --force starts it anyway.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

Future<void> main(List<String> args) async {
  String? routePath;
  String address = '127.0.0.1:55555';
  double rate = 10;
  double timeScale = 1;
  bool force = false;
  bool hazard = false;
  bool allStops = false;
  String? startAt;
  Duration? departEvery;
  List<Duration> stopTimes = <Duration>[];
  double cruise = 45;
  double openRoad = 60;
  double stopSeconds = 12;
  bool? electric;
  DemoMode mode = DemoMode.shuttle;
  for (int i = 0; i < args.length; i++) {
    String next() => i + 1 < args.length ? args[++i] : _usage();
    switch (args[i]) {
      case '--route':
        routePath = next();
      case '--address':
        address = next();
      case '--rate':
        rate = double.parse(next());
      case '--time-scale':
        timeScale = double.parse(next());
      case '--force':
        force = true;
      case '--hazard-at-stops':
        hazard = true;
      case '--all-stops':
        allStops = true;
      case '--start-at':
        startAt = next();
      case '--depart-every':
        final int minutes = int.tryParse(next()) ?? 0;
        // The same times every day.
        if (minutes <= 0 || 24 * 60 % minutes != 0) _usage();
        departEvery = Duration(minutes: minutes);
      case '--stop-times':
        double last = 0;
        for (final String m in next().split(',')) {
          final double minutes = double.tryParse(m) ?? 0;
          if (!minutes.isFinite || minutes <= last) _usage();
          last = minutes;
          stopTimes.add(Duration(milliseconds: (minutes * 60000).round()));
        }
      case '--cruise':
        cruise = _between(next(), 10, 120);
      case '--open-road':
        openRoad = _between(next(), 10, 120);
      case '--stop-seconds':
        // The doors need 5 s to open and close.
        stopSeconds = _between(next(), 5, 600);
      case '--electric':
        electric = true;
      case '--combustion':
        electric = false;
      case '--mode':
        mode = DemoMode.parse(next()) ?? _usage();
      default:
        _usage();
    }
  }
  if (routePath == null) _usage();
  if (rate <= 0 || rate > 100) _usage();
  if (departEvery != null && startAt == null) _usage();
  if (stopTimes.isNotEmpty && startAt == null) _usage();
  // Or it would miss every other departure.
  if (departEvery != null &&
      stopTimes.isNotEmpty &&
      stopTimes.last >= departEvery) {
    _usage();
  }

  final RouteDrive drive;
  try {
    DriveRoute route = DriveRoute.fromGeoJson(
      File(routePath).readAsStringSync(),
    );
    if (startAt != null) route = route.startingAt(startAt);
    drive = mode.drive(
      route,
      electric: electric,
      hazardAtStops: hazard,
      everyStop: allStops,
      startsAtStop: startAt != null,
      departEvery: departEvery,
      cruiseSpeed: cruise,
      openRoadSpeed: openRoad,
      stopDwell: stopSeconds,
      stopTimes: stopTimes,
      tick: Duration(microseconds: (1e6 / rate).round()),
      timeScale: timeScale,
    );
  } on FileSystemException catch (e) {
    stderr.writeln('cannot read the route: ${e.message}: ${e.path}');
    exit(66);
  } on Object catch (e) {
    // An open route, for one: the simulated car goes round and round.
    stderr.writeln('not a route the feeder can drive: $e');
    exit(65);
  }
  if (!force) {
    final bool? written = await kuksaPositionIsWritten(address);
    if (written ?? false) {
      stderr.writeln(
        'Something already writes the vehicle position into $address: '
        'another feeder, a simulator or a car. Stop it first, or start with '
        '--force.',
      );
      exit(75);
    }
    if (written == null) {
      stderr.writeln('No databroker at $address yet; trying to publish.');
    }
  }

  final KuksaPublisher publisher = KuksaPublisher(address);
  stdout.writeln(
    'feeding $routePath into $address at $rate Hz: ${mode.label}, '
    '${drive.electric ? 'electric' : 'combustion'}',
  );

  // Follow the demo mode set over KUKSA; it wins over --mode.
  DemoMode current = mode;
  final KuksaDemoMode modeSignal = KuksaDemoMode(address);
  final StreamSubscription<DemoMode?> modeSub = modeSignal.modes.listen((
    DemoMode? m,
  ) {
    if (m == null || m == current) return;
    current = m;
    m.applyTo(drive, electric: electric, hazardAtStops: hazard);
    stdout.writeln(
      'demo mode set over KUKSA: ${m.label}, '
      '${drive.electric ? 'electric' : 'combustion'}',
    );
  });

  bool busy = false;
  int sent = 0;
  int failed = 0;
  final StreamSubscription<VehicleState> sub = drive.states.listen((
    VehicleState s,
  ) async {
    if (busy) return; // the databroker is slow: drop this state, not queue it
    busy = true;
    try {
      await publisher.publish(s);
      if (++sent % math.max(1, (rate * 10).round()) == 0) stdout.writeln(s);
    } catch (e) {
      if (++failed % math.max(1, (rate * 5).round()) == 1) {
        stderr.writeln('publish: $e');
      }
    } finally {
      busy = false;
    }
  });

  await Future.any(<Future<Object?>>[
    ProcessSignal.sigint.watch().first,
    ProcessSignal.sigterm.watch().first,
  ]);
  await sub.cancel();
  await modeSub.cancel();
  await modeSignal.close();
  await drive.close();
  await publisher.close();
  exit(0); // the other signal watch would keep the process alive
}

double _between(String text, double min, double max) {
  final double? n = double.tryParse(text);
  return n != null && n >= min && n <= max ? n : _usage();
}

Never _usage() {
  stderr.writeln(
    'usage: feeder --route <file.geojson> [--mode drive|route|shuttle] '
    '[--electric|--combustion] [--hazard-at-stops] [--all-stops] '
    '[--start-at stop [--depart-every minutes] [--stop-times m,m,...]] '
    '[--cruise km/h] [--open-road km/h] [--stop-seconds s] '
    '[--address host:port] '
    '[--rate hz] [--time-scale x] [--force]',
  );
  exit(64);
}
