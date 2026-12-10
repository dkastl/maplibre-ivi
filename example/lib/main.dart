// Demo app for maplibre_ivi: a full-screen map of Tokyo Station in 3D, with
// buttons to tilt the map and jump between places.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'package:flutter/material.dart';
import 'package:maplibre_ivi/maplibre_ivi.dart';

const String _style = String.fromEnvironment(
  'STYLE_URL',
  defaultValue: 'https://tiles.openfreemap.org/styles/liberty',
);

const List<(String, MapCamera)> _places = <(String, MapCamera)>[
  (
    'Tokyo Station',
    MapCamera(latitude: 35.6812, longitude: 139.7671, zoom: 16, pitch: 60, bearing: -20),
  ),
  (
    'Shibuya',
    MapCamera(latitude: 35.6595, longitude: 139.7005, zoom: 16.5, pitch: 60, bearing: 30),
  ),
  (
    'Nagoya Station',
    MapCamera(latitude: 35.1709, longitude: 136.8815, zoom: 16, pitch: 55, bearing: 0),
  ),
];

void main() => runApp(const DemoApp());

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: MapPage(),
    );
  }
}

class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  final MapLibreMapController _controller = MapLibreMapController();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: MapLibreMap(
              styleUrl: _style,
              initialCamera: _places.first.$2,
              controller: _controller,
            ),
          ),
          Positioned(
            left: 12,
            top: 12,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Wrap(
                  spacing: 8,
                  children: <Widget>[
                    for (final (String name, MapCamera camera) in _places)
                      FilledButton.tonal(
                        onPressed: () => _controller.jumpTo(camera),
                        child: Text(name),
                      ),
                    IconButton(
                      tooltip: 'Less tilt',
                      onPressed: () => _controller.pitchBy(-10),
                      icon: const Icon(Icons.arrow_upward),
                    ),
                    IconButton(
                      tooltip: 'More tilt',
                      onPressed: () => _controller.pitchBy(10),
                      icon: const Icon(Icons.arrow_downward),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Positioned(
            right: 8,
            bottom: 4,
            child: Text(
              '© OpenFreeMap © OpenStreetMap contributors',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ),
        ],
      ),
    );
  }
}
