// The shape of the land: shaded slopes from elevation tiles by Mapterhorn
// (see docs/elevation.md).
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'offline.dart';
import 'themes.dart';

/// Mapterhorn's tiles online, for the demo without a data folder.
const String mapterhornUrl = 'https://tiles.mapterhorn.com/{z}/{x}/{y}.webp';

/// The highest zoom Mapterhorn has in Japan. Its TileJSON doesn't say so, and
/// MapLibre would ask for tiles up to zoom 22 that don't exist.
const int mapterhornMaxZoom = 16;

/// The elevation tiles of this run ([findElevation]).
final String elevationTiles = findElevation(
  Platform.environment['MAPLIBRE_IVI_ELEVATION'],
  offlineData,
);

/// Where the elevation tiles are, as MapLibre Native reads it: a TileJSON or
/// `pmtiles://` URL, or a template with `{z}`; empty: none. [named] is a
/// PMTiles file or a URL, `0` for no elevation; else it is
/// `elevation.pmtiles` in the offline data folder [dir]; else, without such
/// a folder, [mapterhornUrl].
String findElevation(String? named, String? dir) {
  if (named == '0') return '';
  final bool isNamed = named != null && named.isNotEmpty;
  if (isNamed && named.contains('://')) {
    return named.endsWith('.pmtiles') && !named.startsWith('pmtiles://')
        ? 'pmtiles://$named'
        : named;
  }
  if (!isNamed && dir == null) return mapterhornUrl;
  final File file = File(isNamed ? named : '$dir/elevation.pmtiles');
  if (file.existsSync()) return 'pmtiles://${Uri.file(file.absolute.path)}';
  if (isNamed) debugPrint('no elevation: no $named');
  return '';
}

/// Credit for the elevation: Mapterhorn, and the source of its data in Japan.
const String elevationAttribution =
    '© Mapterhorn 基盤地図情報（数値標高モデル）（国土地理院）を加工して作成';

/// The id of the elevation source in the style.
const String elevationSource = 'elevation';

/// Whether this run wants 3D ground: MAPLIBRE_IVI_TERRAIN=0 keeps it flat,
/// as does a run without elevation.
final bool terrainWanted =
    Platform.environment['MAPLIBRE_IVI_TERRAIN'] != '0' &&
    elevationTiles.isNotEmpty;

/// Lifts the ground of [style] into 3D, with the source [addHillshade] added.
/// [wanted] is [terrainWanted] if not given. Returns whether it did.
///
/// Only for a MapLibre Native that draws terrain (`mapDrawsTerrain`).
bool addTerrain(Map<String, dynamic> style, {bool? wanted}) {
  final bool on = wanted ?? terrainWanted;
  final Map<String, dynamic> sources = style['sources'] as Map<String, dynamic>;
  if (!on || !sources.containsKey(elevationSource)) return false;
  style['terrain'] = <String, dynamic>{
    'source': elevationSource,
    'exaggeration': 1,
  };
  _dashTunnels(style);
  return true;
}

/// Draws the roads in tunnels as dashed lines, without their edges: the map
/// lays them over the hill, where they must not look like open road.
void _dashTunnels(Map<String, dynamic> style) {
  final List<dynamic> layers = style['layers'] as List<dynamic>;
  layers.removeWhere((dynamic l) {
    final String id = (l as Map<String, dynamic>)['id'] as String;
    return id.startsWith('tunnel_') && id.endsWith('_casing');
  });
  for (final dynamic l in layers) {
    final Map<String, dynamic> layer = l as Map<String, dynamic>;
    if (layer['type'] != 'line' ||
        layer['source-layer'] != 'transportation' ||
        !(layer['id'] as String).startsWith('tunnel_')) {
      continue;
    }
    final Map<String, dynamic> paint =
        (layer['paint'] ??= <String, dynamic>{}) as Map<String, dynamic>;
    // Paths are dashed already.
    paint['line-dasharray'] ??= <num>[1.2, 0.8];
  }
}

/// How far one sees over 3D terrain before it is lost in the haze, metres.
const double hazeDistance = 45000;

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
    if (url.contains('{z}')) ...<String, dynamic>{
      'tiles': <String>[url],
      'maxzoom': mapterhornMaxZoom,
    } else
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
