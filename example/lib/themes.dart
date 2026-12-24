// Driving themes: day, night and golden hour, made from one OpenMapTiles
// style (OpenFreeMap "liberty") by recolouring its layers by role and
// setting the style's light, which shades the 3D buildings.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'package:flutter/material.dart';

/// The style the cluster's themes are made from: light, with 3D buildings.
/// The normal demo uses its STYLE_URL; both must be OpenMapTiles styles.
const String themeBaseStyle = String.fromEnvironment(
  'THEME_BASE_STYLE_URL',
  defaultValue: 'https://tiles.openfreemap.org/styles/liberty',
);

enum MapTheme {
  day('Day', Icons.light_mode),
  night('Night', Icons.dark_mode),
  golden('Golden hour', Icons.wb_twilight);

  const MapTheme(this.label, this.icon);

  final String label;
  final IconData icon;

  MapTheme get next => values[(index + 1) % values.length];

  /// The theme named by MAPLIBRE_IVI_THEME (day, night, golden), else
  /// [fallback].
  static MapTheme fromEnvironment(MapTheme fallback) {
    final String? name = Platform.environment['MAPLIBRE_IVI_THEME'];
    return values.where((MapTheme t) => t.name == name).firstOrNull ?? fallback;
  }
}

/// The colours of one theme, by layer role.
class _Palette {
  const _Palette({
    required this.background,
    required this.landuse,
    required this.green,
    required this.water,
    required this.casing,
    required this.major,
    required this.minor,
    required this.path,
    required this.rail,
    required this.building,
    required this.building3d,
  });

  final String background, landuse, green, water;
  final String casing, major, minor, path, rail;
  final String building, building3d;
}

/// The style's light per theme: it shades the sides of 3D buildings.
/// Position: radial distance, azimuth (degrees from north), polar angle
/// (degrees from straight up).
const Map<MapTheme, Map<String, dynamic>> _lights =
    <MapTheme, Map<String, dynamic>>{
      // A high midday sun from the south-west.
      MapTheme.day: <String, dynamic>{
        'anchor': 'map',
        'color': '#ffffff',
        'intensity': 0.35,
        'position': <num>[1.15, 210, 30],
      },
      // Bluish city light from behind the viewer, a little to the left
      // (anchored to the screen): the building faces you look at are lit,
      // so the skyline stands out against the dark sky.
      MapTheme.night: <String, dynamic>{
        'anchor': 'viewport',
        'color': '#a9bcff',
        'intensity': 0.4,
        'position': <num>[1.5, 200, 60],
      },
      // A low sun from the west.
      MapTheme.golden: <String, dynamic>{
        'anchor': 'map',
        'color': '#ffb05c',
        'intensity': 0.55,
        'position': <num>[1.5, 270, 78],
      },
    };

/// Where the light on the ground comes from, in degrees from north: the sun
/// in [_lights], at night a moon in the north-west (the light on the
/// buildings turns with the viewer then, which slopes must not).
double sunAzimuth(MapTheme theme) => theme == MapTheme.night
    ? 315
    : ((_lights[theme]!['position'] as List<num>)[1]).toDouble();

/// The colour above the horizon, which distant hills fade into: MapLibre
/// shows the ground colour there.
Color skyColor(MapTheme theme) => _color(
  // By day the base style's colours stay (OpenFreeMap "liberty").
  _palettes[theme]?.background ?? '#f8f4f0',
);

Color _color(String hex) =>
    Color(0xff000000 | int.parse(hex.substring(1), radix: 16));

/// Shadows of the buildings on the ground, falling away from the sun in
/// [_lights]. None at night. These paint properties are experimental (see
/// docs/shadows.md): an official MapLibre Native drops a layer that has them,
/// so [applyTheme] adds them only when asked to.
///
/// Azimuth: where the shadow falls, the sun's plus 180 degrees. Length: per
/// metre of height, the tangent of the sun's polar angle; the low sun's is
/// cut from 4.7, or the city would be all shadow.
const Map<MapTheme, Map<String, dynamic>> _shadows =
    <MapTheme, Map<String, dynamic>>{
      MapTheme.day: <String, dynamic>{
        'fill-extrusion-shadow-color': '#2b3a5c',
        'fill-extrusion-shadow-opacity': 0.35,
        'fill-extrusion-shadow-azimuth': 30,
        'fill-extrusion-shadow-length': 0.58,
      },
      MapTheme.golden: <String, dynamic>{
        'fill-extrusion-shadow-color': '#4a2f4f',
        'fill-extrusion-shadow-opacity': 0.4,
        'fill-extrusion-shadow-azimuth': 90,
        'fill-extrusion-shadow-length': 1.8,
      },
    };

const Map<MapTheme, _Palette> _palettes = <MapTheme, _Palette>{
  // Dark ground and buildings, roads in warm, bright amber, so the road
  // network stands out.
  MapTheme.night: _Palette(
    background: '#141821',
    landuse: '#191e29',
    green: '#16251c',
    water: '#0b1a2a',
    casing: '#0c0f15',
    major: '#f2a33a',
    minor: '#b98a4c',
    path: '#5c4f3e',
    rail: '#363b47',
    // Lighter than the ground and the sky, so the skyline stands out.
    building: '#343c50',
    building3d: '#64729a',
  ),
  // Warm ground and buildings, as in the light of a low sun.
  MapTheme.golden: _Palette(
    background: '#f3d6a6',
    landuse: '#eccb97',
    green: '#c6b267',
    water: '#5b7ea6',
    casing: '#d49559',
    major: '#fff1d2',
    minor: '#fbe2b8',
    path: '#f3d9ad',
    rail: '#b5977a',
    building: '#efbf86',
    building3d: '#f5cd95',
  ),
};

/// Recolours [style] (OpenMapTiles layers) for [theme], in place.
void applyTheme(
  Map<String, dynamic> style,
  MapTheme theme, {
  bool shadows = false,
}) {
  style['light'] = _lights[theme];
  final Map<String, dynamic>? shadow = shadows ? _shadows[theme] : null;
  if (shadow != null) {
    for (final Map<String, dynamic> layer
        in (style['layers'] as List<dynamic>).cast<Map<String, dynamic>>()) {
      if (layer['type'] != 'fill-extrusion') continue;
      layer['paint'] = <String, dynamic>{
        ...?layer['paint'] as Map<String, dynamic>?,
        ...shadow,
        // Solid, or the shadows behind the buildings show through them.
        'fill-extrusion-opacity': 1,
      };
    }
  }
  final _Palette? p = _palettes[theme];
  if (p == null) return; // day: the base style's own colours

  for (final Map<String, dynamic> layer
      in (style['layers'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    final String id = layer['id'] as String;
    final String? source = layer['source-layer'] as String?;
    final String type = layer['type'] as String;
    final Map<String, dynamic> paint =
        (layer['paint'] ??= <String, dynamic>{}) as Map<String, dynamic>;

    String? colour;
    if (type == 'background') {
      colour = p.background;
    } else if (source == 'water' || source == 'waterway') {
      colour = p.water;
    } else if (id == 'park' ||
        id.contains('wood') ||
        id.contains('grass') ||
        id.contains('pitch') ||
        (id.contains('track') && source == 'landuse') ||
        id.contains('cemetery')) {
      colour = p.green;
    } else if (source == 'aeroway' && type == 'line') {
      colour = p.minor; // runways and taxiways
    } else if (source == 'landuse' ||
        source == 'landcover' ||
        source == 'aeroway' ||
        source == 'park') {
      colour = p.landuse;
    } else if (source == 'transportation') {
      if (type == 'fill') {
        colour = p.path; // pedestrian areas such as station squares
      } else if (id.contains('rail')) {
        colour = p.rail;
      } else if (id.contains('casing')) {
        colour = p.casing;
      } else if (id.contains('path') || id.contains('pedestrian')) {
        colour = p.path;
      } else if (id.contains('motorway') ||
          id.contains('trunk') ||
          id.contains('primary') ||
          id.contains('secondary') ||
          id.contains('link')) {
        colour = p.major;
      } else {
        colour = p.minor; // minor, street, service, track
      }
    } else if (source == 'building') {
      colour = type == 'fill-extrusion' ? p.building3d : p.building;
    }
    if (colour == null) continue;

    switch (type) {
      case 'background':
        paint['background-color'] = colour;
      case 'fill':
        paint
          ..remove('fill-pattern')
          ..['fill-color'] = colour
          ..remove('fill-outline-color');
      case 'line':
        paint
          ..remove('line-pattern')
          ..['line-color'] = colour;
      case 'fill-extrusion':
        paint['fill-extrusion-color'] = colour;
    }
  }

  // Hide what doesn't fit a recoloured map: shaded relief, boundaries.
  (style['layers'] as List<dynamic>).removeWhere((dynamic l) {
    final Map<String, dynamic> layer = l as Map<String, dynamic>;
    return layer['type'] == 'raster' ||
        layer['type'] == 'hillshade' ||
        layer['source-layer'] == 'boundary';
  });
}
