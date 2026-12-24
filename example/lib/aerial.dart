// The land as an aerial photo instead of a drawn map (see
// docs/aerial-photo.md).
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'offline.dart';
import 'themes.dart';

/// Japan's newest aerial photos (全国最新写真), by the Geospatial Information
/// Authority of Japan.
const String aerialPhotoUrl =
    'https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg';

/// Credit for them, as the list of tiles asks for: with its address where
/// tiles are loaded live, and the satellite images of zoom 9 to 13, which
/// show in the distance.
const String aerialPhotoAttribution =
    '地理院タイル（全国最新写真） '
    'https://maps.gsi.go.jp/development/ichiran.html '
    'データソース：Landsat8画像（GSI, TSIC, GEO Grid/AIST）, '
    'Landsat8画像（courtesy of the U.S. Geological Survey）, 海底地形（GEBCO）';

/// Whether the map can show the photo: not with an offline data folder, as
/// the demo never goes online then.
final bool canShowPhoto = offlineData == null;

/// Whether the map starts with the photo: MAPLIBRE_IVI_PHOTO=1.
final bool startWithPhoto =
    canShowPhoto && Platform.environment['MAPLIBRE_IVI_PHOTO'] == '1';

/// The photos were taken by day: the other themes darken them, and lay a
/// thin veil of their light over them (colour, opacity).
const Map<MapTheme, (Map<String, dynamic>, String, double)> _tints =
    <MapTheme, (Map<String, dynamic>, String, double)>{
      MapTheme.night: (
        <String, dynamic>{
          'raster-brightness-max': 0.55,
          'raster-saturation': -0.4,
        },
        '#16234a',
        0.25,
      ),
      MapTheme.golden: (
        <String, dynamic>{'raster-saturation': -0.1},
        '#ff9a3c',
        0.2,
      ),
    };

/// Lays the photo over the land in [style], below roads and buildings. The
/// photo has its own light and shade, so the shaded slopes are left out.
void addAerialPhoto(Map<String, dynamic> style, {MapTheme? theme}) {
  (style['sources']
      as Map<String, dynamic>)['aerial-photo'] = <String, dynamic>{
    'type': 'raster',
    'tiles': <String>[aerialPhotoUrl],
    'tileSize': 256,
    // There is more from zoom 2, of the whole world and with other
    // credits: a car's map doesn't need it.
    'minzoom': 9,
    'maxzoom': 18,
    // Japan. Without it, land abroad would be white.
    'bounds': <num>[122.8, 20.3, 154.1, 45.7],
    'attribution': aerialPhotoAttribution,
  };
  final List<dynamic> layers = style['layers'] as List<dynamic>
    ..removeWhere(
      (dynamic l) => (l as Map<String, dynamic>)['type'] == 'hillshade',
    );
  int at = layers.indexWhere(
    (dynamic l) => const <String>{
      'transportation',
      'building',
    }.contains((l as Map<String, dynamic>)['source-layer']),
  );
  if (at < 0) at = layers.length;
  final (Map<String, dynamic>, String, double)? tint = _tints[theme];
  layers.insertAll(at, <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'aerial-photo',
      'type': 'raster',
      'source': 'aerial-photo',
      'paint': <String, dynamic>{...?tint?.$1},
    },
    if (tint != null)
      <String, dynamic>{
        'id': 'aerial-photo-light',
        'type': 'background',
        'paint': <String, dynamic>{
          'background-color': tint.$2,
          'background-opacity': tint.$3,
        },
      },
  ]);
}
