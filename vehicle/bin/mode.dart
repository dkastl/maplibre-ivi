// Sets the demo mode in a KUKSA.val databroker, as the app on the centre
// display would: the cluster demo and the feeder follow it at once.
//
//   dart run maplibre_ivi_vehicle:mode drive|route|shuttle \
//       [--address 127.0.0.1:55555]
//
// The databroker must load the overlay vss/overlay.json.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'package:grpc/grpc.dart';

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

Future<void> main(List<String> args) async {
  DemoMode? mode;
  String address = '127.0.0.1:55555';
  for (int i = 0; i < args.length; i++) {
    String next() => i + 1 < args.length ? args[++i] : _usage();
    switch (args[i]) {
      case '--address':
        address = next();
      default:
        if (mode != null) _usage();
        mode = DemoMode.parse(args[i]) ?? _usage();
    }
  }
  if (mode == null) _usage();

  final KuksaPublisher publisher = KuksaPublisher(address);
  try {
    await publisher.publishDemoMode(mode);
    stdout.writeln('demo mode set: ${mode.id} (${mode.label})');
  } on Object catch (e) {
    stderr.writeln('cannot set the demo mode: $e');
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
  stderr.writeln('usage: mode drive|route|shuttle [--address host:port]');
  exit(64);
}
