// An open route, as another app sets it over KUKSA: a trip from its first
// stop to its last, not a loop.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:test/test.dart';

// Metres north and east of a place near Tokyo Station, as latitude and
// longitude.
const double _lat0 = 35.68, _lon0 = 139.76;
final double _mPerDegLon = 111320 * math.cos(_lat0 * math.pi / 180);
(double, double) _at(double north, double east) =>
    (_lat0 + north / 111320, _lon0 + east / _mPerDegLon);

List<double> _lonLat((double, double) p) => <double>[p.$2, p.$1];

/// 600 m north, a right turn, 600 m east; a stop on each leg, on the left.
String _openRouteGeoJson() => jsonEncode(<String, dynamic>{
  'type': 'FeatureCollection',
  'features': <dynamic>[
    <String, dynamic>{
      'type': 'Feature',
      'properties': <String, dynamic>{},
      'geometry': <String, dynamic>{
        'type': 'LineString',
        'coordinates': <dynamic>[
          for (final (double, double) p in <(double, double)>[
            _at(0, 0),
            _at(300, 0),
            _at(600, 0),
            _at(600, 300),
            _at(600, 600),
          ])
            _lonLat(p),
        ],
      },
    },
    for (final (String name, (double, double) p)
        in <(String, (double, double))>[
          ('North', _at(300, -8)),
          ('East', _at(608, 400)),
        ])
      <String, dynamic>{
        'type': 'Feature',
        'properties': <String, dynamic>{'kind': 'stop', 'name': name},
        'geometry': <String, dynamic>{
          'type': 'Point',
          'coordinates': _lonLat(p),
        },
      },
  ],
});

VehicleState _state(
  double north,
  double east, {
  double heading = 0,
  double speed = 8,
}) {
  final (double lat, double lon) = _at(north, east);
  return VehicleState(
    latitude: lat,
    longitude: lon,
    heading: heading,
    speed: speed,
    engineSpeed: 1200,
    gear: 3,
  );
}

void main() {
  final DriveRoute route = DriveRoute.fromGeoJson(_openRouteGeoJson());

  test('an open line is read as an open route with its stops', () {
    expect(route.loop, isFalse);
    expect(route.line.loop, isFalse);
    // Not closed back to the start: 1200 m, not 1200 + 850.
    expect(route.line.length, closeTo(1200, 1));
    expect(route.stops.map((RouteStop s) => s.name), <String>['North', 'East']);
    expect(route.stops[0].along, closeTo(300, 1));
    expect(route.stops[1].along, closeTo(1000, 1));
  });

  test('the demo loop is still a loop', () {
    final DriveRoute loop = DriveRoute.fromGeoJson(
      File(
        '../example/assets/routes/imperial-palace-loop.geojson',
      ).readAsStringSync(),
    );
    expect(loop.loop, isTrue);
    expect(loop.line.loop, isTrue);
  });

  test('distances stop at the ends of an open line', () {
    final RouteLine line = route.line;
    final (double x, double y) = line.pointAt(5000);
    expect(x, closeTo(600, 0.5));
    expect(y, closeTo(600, 0.5));
    expect(line.pointAt(-50).$2, closeTo(0, 0.5));
    // Heading at the very ends: the first and the last leg's.
    expect(line.headingAt(0), closeTo(0, 1e-6));
    expect(line.headingAt(1200), closeTo(math.pi / 2, 1e-6));
    expect(line.forward(1000, 300), -700);
    // A slice past the end stops at the end, without wrapping to the start.
    final List<(double, double)> slice = line.slice(1100, 3000);
    expect(slice.length, 2);
    expect(slice.last.$2, closeTo(_at(600, 600).$2, 1e-7));
    // One right turn, no turn made up at the ends.
    final List<RouteTurn> turns = line.findTurns();
    expect(turns.length, 1);
    expect(turns.single.right, isTrue);
    expect(turns.single.corner, closeTo(600, 15));
  });

  test('next turn and stop up to the end, then nothing', () {
    final RouteGuide guide = RouteGuide(route);

    RouteProgress p = guide.update(_state(50, 0));
    expect(p.nextStop?.name, 'North');
    expect(p.toStop, closeTo(250, 2));
    expect(p.nextTurn?.right, isTrue);

    p = guide.update(_state(450, 0));
    expect(p.nextStop?.name, 'East');
    expect(p.nextTurn, isNotNull);

    // After the turn and before the last stop: no turn comes any more.
    p = guide.update(_state(600, 200, heading: 90));
    expect(p.nextTurn, isNull);
    expect(p.nextStop?.name, 'East');
    expect(p.toStop, closeTo(200, 2));

    // Past the last stop: nothing comes next.
    p = guide.update(_state(600, 500, heading: 90));
    expect(p.nextStop, isNull);
    expect(p.toStop, isNull);
    expect(p.nextTurn, isNull);
    expect(p.offRoute, lessThan(1));

    // At the end and a little beyond it: still nothing, nothing breaks.
    p = guide.update(_state(600, 600, heading: 90));
    expect(p.along, closeTo(1200, 1));
    expect(p.nextStop, isNull);
    p = guide.update(_state(600, 620, heading: 90));
    expect(p.along, closeTo(1200, 1));
    expect(p.nextStop, isNull);
    expect(p.nextTurn, isNull);
  });

  test('the last stop stays next while the bus stands at it', () {
    final RouteGuide guide = RouteGuide(route);
    guide.update(_state(600, 300, heading: 90));
    // Standing 5 m past the sign of "East" (400 m along the second leg).
    final (double lat, double lon) = _at(600, 405);
    final RouteProgress p = guide.update(
      VehicleState(
        latitude: lat,
        longitude: lon,
        heading: 90,
        speed: 0,
        engineSpeed: 750,
        gear: 0,
      ),
    );
    expect(p.nextStop?.name, 'East');
    expect(p.atStop, isTrue);
  });

  test('a "loop" property decides over the 20 m rule', () {
    // Ends 10 m from its start: a loop by the rule, open as marked.
    final List<(double, double)> nearlyRound = <(double, double)>[
      _at(0, 0),
      _at(300, 0),
      _at(300, 300),
      _at(0, 300),
      _at(0, 10),
    ];
    expect(DriveRoute(nearlyRound).loop, isTrue);
    final DriveRoute open = DriveRoute(nearlyRound, loop: false);
    expect(open.loop, isFalse);
    expect(open.line.length, closeTo(1190, 1));
    // A loop whose end is far from its start would make the car jump.
    expect(
      () => DriveRoute(<(double, double)>[_at(0, 0), _at(500, 0)], loop: true),
      throwsArgumentError,
    );
    // Read from the line's Feature.
    final Map<String, dynamic> geojson =
        jsonDecode(_openRouteGeoJson()) as Map<String, dynamic>;
    final List<dynamic> features = geojson['features'] as List<dynamic>;
    features.first['geometry']['coordinates'] = <dynamic>[
      for (final (double, double) p in nearlyRound) _lonLat(p),
    ];
    features.first['properties'] = <String, dynamic>{'loop': false};
    features.removeRange(1, features.length);
    expect(DriveRoute.fromGeoJson(jsonEncode(geojson)).loop, isFalse);
  });

  test('the same open trip again, from a start close to its end', () {
    // Ends 30 m from its start, as a trip back to another bay of the same
    // terminal.
    final DriveRoute trip = DriveRoute(<(double, double)>[
      _at(0, 0),
      _at(300, 0),
      _at(300, 30),
      _at(0, 30),
    ]);
    expect(trip.loop, isFalse);
    final RouteGuide guide = RouteGuide(trip);
    // At the end, then slowly (no heading) to the start and 20 m into the
    // next run.
    RouteProgress p = guide.update(_state(0, 30, heading: 180));
    expect(p.along, closeTo(630, 1));
    p = guide.update(_state(20, 0, speed: 2));
    expect(p.along, closeTo(20, 1));
  });
}
