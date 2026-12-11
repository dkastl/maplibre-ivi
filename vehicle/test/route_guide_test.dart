// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:test/test.dart';

void main() {
  final DriveRoute route = DriveRoute.fromGeoJson(
    File(
      '../example/assets/routes/imperial-palace-loop.geojson',
    ).readAsStringSync(),
  );

  test('the route file has its stops, in order, on the left', () {
    expect(route.stops.map((RouteStop s) => s.nameEn), <String>[
      'Marunouchi MY PLAZA',
      'Hibiya',
      'Keishicho-mae',
      'Miyakezaka',
      'Mainichi Shimbun',
      'Tokyo Station Marunouchi North Exit',
    ]);
    for (final RouteStop s in route.stops) {
      // Japan drives on the left: the signs stand on the left side.
      expect(s.offset, greaterThan(0), reason: s.name);
      expect(s.offset, lessThan(25), reason: s.name);
    }
  });

  test('a stop far from the route is refused', () {
    expect(
      () => DriveRoute(
        route.points,
        stops: const <StopPoint>[StopPoint('far', 35.70, 139.70)],
      ),
      throwsArgumentError,
    );
  });

  test('a lap: on the route, stopping at each stop, turns ahead', () {
    final RouteDrive drive = RouteDrive(route, waitingChance: 1);
    final RouteGuide guide = RouteGuide(route);
    expect(guide.turns.length, 10, reason: '4 left and 6 right turns');

    final List<int> stoppedAt = <int>[]; // stop indexes, in order
    double worstOff = 0;
    double? lastAlong;
    double? lastToTurn;
    int turnCountdowns = 0;
    double travelled = 0;
    for (int i = 0; i < 20 * 60 * 30 && travelled < 6.5; i++) {
      final VehicleState s = drive.advance(0.05);
      travelled = s.traveledDistance! - 12480;
      final RouteProgress p = guide.update(s);
      worstOff = p.offRoute > worstOff ? p.offRoute : worstOff;
      // Along the route only forwards (it starts again after a lap).
      if (lastAlong != null && p.along < lastAlong - 1) {
        expect(lastAlong - p.along, greaterThan(6000), reason: 'only a lap');
      }
      lastAlong = p.along;
      if (p.atStop &&
          (stoppedAt.isEmpty || stoppedAt.last != p.nextStopIndex)) {
        stoppedAt.add(p.nextStopIndex!);
        expect(p.toStop, lessThan(3));
      }
      if (lastToTurn != null && p.toTurn! > lastToTurn + 50) turnCountdowns++;
      lastToTurn = p.toTurn;
    }
    expect(worstOff, lessThan(1), reason: 'the drive follows the line');
    expect(stoppedAt, <int>[0, 1, 2, 3, 4, 5]);
    expect(turnCountdowns, greaterThanOrEqualTo(9), reason: 'turn after turn');
  });

  test('off the route, nothing comes next', () {
    final RouteGuide guide = RouteGuide(route);
    final RouteProgress p = guide.update(
      const VehicleState(
        latitude: 35.70,
        longitude: 139.70,
        heading: 0,
        speed: 0,
        engineSpeed: 0,
        gear: 0,
      ),
    );
    expect(p.offRoute, greaterThan(RouteGuide.offRouteAfter));
    expect(p.nextStop, isNull);
    expect(p.nextTurn, isNull);
  });

  test('a slice of the line wraps round the loop', () {
    final RouteLine line = route.line;
    final List<(double, double)> part = line.slice(
      line.length - 100,
      line.length + 100,
    );
    expect(part.length, greaterThan(2));
    expect(part.first, isNot(part.last));
  });
}
