// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_ivi_example/drive.dart';
import 'package:maplibre_ivi_example/elevation.dart';
import 'package:maplibre_ivi_example/themes.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

Map<String, dynamic> _style() => <String, dynamic>{
  'version': 8,
  'sources': <String, dynamic>{},
  'layers': <dynamic>[
    <String, dynamic>{'id': 'background', 'type': 'background'},
    <String, dynamic>{'id': 'wood', 'source-layer': 'landcover'},
    <String, dynamic>{'id': 'lake', 'source-layer': 'water'},
    <String, dynamic>{'id': 'road', 'source-layer': 'transportation'},
  ],
};

List<Map<String, dynamic>> _layers(Map<String, dynamic> style) =>
    (style['layers'] as List<dynamic>).cast<Map<String, dynamic>>();

void main() {
  test('no tiles: the style stays as it is', () {
    final Map<String, dynamic> style = _style();
    addHillshade(style, tiles: '');
    expect(style, _style());
  });

  test('slopes are shaded over the land, below water and roads', () {
    final Map<String, dynamic> style = _style();
    addHillshade(style, tiles: 'pmtiles://file:///tmp/e.pmtiles');
    expect(_layers(style).map((Map<String, dynamic> l) => l['id']), <String>[
      'background',
      'wood',
      'hillshade',
      'lake',
      'road',
    ]);
    final Map<String, dynamic> source =
        (style['sources'] as Map<String, dynamic>)[elevationSource]
            as Map<String, dynamic>;
    expect(source['encoding'], 'terrarium');
    expect(source['tileSize'], 512);
    expect(source['attribution'], contains('国土地理院'));
  });

  test('the light on the slopes is the sun of the theme', () {
    for (final (MapTheme theme, double azimuth) in <(MapTheme, double)>[
      (MapTheme.day, 210),
      (MapTheme.golden, 270),
      (MapTheme.night, 315),
    ]) {
      final Map<String, dynamic> style = _style();
      addHillshade(style, theme: theme, tiles: 'x://y');
      expect(
        (_layers(style)[2]['paint']
            as Map<String, dynamic>)['hillshade-illumination-direction'],
        azimuth,
      );
    }
  });

  test('every route can be driven', () {
    for (final String asset in driveRoutes.values) {
      final DriveRoute route = DriveRoute.fromGeoJson(
        File(asset).readAsStringSync(),
      );
      expect(route.line.length, greaterThan(5000), reason: asset);
      // The simulated drive goes round and round.
      expect(route.loop, isTrue, reason: asset);
    }
  });
}
