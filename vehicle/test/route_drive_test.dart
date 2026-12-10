// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';
import 'dart:math' as math;

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:test/test.dart';

void main() {
  final DriveRoute route = DriveRoute.fromGeoJson(
    File(
      '../example/assets/routes/imperial-palace-loop.geojson',
    ).readAsStringSync(),
  );

  test('a lap keeps to the braking and acceleration limits and ends '
      'stopped', () {
    final RouteDrive drive = RouteDrive(route);
    const double dt = 0.05;
    double last = 0;
    double worst = 0; // m/s², without the very last step to standstill
    double lastBeforeStop = 0;
    double distance = 0;
    bool moved = false;
    int stops = 0;
    for (int i = 0; i < 20 * 60 * 20 && stops == 0; i++) {
      final VehicleState s = drive.advance(dt);
      if (s.speed > 0) {
        worst = math.max(worst, (s.speed - last).abs() / 3.6 / dt);
      } else if (last > 0) {
        lastBeforeStop = last;
      }
      distance += s.speed / 3.6 * dt;
      if (s.speed > 5) moved = true;
      if (moved && s.speed == 0 && last > 0) stops++;
      last = s.speed;
    }
    expect(stops, 1, reason: 'the car stops at the end of the lap');
    expect(distance, closeTo(6567, 30), reason: 'one lap of the route');
    expect(worst, lessThanOrEqualTo(1.6 + 1e-9)); // the braking limit
    expect(lastBeforeStop, lessThan(5), reason: 'km/h just before stopping');
  });

  test('the heading changes smoothly on the straights', () {
    final RouteDrive drive = RouteDrive(route);
    double? last;
    double worst = 0; // degrees per metre while above 30 km/h
    for (int i = 0; i < 20 * 60 * 20; i++) {
      final VehicleState s = drive.advance(0.05);
      if (last != null && s.speed > 30) {
        double d = (s.heading - last).abs() % 360;
        if (d > 180) d = 360 - d;
        worst = math.max(worst, d / (s.speed / 3.6 * 0.05));
      }
      last = s.heading;
    }
    // A bend at 1.8 m/s² and 30 km/h turns ~1.6 °/m; anything far above
    // would be a jerk of the map.
    expect(worst, lessThan(3));
  });

  test('the turn signals blink for the turns of the loop', () {
    final RouteDrive drive = RouteDrive(route);
    int left = 0, right = 0;
    bool wasLeft = false, wasRight = false;
    bool moved = false;
    for (int i = 0; i < 20 * 60 * 20; i++) {
      final VehicleState s = drive.advance(0.05);
      if (s.speed > 5) moved = true;
      if (moved && s.speed == 0) break; // one lap
      expect(s.indicatorLeft && s.indicatorRight, isFalse);
      if (s.indicatorLeft && !wasLeft) left++;
      if (s.indicatorRight && !wasRight) right++;
      wasLeft = s.indicatorLeft;
      wasRight = s.indicatorRight;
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
