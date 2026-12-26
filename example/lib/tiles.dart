// The driving map's vector tiles: from OpenStreetMap Japan, in place of the
// base style's own from OpenFreeMap. Both have the OpenMapTiles schema.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

/// The TileJSON of OpenStreetMap Japan's tiles. A community server: for the
/// demo, not for heavy use.
const String osmJapanTiles = 'https://tile.openstreetmap.jp/data/planet.json';

/// The TileJSON the base style names, which [useTiles] replaces.
const String openFreeMapTiles = 'https://tiles.openfreemap.org/planet';

/// Points the vector tiles of [style] at [tiles], a TileJSON URL:
/// MAPLIBRE_IVI_TILES if not given, else [osmJapanTiles]. `0` keeps the
/// style's own.
///
/// Only OpenFreeMap's source is changed. A style with other tiles, or the
/// offline data folder's, was chosen on purpose. Fonts and icons stay where
/// the style has them; a tile server doesn't have them.
void useTiles(Map<String, dynamic> style, {String? tiles}) {
  final String named =
      tiles ?? Platform.environment['MAPLIBRE_IVI_TILES'] ?? '';
  if (named == '0') return;
  final Object? sources = style['sources'];
  if (sources is! Map<String, dynamic>) return;
  for (final Object? source in sources.values) {
    if (source is Map<String, dynamic> && source['url'] == openFreeMapTiles) {
      source['url'] = named.isEmpty ? osmJapanTiles : named;
    }
  }
}
