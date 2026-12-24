// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_ivi_example/plateau.dart';
import 'package:maplibre_ivi_example/route_view.dart';
import 'package:maplibre_ivi_example/themes.dart';
import 'package:maplibre_ivi_example/trees.dart';

Map<String, dynamic> _style() => <String, dynamic>{
  'version': 8,
  'sources': <String, dynamic>{},
  'layers': <dynamic>[
    <String, dynamic>{'id': 'background', 'type': 'background'},
    <String, dynamic>{
      'id': 'building-3d',
      'type': 'fill-extrusion',
      'source': 'openmaptiles',
      'source-layer': 'building',
      'paint': <String, dynamic>{'fill-extrusion-opacity': 0.8},
    },
    <String, dynamic>{'id': 'label', 'type': 'symbol'},
  ],
};

List<Map<String, dynamic>> _layers(Map<String, dynamic> style) =>
    (style['layers'] as List<dynamic>).cast<Map<String, dynamic>>();

void main() {
  test('no folder: no trees', () {
    final Map<String, dynamic> style = _style();
    addTrees(style);
    expect(style, _style());
  }, skip: treesFolder != null ? 'this machine has trees' : false);

  test('with PLATEAU buildings and the route: the shade lies below both', () {
    final Map<String, dynamic> style = _style();
    usePlateauBuildings(style, tiles: 'pmtiles://file:///tmp/b.pmtiles');
    addTrees(style, folder: '/tmp');
    addRouteLayers(style);
    final List<String> ids = <String>[
      for (final Map<String, dynamic> l in _layers(style)) l['id'] as String,
    ];
    final int shade = ids.indexOf('tree-shade');
    final int route = ids.indexOf('route-ahead');
    final int buildings = ids.indexOf('plateau-building-3d');
    expect(shade, greaterThan(0));
    expect(shade, lessThan(route));
    expect(route, lessThan(buildings));
    expect(buildings, lessThan(ids.indexOf('trees')));
  });

  test('shade goes below the buildings, trees right above them', () {
    final Map<String, dynamic> style = _style();
    addTrees(style, folder: '/tmp/a b');
    expect(_layers(style).map((Map<String, dynamic> l) => l['id']), <String>[
      'background',
      'tree-shade',
      'building-3d',
      'trees',
      'label',
    ]);
    final Map<String, dynamic> sources =
        style['sources'] as Map<String, dynamic>;
    expect(
      sources['trees']['url'],
      'pmtiles://file:///tmp/a%20b/trees.pmtiles',
    );
    final Map<String, dynamic> layout =
        _layers(style)[3]['layout'] as Map<String, dynamic>;
    expect(
      (layout['model-url'] as List<dynamic>)[1],
      'file:///tmp/a%20b/tree-',
    );
    expect(
      jsonDecode(layout['model-material-colors'] as String),
      containsPair('leaves', isA<Map<String, dynamic>>()),
    );
  });

  test('a style without 3D buildings gets trees too', () {
    final Map<String, dynamic> style = _style();
    _layers(
      style,
    ).removeWhere((Map<String, dynamic> l) => l['type'] == 'fill-extrusion');
    addTrees(style, folder: '/tmp');
    expect(_layers(style).last['id'], 'trees');
  });

  test('no shadow properties unless asked for', () {
    // An official MapLibre Native would drop the buildings.
    for (final MapTheme theme in MapTheme.values) {
      final Map<String, dynamic> style = _style();
      applyTheme(style, theme);
      expect(jsonEncode(style), isNot(contains('shadow')));
    }
  });

  test('buildings cast shadows by day and at golden hour, not at night', () {
    for (final MapTheme theme in MapTheme.values) {
      final Map<String, dynamic> style = _style();
      applyTheme(style, theme, shadows: true);
      final Map<String, dynamic> paint =
          _layers(style)[1]['paint'] as Map<String, dynamic>;
      final bool shadow = theme != MapTheme.night;
      expect(paint.containsKey('fill-extrusion-shadow-opacity'), shadow);
      expect(paint['fill-extrusion-opacity'], shadow ? 1 : 0.8);
    }
  });
}
