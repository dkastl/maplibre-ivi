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
  test('where the elevation comes from', () {
    expect(findElevation(null, null), mapterhornUrl);
    expect(findElevation('', null), mapterhornUrl);
    expect(findElevation('0', '/data'), '');
    expect(
      findElevation('https://a.b/tiles.json', null),
      'https://a.b/tiles.json',
    );
    expect(
      findElevation('https://a.b/e.pmtiles', null),
      'pmtiles://https://a.b/e.pmtiles',
    );
    expect(
      findElevation('pmtiles://https://a.b/e.pmtiles', null),
      'pmtiles://https://a.b/e.pmtiles',
    );
    expect(findElevation('/no/such.pmtiles', null), '');

    final Directory dir = Directory.systemTemp.createTempSync('elevation 高さ');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(findElevation(null, dir.path), '', reason: 'none in the folder');
    final File file = File('${dir.path}/elevation.pmtiles')..createSync();
    final String url = 'pmtiles://${file.uri}';
    expect(url, startsWith('pmtiles://file:///'));
    expect(findElevation(null, dir.path), url);
    expect(findElevation(file.path, null), url);
  });

  test('online, no tiles are asked for that Mapterhorn lacks in Japan', () {
    final Map<String, dynamic> style = _style();
    addHillshade(style, tiles: mapterhornUrl);
    final Map<String, dynamic> source =
        (style['sources'] as Map<String, dynamic>)[elevationSource]
            as Map<String, dynamic>;
    expect(source['tiles'], <String>[mapterhornUrl]);
    expect(source['maxzoom'], 16);
    expect(source.containsKey('url'), isFalse);
  });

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

  test('3D ground uses the elevation source, and only if there is one', () {
    final Map<String, dynamic> style = _style();
    expect(addTerrain(style, wanted: true), isFalse);
    expect(style, _style());
    addHillshade(style, tiles: 'x://y');
    expect(addTerrain(style, wanted: false), isFalse);
    expect(style.containsKey('terrain'), isFalse);
    expect(addTerrain(style, wanted: true), isTrue);
    expect(
      (style['terrain'] as Map<String, dynamic>)['source'],
      elevationSource,
    );
  });

  test('over 3D ground, roads in tunnels are dashed, without edges', () {
    final Map<String, dynamic> style = _style();
    Map<String, dynamic> road(String id) => <String, dynamic>{
      'id': id,
      'type': 'line',
      'source-layer': 'transportation',
      'paint': <String, dynamic>{},
    };
    (style['layers'] as List<dynamic>).addAll(<dynamic>[
      road('tunnel_minor_casing'),
      road('tunnel_minor'),
      road('road_minor'),
    ]);
    addHillshade(style, tiles: 'x://y');
    addTerrain(style, wanted: true);
    final Map<String, Map<String, dynamic>> layers =
        <String, Map<String, dynamic>>{
          for (final Map<String, dynamic> l in _layers(style))
            l['id'] as String: l,
        };
    expect(layers.containsKey('tunnel_minor_casing'), isFalse);
    expect(layers['tunnel_minor']!['paint'], contains('line-dasharray'));
    expect(layers['road_minor']!['paint'], isEmpty);
  });

  test('the tunnel route names its tunnel', () {
    final DriveRoute route = DriveRoute.fromGeoJson(
      File(driveRoutes['hakone-tunnel']!).readAsStringSync(),
    );
    final (double from, double to) = route.tunnels.single;
    // The entrances of the tunnel on Route 138, from OpenStreetMap.
    for (final (double along, double lat, double lon)
        in <(double, double, double)>[
          (from, 35.2587457, 139.0400777),
          (to, 35.2595306, 139.0394281),
        ]) {
      final (double x, double y) = route.line.pointAt(along);
      final (double ex, double ey) = route.line.toXY(lat, lon);
      expect((x - ex).abs() + (y - ey).abs(), lessThan(3));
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
