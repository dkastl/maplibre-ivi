// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:fixnum/fixnum.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:maplibre_ivi_vehicle/src/generated/kuksa/val/v2/types.pb.dart';
import 'package:maplibre_ivi_vehicle/src/generated/kuksa/val/v2/val.pb.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'package:test/test.dart';

/// One message with one value, as KUKSA Databroker sends them; [stampMs]
/// is its timestamp, none when null.
(SubscribeResponse, int) _msg(
  String path,
  Value value,
  int? stampMs, {
  int waitMs = 1,
}) {
  final Datapoint dp = stampMs == null
      ? Datapoint(value: value)
      : Datapoint(
          timestamp: Timestamp(
            seconds: Int64(stampMs ~/ 1000),
            nanos: (stampMs % 1000) * 1000000,
          ),
          value: value,
        );
  return (
    SubscribeResponse(
      entries: <MapEntry<String, Datapoint>>[
        MapEntry<String, Datapoint>(path, dp),
      ],
    ),
    waitMs,
  );
}

(SubscribeResponse, int) _lat(double v, int? stamp, {int waitMs = 1}) =>
    _msg(VssPath.latitude, Value(double_18: v), stamp, waitMs: waitMs);
(SubscribeResponse, int) _lon(double v, int? stamp, {int waitMs = 1}) =>
    _msg(VssPath.longitude, Value(double_18: v), stamp, waitMs: waitMs);
(SubscribeResponse, int) _speed(double v, int? stamp, {int waitMs = 1}) =>
    _msg(VssPath.speed, Value(float: v), stamp, waitMs: waitMs);

/// Feeds the messages, each followed by its wait, and returns the
/// positions reported.
List<(double, double)> _feed(List<(SubscribeResponse, int)> steps) {
  final List<(double, double)> seen = <(double, double)>[];
  fakeAsync((FakeAsync async) {
    final StreamController<SubscribeResponse> responses =
        StreamController<SubscribeResponse>();
    final KuksaVehicleSignals signals = KuksaVehicleSignals.fromResponses(
      responses.stream,
    );
    signals.states.listen(
      (VehicleState s) => seen.add((s.latitude, s.longitude)),
    );
    for (final (SubscribeResponse r, int waitMs) in steps) {
      responses.add(r);
      async.elapse(Duration(milliseconds: waitMs));
    }
    signals.close();
    async.flushMicrotasks();
  });
  return seen;
}

void main() {
  const List<(double, double)> pairs = <(double, double)>[
    (35.0, 139.0),
    (35.1, 139.1),
    (35.2, 139.2),
  ];

  test('never a new latitude with the old longitude', () {
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      _speed(30, 1000),
      _lat(35.0, 1000),
      _lon(139.0, 1001, waitMs: 100),
      // The 40 ms timer, started by the speed, passes between the new
      // latitude and the new longitude.
      _speed(31, 1100, waitMs: 20),
      _lat(35.1, 1120, waitMs: 60),
      _lon(139.1, 1121, waitMs: 10),
    ]);
    expect(seen, everyElement(isIn(pairs)));
    expect(seen.last, (35.1, 139.1));
  });

  test('a lost longitude: the lone latitude is skipped', () {
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      _lat(35.0, 1000),
      _lon(139.0, 1001, waitMs: 100),
      _speed(31, 1100),
      _lat(35.1, 1101, waitMs: 100), // its longitude never comes
      _speed(32, 1200),
      _lat(35.2, 1201),
      _lon(139.2, 1202, waitMs: 10),
    ]);
    expect(seen, everyElement(isIn(pairs)));
    expect(seen, isNot(contains((35.1, 139.0))));
    expect(seen, isNot(contains((35.1, 139.2))));
    expect(seen.last, (35.2, 139.2));
  });

  test('a lost latitude: the lone longitude is not paired later', () {
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      _lat(35.0, 1000),
      _lon(139.0, 1001, waitMs: 100),
      _lon(139.1, 1101, waitMs: 100), // its latitude never comes
      _lat(35.2, 1201),
      _lon(139.2, 1202, waitMs: 10),
    ]);
    expect(seen, everyElement(isIn(pairs)));
    expect(seen, isNot(contains((35.2, 139.1))));
    expect(seen.last, (35.2, 139.2));
  });

  test('without timestamps, by arrival time', () {
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      _lat(35.0, null),
      _lon(139.0, null, waitMs: 100),
      _lat(35.1, null, waitMs: 100), // its longitude never comes
      _lat(35.2, null),
      _lon(139.2, null, waitMs: 10),
    ]);
    expect(seen, everyElement(isIn(pairs)));
    expect(seen.last, (35.2, 139.2));
  });

  test('a slow feeder, below 1 Hz', () {
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      _lat(35.0, 1000),
      _lon(139.0, 1001, waitMs: 2000),
      _lat(35.1, 3000),
      _lon(139.1, 3001, waitMs: 2000),
      _lat(35.2, 5000),
      _lon(139.2, 5001, waitMs: 100),
    ]);
    expect(seen, everyElement(isIn(pairs)));
    expect(seen, containsAllInOrder(pairs));
  });

  test('a lost longitude on a slow feeder and after a pause', () {
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      _lat(35.0, 1000),
      _lon(139.0, 1001, waitMs: 2000),
      _lat(35.1, 3000, waitMs: 2000), // its longitude never comes
      _lat(35.2, 5000),
      _lon(139.2, 5001, waitMs: 100),
    ]);
    expect(seen, everyElement(isIn(pairs)));
    expect(seen.last, (35.2, 139.2));
  });

  test('never a position with a missing coordinate', () {
    // Latitudes alone from the start: no position is known to keep a
    // longitude from.
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      for (int i = 0; i < 20; i++) _lat(35.0 + i / 100, null, waitMs: 100),
    ]);
    expect(seen, isEmpty);
  });

  test('both in one message, timestamps far apart', () {
    // The first message after subscribing holds the stored values; a
    // feeder that sends only changes set the longitude long ago.
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      (
        SubscribeResponse(
          entries: <MapEntry<String, Datapoint>>[
            _lat(35.0, 90000).$1.entries.entries.first,
            _lon(139.0, 1000).$1.entries.entries.first,
          ],
        ),
        100,
      ),
      for (int i = 1; i <= 15; i++)
        _lat(35.0 + i / 100, 90000 + i * 100, waitMs: 100),
    ]);
    expect(seen.first, (35.0, 139.0));
    expect(seen.last, (35.15, 139.0));
    expect(seen.where(((double, double) p) => p.$2 != 139.0), isEmpty);
  });

  test('a lost latitude at 30 Hz', () {
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      for (int i = 0; i < 10; i++) ...<(SubscribeResponse, int)>[
        _lat(35.0 + i / 100, 1000 + i * 33),
        _lon(139.0 + i / 100, 1001 + i * 33, waitMs: 32),
      ],
      _lon(139.1, 1331, waitMs: 32), // its latitude never comes
      _lat(35.11, 1364),
      _lon(139.11, 1365, waitMs: 32),
    ]);
    expect(seen, isNot(contains((35.11, 139.1))));
    for (final (double lat, double lon) in seen) {
      expect((lon - 139 - (lat - 35)).abs(), lessThan(1e-9));
    }
    expect(seen.last, (35.11, 139.11));
  });

  test('a timestamp on one half only', () {
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      _lat(35.0, 1000),
      _lon(139.0, null, waitMs: 100),
      _lat(35.1, 1100),
      _lon(139.1, null, waitMs: 100),
    ]);
    expect(seen, everyElement(isIn(pairs)));
    expect(seen.last, (35.1, 139.1));
  });

  test('a feeder that sends only what changed', () {
    // Driving due north: the longitude never changes after the first.
    final List<(double, double)> seen = _feed(<(SubscribeResponse, int)>[
      _lat(35.0, null),
      _lon(139.0, null, waitMs: 100),
      for (int i = 1; i <= 15; i++) _lat(35.0 + i / 100, null, waitMs: 100),
    ]);
    // After a second without a longitude, latitudes are taken alone.
    expect(seen.last, (35.15, 139.0));
    expect(seen.where(((double, double) p) => p.$2 != 139.0), isEmpty);
  });
  test('doors, hazard and stop request', () {
    final List<VehicleState> seen = <VehicleState>[];
    fakeAsync((FakeAsync async) {
      final StreamController<SubscribeResponse> responses =
          StreamController<SubscribeResponse>();
      KuksaVehicleSignals.fromResponses(
        responses.stream,
      ).states.listen(seen.add);
      void send((SubscribeResponse, int) m) {
        responses.add(m.$1);
        async.elapse(const Duration(milliseconds: 100));
      }

      send(_lat(35.68, 1000));
      send(_lon(139.76, 1000));
      send(_msg(VssPath.stopRequest, Value(bool_12: true), 1100));
      send(_msg(VssPath.hazard, Value(bool_12: true), 1200));
      send(_msg(VssPath.doorRear, Value(bool_12: true), 1300));
      send(_msg(VssPath.stopRequest, Value(bool_12: false), 1300));
      send(_msg(VssPath.doorRear, Value(bool_12: false), 1400));
    });
    final VehicleState doorsOpen = seen.firstWhere(
      (VehicleState s) => s.doorsOpen,
    );
    expect(doorsOpen.hazard, isTrue);
    expect(doorsOpen.doorRearOpen && !doorsOpen.doorFrontOpen, isTrue);
    expect(seen.any((VehicleState s) => s.stopRequested), isTrue);
    expect(seen.last.doorsOpen || seen.last.stopRequested, isFalse);
  });
  test('electric drive signals', () {
    final List<VehicleState> seen = <VehicleState>[];
    fakeAsync((FakeAsync async) {
      final StreamController<SubscribeResponse> responses =
          StreamController<SubscribeResponse>();
      KuksaVehicleSignals.fromResponses(
        responses.stream,
      ).states.listen(seen.add);
      void send((SubscribeResponse, int) m) {
        responses.add(m.$1);
        async.elapse(const Duration(milliseconds: 100));
      }

      send(_lat(35.68, 1000));
      send(_lon(139.76, 1000));
      send(_msg(VssPath.batteryCharge, Value(float: 81.5), 1100));
      send(_msg(VssPath.motorPower, Value(int32: -42), 1200));
      send(_msg(VssPath.powertrainType, Value(string: 'ELECTRIC'), 1300));
    });
    final VehicleState chargeOnly = seen.firstWhere(
      (VehicleState s) => s.batteryCharge != null,
    );
    expect(chargeOnly.powertrain, isNull);
    expect(chargeOnly.isElectric, isTrue, reason: 'a battery says electric');
    expect(seen.last.powertrain, Powertrain.electric);
    expect(seen.last.motorPower, -42);
    expect(seen.last.batteryCharge, closeTo(81.5, 0.01));
  });

  test('reads the fuel level', () {
    final List<VehicleState> seen = <VehicleState>[];
    fakeAsync((FakeAsync async) {
      final StreamController<SubscribeResponse> responses =
          StreamController<SubscribeResponse>();
      KuksaVehicleSignals.fromResponses(
        responses.stream,
      ).states.listen(seen.add);
      void send((SubscribeResponse, int) m) {
        responses.add(m.$1);
        async.elapse(const Duration(milliseconds: 100));
      }

      send(_lat(35.68, 1000));
      send(_lon(139.76, 1000));
      send(_msg(VssPath.fuelLevel, Value(uint32: 64), 1100));
    });
    expect(seen.last.fuelLevel, 64);
    expect(seen.last.isElectric, isFalse);
  });
}
