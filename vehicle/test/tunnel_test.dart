// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:convert';

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:test/test.dart';

/// A square loop, about 890 m on a side north and 730 m east; [tunnels] as
/// in the GeoJSON, as text: JSON can hold numbers Dart reads as infinite.
DriveRoute _route(String tunnels) => DriveRoute.fromGeoJson(
  '{"type":"Feature","properties":{"tunnels":$tunnels},'
  '"geometry":${jsonEncode(<String, dynamic>{
    'type': 'LineString',
    'coordinates': <List<double>>[
      <double>[139.000, 35.000],
      <double>[139.000, 35.008],
      <double>[139.008, 35.008],
      <double>[139.008, 35.000],
      <double>[139.000, 35.000],
    ],
  })}}',
);

void main() {
  test('tunnels on the route are kept', () {
    expect(_route('[[20,120],[300.5,400]]').tunnels, <(double, double)>[
      (20, 120),
      (300.5, 400),
    ]);
  });

  test('broken tunnels are left out, and the route still works', () {
    final DriveRoute route = _route(
      '[[0,1e999],[0,1e17],[-5,10],[50,40],[7,7],[310],["a","b"],"a",5,null,'
      '[20,120]]',
    );
    expect(route.tunnels, <(double, double)>[(20, 120)]);
    expect(_route('"none"').tunnels, isEmpty);
  });

  test('near a tunnel, also across the start of the loop', () {
    final DriveRoute route = _route('[[20,120]]');
    final double length = route.line.length;
    bool near(double along) => route.nearTunnel(along, before: 100, after: 50);
    expect(near(70), isTrue);
    expect(near(5), isTrue);
    expect(near(length - 40), isTrue, reason: '60 m before it');
    expect(near(length - 90), isFalse);
    expect(near(160), isTrue);
    expect(near(180), isFalse);
    expect(route.nearTunnel(19), isFalse);
  });

  test('near a tunnel that ends just before the lap does', () {
    final double length = _route('[]').line.length;
    final DriveRoute route = _route('[[${length - 60},${length - 10}]]');
    expect(route.nearTunnel(5, after: 50), isTrue, reason: '15 m after it');
    expect(route.nearTunnel(60, after: 50), isFalse);
  });

  test('an end a few metres past the route is moved onto it', () {
    final double length = _route('[]').line.length;
    expect(
      _route('[[100,${length + 5}],[100,${length + 50}]]').tunnels,
      <(double, double)>[(100, length)],
    );
  });

  test('on an open route, nothing wraps round', () {
    final DriveRoute route = DriveRoute(
      const <(double, double)>[(35.000, 139.000), (35.010, 139.000)],
      tunnels: const <(double, double)>[(20, 120)],
    );
    expect(route.loop, isFalse);
    expect(route.nearTunnel(1100, before: 100, after: 50), isFalse);
    expect(route.nearTunnel(5, before: 100, after: 50), isTrue);
  });
}
