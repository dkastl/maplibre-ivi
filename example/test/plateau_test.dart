// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_ivi_example/plateau.dart';
import 'package:maplibre_ivi_example/themes.dart';

/// A cut-down OpenMapTiles style: flat footprints and their extrusion.
Map<String, dynamic> _style() => <String, dynamic>{
  'version': 8,
  'sources': <String, dynamic>{
    'openmaptiles': <String, dynamic>{'type': 'vector', 'url': 'omt.json'},
  },
  'layers': <dynamic>[
    <String, dynamic>{'id': 'background', 'type': 'background'},
    <String, dynamic>{
      'id': 'building',
      'type': 'fill',
      'source': 'openmaptiles',
      'source-layer': 'building',
    },
    <String, dynamic>{
      'id': 'building-3d',
      'type': 'fill-extrusion',
      'source': 'openmaptiles',
      'source-layer': 'building',
      'minzoom': 13,
      'filter': <dynamic>['!=', 'hide_3d', true],
      'paint': <String, dynamic>{
        'fill-extrusion-height': <dynamic>['get', 'render_height'],
        'fill-extrusion-opacity': 0.9,
      },
    },
    <String, dynamic>{'id': 'label', 'type': 'symbol'},
  ],
};

List<String> _ids(Map<String, dynamic> style) =>
    (style['layers'] as List<dynamic>)
        .map((dynamic l) => (l as Map<String, dynamic>)['id'] as String)
        .toList();

void main() {
  test('no tiles: the style stays as it is', () {
    final Map<String, dynamic> style = _style();
    usePlateauBuildings(style, tiles: '');
    expect(style, _style());
  });

  test('PLATEAU extrusion replaces the OpenMapTiles one, in its place', () {
    final Map<String, dynamic> style = _style();
    usePlateauBuildings(style, tiles: 'pmtiles://file:///tmp/b.pmtiles');

    expect(_ids(style), <String>[
      'background',
      'building', // flat footprints stay
      'plateau-building-3d',
      'label',
    ]);
    final Map<String, dynamic> source =
        (style['sources'] as Map<String, dynamic>)['plateau']
            as Map<String, dynamic>;
    expect(source['url'], 'pmtiles://file:///tmp/b.pmtiles');
    expect(source['attribution'], plateauRouteAttribution);

    final Map<String, dynamic> layer =
        (style['layers'] as List<dynamic>)[2] as Map<String, dynamic>;
    expect(layer['source'], 'plateau');
    expect(layer['source-layer'], 'building');
    expect(layer['minzoom'], 13);
    expect(layer.containsKey('filter'), isFalse);
    expect(layer['paint'], (_style()['layers'] as List<dynamic>)[2]['paint']);
  });

  test('the themes recolour the PLATEAU buildings', () {
    final Map<String, dynamic> style = _style();
    usePlateauBuildings(style, tiles: 'pmtiles://file:///tmp/b.pmtiles');
    applyTheme(style, MapTheme.night);
    final Map<String, dynamic> layer =
        (style['layers'] as List<dynamic>)[2] as Map<String, dynamic>;
    expect(layer['paint']['fill-extrusion-color'], isA<String>());
  });
}
