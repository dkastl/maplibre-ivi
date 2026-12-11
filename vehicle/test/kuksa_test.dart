// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';

import 'package:fixnum/fixnum.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:maplibre_ivi_vehicle/src/generated/kuksa/val/v2/types.pb.dart';
import 'package:maplibre_ivi_vehicle/src/generated/kuksa/val/v2/val.pb.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'package:test/test.dart';

SubscribeResponse _response(int stampMs, Map<String, Value> values) {
  final Timestamp stamp = Timestamp(
    seconds: Int64(stampMs ~/ 1000),
    nanos: (stampMs % 1000) * 1000000,
  );
  return SubscribeResponse(
    entries: <MapEntry<String, Datapoint>>[
      for (final MapEntry<String, Value> e in values.entries)
        MapEntry<String, Datapoint>(
          e.key,
          Datapoint(timestamp: stamp, value: e.value),
        ),
    ],
  );
}

void main() {
  test('never reports a new latitude with the old longitude', () async {
    final StreamController<SubscribeResponse> responses =
        StreamController<SubscribeResponse>();
    final KuksaVehicleSignals signals = KuksaVehicleSignals.fromResponses(
      responses.stream,
    );
    final List<VehicleState> seen = <VehicleState>[];
    final StreamSubscription<VehicleState> sub = signals.states.listen(
      seen.add,
    );
    Future<void> send(int stamp, Map<String, Value> values, int waitMs) async {
      responses.add(_response(stamp, values));
      await Future<void>.delayed(Duration(milliseconds: waitMs));
    }

    // Update 1, complete.
    await send(1000, <String, Value>{
      VssPath.speed: Value(float: 30),
      VssPath.latitude: Value(double_18: 35.0),
      VssPath.longitude: Value(double_18: 139.0),
    }, 10);
    // Update 2 in three parts, the timer's 40 ms passing between the new
    // latitude and the new longitude.
    await send(1100, <String, Value>{VssPath.speed: Value(float: 31)}, 20);
    await send(1100, <String, Value>{
      VssPath.latitude: Value(double_18: 35.1),
    }, 60);
    await send(1100, <String, Value>{
      VssPath.longitude: Value(double_18: 139.1),
    }, 10);

    final List<(double, double)> positions = <(double, double)>[
      for (final VehicleState s in seen) (s.latitude, s.longitude),
    ];
    expect(positions, isNotEmpty);
    for (final (double lat, double lon) in positions) {
      expect(
        <(double, double)>[(35.0, 139.0), (35.1, 139.1)],
        contains((lat, lon)),
        reason: 'a half-updated position ($lat, $lon)',
      );
    }
    expect(positions.last, (35.1, 139.1));
    await sub.cancel();
    await signals.close();
    await responses.close();
  });
}
