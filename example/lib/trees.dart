// Trees as 3D models in parks, woods and along streets. The points and
// models are built by demo/trees (see docs/trees.md); drawing them needs a
// MapLibre Native with the glTF model layer.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'offline.dart';
import 'themes.dart';

/// The folder with `trees.pmtiles` and the `tree-*.glb` models:
/// MAPLIBRE_IVI_TREES, else the offline data folder. Null: no trees.
final String? treesFolder = () {
  final String? dir = Platform.environment['MAPLIBRE_IVI_TREES'] ?? offlineData;
  if (dir == null || dir.isEmpty) return null;
  final List<String> missing = <String>[
    for (final String f in <String>[
      'trees.pmtiles',
      'tree-broad.glb',
      'tree-conifer.glb',
    ])
      if (!File('$dir/$f').existsSync()) f,
  ];
  if (missing.isEmpty) return Directory(dir).absolute.path;
  // The offline folder may well come without trees; half of them is a slip.
  if (missing.length < 3 || dir != offlineData) {
    debugPrint('no trees: ${missing.join(', ')} not in $dir');
  }
  return null;
}();

/// Leaf colours (lower and upper crown) and trunk per theme.
const Map<MapTheme, (String, String, String)> _colours =
    <MapTheme, (String, String, String)>{
      MapTheme.day: ('#6fa65a', '#86ba68', '#8a6a4a'),
      MapTheme.night: ('#1d3a2e', '#254838', '#2a2626'),
      MapTheme.golden: ('#a08c3c', '#bda248', '#86592f'),
    };

/// Adds the trees to [style], if [folder] (default [treesFolder]) has them.
/// Call it before the route layers are added: the shade under the trees
/// then stays below the route.
void addTrees(Map<String, dynamic> style, {MapTheme? theme, String? folder}) {
  final String? dir = folder ?? treesFolder;
  if (dir == null) return;
  final String url = Uri.directory(dir).toString();
  (style['sources'] as Map<String, dynamic>)['trees'] = <String, dynamic>{
    'type': 'vector',
    'url': 'pmtiles://${url}trees.pmtiles',
    'attribution': '© OpenStreetMap contributors',
  };

  final List<dynamic> layers = style['layers'] as List<dynamic>;
  int at = layers.indexWhere(
    (dynamic l) => (l as Map<String, dynamic>)['type'] == 'fill-extrusion',
  );
  if (at < 0) at = layers.length;
  final (String leaves, String top, String trunk) =
      _colours[theme ?? MapTheme.day]!;
  layers
    ..insert(at, <String, dynamic>{
      // A soft dark spot on the ground, so that the tree stands on it.
      'id': 'tree-shade',
      'type': 'circle',
      'source': 'trees',
      'source-layer': 'tree',
      'minzoom': 15,
      'paint': <String, dynamic>{
        'circle-pitch-alignment': 'map',
        'circle-pitch-scale': 'map',
        'circle-color': '#10202a',
        'circle-opacity': theme == MapTheme.night ? 0.35 : 0.22,
        'circle-blur': 0.5,
        // About 4 metres on the ground in radius (4 px a metre at zoom 18, Tokyo).
        'circle-radius': <dynamic>[
          'interpolate',
          <dynamic>['exponential', 2],
          <dynamic>['zoom'],
          15,
          2,
          22,
          256,
        ],
      },
    })
    // After the buildings; which hides which is decided by depth.
    ..insert(at + 2 > layers.length ? layers.length : at + 2, <String, dynamic>{
      'id': 'trees',
      'type': 'gltf',
      'source': 'trees',
      'source-layer': 'tree',
      'minzoom': 14,
      'layout': <String, dynamic>{
        'model-url': <dynamic>[
          'concat',
          '${url}tree-',
          <dynamic>['get', 'kind'],
          '.glb',
        ],
        'model-material-colors': jsonEncode(<String, dynamic>{
          'leaves': _material(leaves),
          'leaves-top': _material(top),
          'trunk': _material(trunk),
        }),
      },
      'paint': <String, dynamic>{
        // The models are one metre high.
        'model-scale': <dynamic>['get', 'height'],
        'model-heading': <dynamic>['get', 'turn'],
      },
    });
}

/// A `#rrggbb` colour for `model-material-colors`: sRGB from 0 to 1, and how
/// bright the side away from the light stays.
Map<String, dynamic> _material(String hex) => <String, dynamic>{
  'color': <double>[
    for (int i = 1; i < 7; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16) / 255,
  ],
  'floor': 0.5,
};
