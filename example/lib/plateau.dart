// Japanese 3D buildings from PLATEAU, in place of OpenMapTiles' extruded
// footprints. The tiles are built by demo/plateau (see docs/plateau.md).
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'offline.dart';

/// The PLATEAU building tiles: a source URL MapLibre Native can read, such
/// as `pmtiles://file:///path/to/plateau-buildings.pmtiles`. Empty: none.
/// PLATEAU_TILES_URL at build time, else those in the offline data folder.
String get plateauTiles {
  const String defined = String.fromEnvironment('PLATEAU_TILES_URL');
  if (defined.isNotEmpty) return defined;
  final String? dir = offlineData;
  if (dir == null) return '';
  final File file = File('$dir/plateau-buildings.pmtiles');
  return file.existsSync() ? 'pmtiles://${Uri.file(file.absolute.path)}' : '';
}

/// Credit for the map data, for the corner of the map. With PLATEAU tiles
/// set it names PLATEAU too, also on maps that don't draw them (the normal
/// demo before driving): simpler, and crediting too much does no harm.
String get mapAttribution => <String>[
  if (offlineData == null)
    '© OpenFreeMap © OpenStreetMap contributors'
  else
    '© OpenMapTiles © OpenStreetMap contributors',
  if (plateauTiles.isNotEmpty) plateauAttribution,
].join('  ');

/// The credit for the PLATEAU tiles in use: from the offline data folder,
/// which names the wards it was built from, else [plateauRouteAttribution].
String get plateauAttribution {
  final String? dir = offlineData;
  final File file = File('$dir/plateau-attribution.txt');
  if (dir != null && file.existsSync()) return file.readAsStringSync().trim();
  return plateauRouteAttribution;
}

/// The PLATEAU site policy asks to name the source and to say the data was
/// processed. The wards are those of the meshes demo/plateau fetches by
/// default, around the route.
const String plateauRouteAttribution =
    '「3D都市モデル（Project PLATEAU）千代田区・中央区・港区（2025年度）」'
    '（国土交通省）を加工して作成';

/// Puts the PLATEAU buildings in [style] in place of the OpenMapTiles 3D
/// buildings, if [plateauTiles] is set.
///
/// The new layer copies the paint of the style's building extrusion (the
/// tiles use the same height properties) and keeps the source layer name
/// `building`, so the themes recolour it as they do the original.
///
/// The OpenMapTiles extrusions go: MapLibre Native can't leave out only the
/// ones inside the PLATEAU area, and both together draw doubled walls. Their
/// flat footprints stay, so outside the area the city is flat.
void usePlateauBuildings(Map<String, dynamic> style, {String? tiles}) {
  final String url = tiles ?? plateauTiles;
  if (url.isEmpty) return;
  final List<dynamic> layers = style['layers'] as List<dynamic>;
  final int at = layers.indexWhere((dynamic l) => _isBuilding3d(l));
  if (at < 0) return;
  final Map<String, dynamic> template = layers[at] as Map<String, dynamic>;

  (style['sources'] as Map<String, dynamic>)['plateau'] = <String, dynamic>{
    'type': 'vector',
    'url': url,
    'attribution': plateauAttribution,
  };
  final Map<String, dynamic> layer = <String, dynamic>{
    ...template,
    'id': 'plateau-building-3d',
    'source': 'plateau',
    'source-layer': 'building',
  }..remove('filter'); // the template's filter is for OpenMapTiles fields
  layers
    ..removeWhere((dynamic l) => _isBuilding3d(l))
    ..insert(at, layer);
}

bool _isBuilding3d(dynamic l) {
  final Map<String, dynamic> layer = l as Map<String, dynamic>;
  return layer['type'] == 'fill-extrusion' &&
      layer['source-layer'] == 'building' &&
      layer['source'] != 'plateau';
}
