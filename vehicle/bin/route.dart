// Sets the route the vehicle follows in a KUKSA.val databroker, as the app
// that plans or assigns routes (for example a fleet app on the centre
// display) does. The map demos show it at once.
//
//   dart run maplibre_ivi_vehicle:route --route route.geojson \
//       [--address 127.0.0.1:55555]
//   dart run maplibre_ivi_vehicle:route --clear [--address 127.0.0.1:55555]
//
// The databroker must load the overlay vss/overlay.json.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'package:grpc/grpc.dart';

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

Future<void> main(List<String> args) async {
  String? routePath;
  bool clear = false;
  String address = '127.0.0.1:55555';
  for (int i = 0; i < args.length; i++) {
    String next() => i + 1 < args.length ? args[++i] : _usage();
    switch (args[i]) {
      case '--route':
        routePath = next();
      case '--clear':
        clear = true;
      case '--address':
        address = next();
      default:
        _usage();
    }
  }
  if ((routePath == null) == !clear) _usage();

  String text = '';
  if (routePath != null) {
    try {
      text = File(routePath).readAsStringSync();
    } on FileSystemException catch (e) {
      stderr.writeln('cannot read the route: ${e.message}: ${e.path}');
      exit(66);
    }
    // Check it as the map reads it, so a broken file never reaches the car.
    final DriveRoute route;
    try {
      route = DriveRoute.fromGeoJson(text);
    } on Object catch (e) {
      stderr.writeln('not a usable route: $e');
      exit(65);
    }
    stdout.writeln(
      '${(route.line.length / 1000).toStringAsFixed(1)} km, '
      '${route.loop ? 'a loop' : 'open'}, ${route.stops.length} stops',
    );
  }
  final KuksaPublisher publisher = KuksaPublisher(address);
  try {
    await publisher.publishRoute(text);
    stdout.writeln(clear ? 'route cleared' : 'route set: $routePath');
  } on Object catch (e) {
    stderr.writeln('cannot set the route: $e');
    stderr.writeln(
      e is GrpcError && e.code == StatusCode.unavailable
          ? 'Is a databroker running at $address?'
          : 'Does the databroker load the overlay vss/overlay.json?',
    );
    await publisher.close();
    exit(69);
  }
  await publisher.close();
}

Never _usage() {
  stderr.writeln(
    'usage: route --route <file.geojson> | --clear [--address host:port]',
  );
  exit(64);
}
