// Replays a route into a KUKSA.val databroker as vehicle signals (VSS), at
// realistic speed, so the map demos drive without a car.
//
//   dart run maplibre_ivi_vehicle:feeder --route route.geojson \
//       [--address 127.0.0.1:55555] [--rate 10] [--time-scale 1] [--force]
//
// It refuses to start while something else already sends the vehicle
// position (another feeder, a simulator or a car): two sources make the map
// jump between two places. --force starts it anyway.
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
      default:
        _usage();
    }
  }
  if (routePath == null) _usage();
  if (rate <= 0 || rate > 100) _usage();

  final DriveRoute route = DriveRoute.fromGeoJson(File(routePath).readAsStringSync());
  final RouteDrive drive = RouteDrive(
    route,
    tick: Duration(microseconds: (1e6 / rate).round()),
    timeScale: timeScale,
  );
  if (!force && await _positionMoving(address)) {
    stderr.writeln(
      'The vehicle position in $address is changing: another feeder, a '
      'simulator or a car already sends it. Stop it first, or start with '
      '--force.',
    );
    exit(75);
  }

  final KuksaPublisher publisher = KuksaPublisher(address);
  stdout.writeln('feeding $routePath into $address at $rate Hz');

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
  await drive.close();
  await publisher.close();
  exit(0); // the other signal watch would keep the process alive
}

/// Whether something already sends the vehicle position into the
/// databroker at [address]: the position changes within [window]. Values
/// standing still from an earlier run don't count; a databroker that
/// cannot be reached counts as no.
Future<bool> _positionMoving(
  String address, {
  Duration window = const Duration(milliseconds: 2500),
}) async {
  final KuksaVehicleSignals signals = KuksaVehicleSignals(address);
  (double, double)? first;
  bool moving = false;
  final StreamSubscription<VehicleState> sub = signals.states.listen((
    VehicleState s,
  ) {
    final (double, double) p = (s.latitude, s.longitude);
    first ??= p;
    if (p != first) moving = true;
  });
  await Future<void>.delayed(window);
  await sub.cancel();
  await signals.close();
  return moving;
}

Never _usage() {
  stderr.writeln(
    'usage: feeder --route <file.geojson> [--address host:port] '
    '[--rate hz] [--time-scale x] [--force]',
  );
  exit(64);
}
