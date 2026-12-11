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
    final List<VehicleState> lap = _lap(RouteDrive(route), lengthKm);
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

  test('an open route is refused', () {
    expect(
      () => DriveRoute(<(double, double)>[(35.68, 139.76), (35.69, 139.77)]),
      throwsArgumentError,
    );
  });

  test('KUKSA addresses', () {
    expect(parseKuksaAddress('127.0.0.1:55555'), ('127.0.0.1', 55555));
    expect(parseKuksaAddress('databroker'), ('databroker', 55555));
    expect(parseKuksaAddress('[::1]:4000'), ('::1', 4000));
    expect(parseKuksaAddress('::1'), ('::1', 55555));
    expect(() => parseKuksaAddress('host:99999'), throwsFormatException);
  });
}
