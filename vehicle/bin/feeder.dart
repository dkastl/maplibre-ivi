// Replays a route into a KUKSA.val databroker as vehicle signals (VSS), at
// realistic speed, so the map demos drive without a car.
//
//   dart run maplibre_ivi_vehicle:feeder --route route.geojson \
//       [--address 127.0.0.1:55555] [--rate 10] [--time-scale 1]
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

Never _usage() {
  stderr.writeln(
    'usage: feeder --route <file.geojson> [--address host:port] '
    '[--rate hz] [--time-scale x]',
  );
  exit(64);
}
