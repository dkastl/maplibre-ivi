// The shape of the land: shaded slopes from elevation tiles by Mapterhorn
// (see docs/elevation.md).
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'offline.dart';
import 'themes.dart';

/// Mapterhorn's tiles online, for the demo without a data folder.
const String mapterhornUrl = 'https://tiles.mapterhorn.com/tilejson.json';

/// The elevation tiles, as a source URL MapLibre Native can read; empty:
/// none. `MAPLIBRE_IVI_ELEVATION` names a PMTiles file or a URL (`0` turns
/// elevation off); else `elevation.pmtiles` in the offline data folder; else,
/// without such a folder, [mapterhornUrl].
final String elevationTiles = () {
  final String? named = Platform.environment['MAPLIBRE_IVI_ELEVATION'];
  if (named == '0') return '';
  if (named != null && named.contains('://')) return named;
  final String? dir = offlineData;
  final String? path = named != null && named.isNotEmpty
      ? named
      : dir == null
      ? null
      : '$dir/elevation.pmtiles';
  if (path == null) return mapterhornUrl;
  final File file = File(path);
  if (file.existsSync()) return 'pmtiles://${Uri.file(file.absolute.path)}';
  if (named != null && named.isNotEmpty) debugPrint('no elevation: no $path');
  return '';
}();

/// Credit for the elevation: Mapterhorn, and the source of its data in Japan.
const String elevationAttribution =
    '© Mapterhorn 基盤地図情報（数値標高モデル）（国土地理院）を加工して作成';

/// The id of the elevation source in the style.
const String elevationSource = 'elevation';

/// Slope colours per theme: away from the sun, towards it, and how strong.
const Map<MapTheme, (String, String, double)> _shades =
    <MapTheme, (String, String, double)>{
      MapTheme.day: ('#47586b', '#ffffff', 0.45),
      MapTheme.night: ('#05070c', '#42506f', 0.5),
      MapTheme.golden: ('#6a3b46', '#fff0c4', 0.5),
    };

/// Shades the slopes in [style], if [tiles] (default [elevationTiles]) is
/// set. Below water, roads and buildings; the light comes from the theme's
/// sun ([sunAzimuth]).
void addHillshade(
  Map<String, dynamic> style, {
  MapTheme? theme,
  String? tiles,
}) {
  final String url = tiles ?? elevationTiles;
  if (url.isEmpty) return;
  (style['sources']
      as Map<String, dynamic>)[elevationSource] = <String, dynamic>{
    'type': 'raster-dem',
    'url': url,
    // A PMTiles file doesn't say these; with the wrong ones the heights
    // are nonsense, without an error.
    'encoding': 'terrarium',
    'tileSize': 512,
    'attribution': elevationAttribution,
  };
  final MapTheme t = theme ?? MapTheme.day;
  final (String shadow, String highlight, double strength) = _shades[t]!;
  final List<dynamic> layers = style['layers'] as List<dynamic>;
  int at = layers.indexWhere(
    (dynamic l) => const <String>{
      'water',
      'waterway',
      'transportation',
      'aeroway',
      'building',
    }.contains((l as Map<String, dynamic>)['source-layer']),
  );
  if (at < 0) at = layers.length;
  layers.insert(at, <String, dynamic>{
    'id': 'hillshade',
    'type': 'hillshade',
    'source': elevationSource,
    'paint': <String, dynamic>{
      'hillshade-shadow-color': shadow,
      'hillshade-accent-color': shadow,
      'hillshade-highlight-color': highlight,
      'hillshade-exaggeration': strength,
      'hillshade-illumination-direction': sunAzimuth(t),
      'hillshade-illumination-anchor': 'map',
    },
  });
}
