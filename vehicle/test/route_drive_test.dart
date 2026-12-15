// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';
import 'dart:math' as math;

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:test/test.dart';

const double _dt = 0.05;

/// Drives one lap (to the stop at its end) and returns every state.
List<VehicleState> _lap(RouteDrive drive, double lengthKm) {
  final List<VehicleState> states = <VehicleState>[];
  double? start;
  for (int i = 0; i < 20 * 60 * 30; i++) {
    final VehicleState s = drive.advance(_dt);
    states.add(s);
    start ??= s.traveledDistance;
    if (s.traveledDistance! - start! > lengthKm - 0.002 && s.speed == 0) {
      break;
    }
  }
  return states;
}

void main() {
  final DriveRoute route = DriveRoute.fromGeoJson(
    File(
      '../example/assets/routes/imperial-palace-loop.geojson',
    ).readAsStringSync(),
  );
  const double lengthKm = 6.567;

  test('a lap keeps to the braking and acceleration limits', () {
    final List<VehicleState> lap = _lap(RouteDrive(route), lengthKm);
    double worst = 0; // m/s², without the very last step to standstill
    double worstBeforeStop = 0; // km/h just before a stop
    for (int i = 1; i < lap.length; i++) {
      final double last = lap[i - 1].speed, now = lap[i].speed;
      if (now > 0) {
        worst = math.max(worst, (now - last).abs() / 3.6 / _dt);
      } else if (last > 0) {
        worstBeforeStop = math.max(worstBeforeStop, last);
      }
    }
    final double km = lap.last.traveledDistance! - lap.first.traveledDistance!;
    expect(km, closeTo(lengthKm, 0.03), reason: 'one lap of the route');
    expect(worst, lessThanOrEqualTo(1.6 + 1e-9)); // the braking limit
    // The last 50 ms step before standstill ends from about 4 to 5 km/h.
    expect(worstBeforeStop, lessThan(5.5));
  });

  test('speed and engine speed vary; some lights are red', () {
    final List<VehicleState> lap = _lap(RouteDrive(route), lengthKm);
    final List<double> moving = <double>[
      for (final VehicleState s in lap)
        if (s.speed > 20) s.speed,
    ];
    final double mean = moving.reduce((a, b) => a + b) / moving.length;
    final double sd = math.sqrt(
      moving.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
          moving.length,
    );
    int stops = 0;
    for (int i = 1; i < lap.length; i++) {
      if (lap[i].speed == 0 && lap[i - 1].speed > 0) stops++;
    }
    final Set<int> rpms = <int>{
      for (final VehicleState s in lap) (s.engineSpeed / 100).round(),
    };
    // ignore: avoid_print
    print(
      'mean ${mean.toStringAsFixed(1)} km/h, sd ${sd.toStringAsFixed(1)}, '
      'stops $stops, rpm bands ${rpms.length}',
    );
    final double fast = moving.where((v) => v > 55).length / moving.length;
    final double top = moving.reduce(math.max);
    // ignore: avoid_print
    print(
      'above 55 km/h: ${(fast * 100).round()} %, '
      'top ${top.toStringAsFixed(1)} km/h',
    );
    expect(fast, greaterThan(0.15), reason: 'about 60 on the long roads');
    expect(top, lessThan(72));
    expect(sd, greaterThan(5), reason: 'not a constant cruise');
    expect(stops, greaterThan(7), reason: "the 6 stops, red lights, lap end");
    expect(rpms.length, greaterThan(15));
  });

  test('the heading changes smoothly on the straights', () {
    final List<VehicleState> lap = _lap(RouteDrive(route), lengthKm);
    double worst = 0; // degrees per metre while above 30 km/h
    for (int i = 1; i < lap.length; i++) {
      final VehicleState s = lap[i];
      if (s.speed <= 30) continue;
      double d = (s.heading - lap[i - 1].heading).abs() % 360;
      if (d > 180) d = 360 - d;
      worst = math.max(worst, d / (s.speed / 3.6 * _dt));
    }
    // A bend at 1.8 m/s² and 30 km/h turns ~1.6 °/m; anything far above
    // would be a jerk of the map.
    expect(worst, lessThan(3));
  });

  test('the turn signals blink for the turns of the loop', () {
    // Passing every stop: no pulling out, only the turns.
    final List<VehicleState> lap = _lap(
      RouteDrive(route, requestChance: 0, waitingChance: 0),
      lengthKm,
    );
    int left = 0, right = 0;
    for (int i = 0; i < lap.length; i++) {
      final VehicleState s = lap[i];
      final VehicleState? p = i > 0 ? lap[i - 1] : null;
      expect(s.indicatorLeft && s.indicatorRight, isFalse);
      // The signal stays on at a red light, so each turn counts once.
      if (s.indicatorLeft && !(p?.indicatorLeft ?? false)) left++;
      if (s.indicatorRight && !(p?.indicatorRight ?? false)) right++;
    }
    // ignore: avoid_print
    print('left turns signalled: $left, right: $right');
    // The loop's crossings and corners: 4 to the left, 6 to the right.
    expect(left, 4);
    expect(right, 6);
  });

  test('at a stop: request, doors, hazards, pulling out', () {
    final RouteDrive drive = RouteDrive(
      route,
      requestChance: 1,
      waitingChance: 0,
      hazardAtStops: true,
    );
    // What the driver sees, each change once, until 40 m after the first
    // stop the bus stood at.
    final List<String> seen = <String>[];
    void see(String what) {
      if (seen.isEmpty || seen.last != what) seen.add(what);
    }

    bool stood = false;
    double? leftAt;
    for (int i = 0; i < 20 * 60 * 10; i++) {
      final VehicleState s = drive.advance(0.05);
      final double km = s.traveledDistance!;
      if (s.speed == 0 && s.doorsOpen) stood = true;
      if (stood && s.speed > 0) leftAt ??= km;
      if (leftAt != null && km - leftAt > 0.04) break;
      if (!stood && s.speed == 0 && !s.hazard) continue; // start, red lights
      expect(s.doorsOpen && s.speed > 0, isFalse, reason: 'doors shut moving');
      expect(s.hazard && s.speed > 0, isFalse);
      see(
        s.doorsOpen
            ? 'doors open${s.stopRequested ? ', requested' : ''}'
            : s.speed == 0
            ? (s.hazard
                  ? 'standing, hazard'
                  : s.indicatorRight
                  ? 'standing, right'
                  : 'standing')
            : s.indicatorRight && stood
            ? 'pulling out'
            : s.stopRequested
            ? 'driving, requested'
            : 'driving',
      );
    }
    expect(seen, <String>[
      'driving',
      'driving, requested',
      'standing, hazard', // the doors still closed
      'doors open', // the request cleared as they open
      'standing, right', // doors closed, hazard off, signalling to go
      'pulling out',
      'driving',
    ]);
  });

  test('a stop nobody wants is passed', () {
    final RouteDrive drive = RouteDrive(
      route,
      requestChance: 0,
      waitingChance: 0,
    );
    for (int i = 0; i < 20 * 60 * 30; i++) {
      final VehicleState s = drive.advance(0.05);
      expect(s.doorsOpen || s.stopRequested, isFalse);
      if (s.traveledDistance! - 12480 > lengthKm) break;
    }
  });

  test('an electric bus: power, regeneration, battery', () {
    final List<VehicleState> lap = _lap(
      RouteDrive(route, electric: true),
      lengthKm,
    );
    final VehicleState first = lap.first, last = lap.last;
    expect(first.isElectric, isTrue);
    expect(first.powertrain, Powertrain.electric);
    double most = 0, least = 0;
    for (final VehicleState s in lap) {
      expect(s.gear, s.speed < 0.5 ? 0 : 1, reason: 'one gear');
      expect(s.engineSpeed, 0);
      most = s.motorPower! > most ? s.motorPower! : most;
      least = s.motorPower! < least ? s.motorPower! : least;
      if (s.speed == 0) expect(s.motorPower, 0);
    }
    // ignore: avoid_print
    print(
      'motor: ${least.round()} to ${most.round()} kW, battery '
      '${first.batteryCharge!.toStringAsFixed(1)} -> '
      '${last.batteryCharge!.toStringAsFixed(1)} %',
    );
    expect(most, inInclusiveRange(80, 250), reason: 'pulling away');
    // Full power only now and then, not all the way.
    final int atFull = lap
        .where((VehicleState s) => s.motorPower! >= 249.5)
        .length;
    expect(atFull, lessThan(lap.length ~/ 10));
    expect(least, inInclusiveRange(-150, -20), reason: 'braking charges');
    // A 6.6 km lap of a city bus: a few kWh of 200, so 1 to 5 %.
    final double usedPercent = first.batteryCharge! - last.batteryCharge!;
    expect(usedPercent, inInclusiveRange(1, 5));
    expect(last.range!, lessThan(first.range!));
  });

  test('a combustion car stays as it was', () {
    final VehicleState s = RouteDrive(route).advance(0.05);
    expect(s.isElectric, isFalse);
    expect(s.powertrain, Powertrain.combustion);
    expect(s.motorPower, isNull);
    expect(s.batteryCharge, isNull);
  });

  test('the simulated drive refuses an open route', () {
    final DriveRoute open = DriveRoute(<(double, double)>[
      (35.68, 139.76),
      (35.69, 139.77),
    ]);
    expect(open.loop, isFalse);
    expect(() => RouteDrive(open), throwsArgumentError);
  });

  test('KUKSA addresses', () {
    expect(parseKuksaAddress('127.0.0.1:55555'), ('127.0.0.1', 55555));
    expect(parseKuksaAddress('databroker'), ('databroker', 55555));
    expect(parseKuksaAddress('[::1]:4000'), ('::1', 4000));
    expect(parseKuksaAddress('::1'), ('::1', 55555));
    expect(() => parseKuksaAddress('host:99999'), throwsFormatException);
  });
}
