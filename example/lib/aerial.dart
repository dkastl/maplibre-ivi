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

/// Credit for them.
const String aerialPhotoAttribution = '地理院タイル（全国最新写真）';

/// Whether the map can show the photo: not with an offline data folder, as
/// the demo never goes online then.
final bool canShowPhoto = offlineData == null;

/// Whether the map starts with the photo: MAPLIBRE_IVI_PHOTO=1.
final bool startWithPhoto =
    canShowPhoto && Platform.environment['MAPLIBRE_IVI_PHOTO'] == '1';

/// The photos were taken by day: the other themes darken or warm them.
const Map<MapTheme, Map<String, dynamic>> _tints =
    <MapTheme, Map<String, dynamic>>{
      MapTheme.day: <String, dynamic>{},
      MapTheme.night: <String, dynamic>{
        'raster-brightness-max': 0.35,
        'raster-saturation': -0.5,
      },
      MapTheme.golden: <String, dynamic>{
        'raster-brightness-max': 0.9,
        'raster-hue-rotate': -18,
        'raster-saturation': 0.1,
      },
    };

/// Lays the photo over the land in [style], below roads and buildings. The
/// photo has its own light and shade, so the shaded slopes are left out.
void addAerialPhoto(Map<String, dynamic> style, {MapTheme? theme}) {
  (style['sources']
      as Map<String, dynamic>)['aerial-photo'] = <String, dynamic>{
    'type': 'raster',
    'tiles': <String>[aerialPhotoUrl],
    'tileSize': 256,
    // Zoom 2 to 18 is what there is.
    'minzoom': 2,
    'maxzoom': 18,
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
  layers.insert(at, <String, dynamic>{
    'id': 'aerial-photo',
    'type': 'raster',
    'source': 'aerial-photo',
    'paint': <String, dynamic>{..._tints[theme ?? MapTheme.day]!},
  });
}
