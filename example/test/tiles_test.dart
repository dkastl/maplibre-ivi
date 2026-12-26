// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_ivi_example/plateau.dart';
import 'package:maplibre_ivi_example/tiles.dart';

Map<String, dynamic> _style(String url) => <String, dynamic>{
  'sources': <String, dynamic>{
    'relief': <String, dynamic>{
      'type': 'raster',
      'tiles': <String>['https://example.com/{z}/{x}/{y}.png'],
    },
    'openmaptiles': <String, dynamic>{'type': 'vector', 'url': url},
  },
  'glyphs': 'https://example.com/{fontstack}/{range}.pbf',
};

void main() {
  test('OpenFreeMap tiles become those of OpenStreetMap Japan', () {
    final Map<String, dynamic> style = _style(openFreeMapTiles);
    useTiles(style, tiles: '');
    expect(style, _style(osmJapanTiles)); // and nothing else changes
  });

  test('another TileJSON can be named', () {
    final Map<String, dynamic> style = _style(openFreeMapTiles);
    useTiles(style, tiles: 'https://example.com/tiles.json');
    expect(style, _style('https://example.com/tiles.json'));
  });

  test('0 keeps the tiles of the style', () {
    final Map<String, dynamic> style = _style(openFreeMapTiles);
    useTiles(style, tiles: '0');
    expect(style, _style(openFreeMapTiles));
  });

  test('other tiles, such as offline ones, stay', () {
    const String offline = 'pmtiles://file:///data/tiles.pmtiles';
    final Map<String, dynamic> style = _style(offline);
    useTiles(style, tiles: 'https://example.com/tiles.json');
    expect(style, _style(offline));
  });

  test('the credit names OpenStreetMap Japan only for its tiles', () {
    expect(tilesCredit(tiles: ''), contains('OpenStreetMap Japan'));
    expect(tilesCredit(tiles: '0'), isEmpty);
    expect(tilesCredit(tiles: 'https://example.com/tiles.json'), isEmpty);
    expect(mapAttribution(), contains(tilesCredit())); // and the map shows it
  });

  test('a style without sources is left alone', () {
    final Map<String, dynamic> style = <String, dynamic>{};
    useTiles(style, tiles: '');
    expect(style, isEmpty);
  });
}
