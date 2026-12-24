// Demo app for maplibre_ivi: a full-screen map of Tokyo Station in 3D, with
// buttons to tilt the map and jump between places. A demo mode picks an
// instrument cluster instead (cluster.dart): drive (free drive), route (a
// car on a route) or shuttle (an electric shuttle bus with its stops). The
// Dart argument --mode=<mode> picks it for one view (--cluster is the
// shuttle), else MAPLIBRE_IVI_DEMO for the whole process ("cluster" is the
// shuttle). Without either, or with "map", the map demo.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:maplibre_ivi/maplibre_ivi.dart';

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

import 'aerial.dart';
import 'cluster.dart';
import 'drive.dart';
import 'map_views.dart';
import 'offline.dart';
import 'plateau.dart';
import 'themes.dart';

const String _style = String.fromEnvironment(
  'STYLE_URL',
  defaultValue: 'https://tiles.openfreemap.org/styles/liberty',
);

const List<(String, MapCamera)> _places = <(String, MapCamera)>[
  (
    'Tokyo Station',
    MapCamera(
      latitude: 35.6812,
      longitude: 139.7671,
      zoom: 16,
      pitch: 60,
      bearing: -20,
    ),
  ),
  (
    'Shibuya',
    MapCamera(
      latitude: 35.6595,
      longitude: 139.7005,
      zoom: 16.5,
      pitch: 60,
      bearing: 30,
    ),
  ),
  (
    'Nagoya Station',
    MapCamera(
      latitude: 35.1709,
      longitude: 136.8815,
      zoom: 16,
      pitch: 55,
      bearing: 0,
    ),
  ),
];

void main(List<String> args) {
  final DemoMode? mode = _demoMode(args);
  runApp(mode == null ? const DemoApp() : ClusterApp(mode: mode));
}

/// The cluster's demo mode, or null for the map demo: the view's own Dart
/// argument first, as each view of a multi-display setup has its own, then
/// the environment, which all views share.
DemoMode? _demoMode(List<String> args) {
  DemoMode? named(String name, String from) {
    if (name.isEmpty || name == 'map') return null;
    final DemoMode? m = DemoMode.parse(name);
    if (m == null) {
      stderr.writeln('unknown $from "$name": map, drive, route or shuttle');
    }
    return m;
  }

  for (final String a in args) {
    if (a.startsWith('--mode=')) return named(a.substring(7), '--mode');
    if (a == '--cluster') return DemoMode.shuttle;
  }
  return named(Platform.environment['MAPLIBRE_IVI_DEMO'] ?? '', 'mode');
}

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        // The PLATEAU credit and Japanese names, also where the system has
        // no such font.
        fontFamilyFallback: const <String>['Noto Sans JP'],
      ),
      home: const MapPage(),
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

  /// A side panel next to the map: shows that the map follows size changes.
  bool _split = false;

  /// Removes the map widget and adds it again: tests teardown and creation.
  bool _showMap = true;

  final List<Timer> _selfTest = <Timer>[];

  /// Following the vehicle (simulated drive or KUKSA signals).
  VehicleSignals? _signals;
  StreamSubscription<VehicleState>? _drive;
  DriverCamera? _camera; // while driving
  final ValueNotifier<bool> _left = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _right = ValueNotifier<bool>(false);

  /// The style when not driving: [_style], or the offline data folder's
  /// (see offline.dart); null until that one is ready.
  String? _baseStyle = offlineData == null ? _style : null;

  /// The map style; a calmer driving version while driving.
  String? _mapStyle = offlineData == null ? _style : null;

  /// Why the offline data folder's style couldn't be loaded, if it couldn't.
  String? _offlineError;
  MapTheme _theme = MapTheme.fromEnvironment(MapTheme.day);

  /// The land as an aerial photo while driving.
  bool _photo = startWithPhoto;
  bool _photoShown = false; // by [_mapStyle]

  /// How the map follows the vehicle while driving (issue #52).
  MapView _view = MapView.fromEnvironment(MapView.immersive);

  void _nextView() {
    setState(() => _view = _view.next);
    final DriverCamera? camera = _camera;
    if (camera == null) return; // used when the next drive starts
    camera.view = _view;
    // Back to following: a switch while the map was moved by hand.
    if (!camera.following.value) camera.resume();
  }

  Future<void> _nextTheme() async {
    setState(() => _theme = _theme.next);
    await _loadDrivingStyle();
  }

  void _togglePhoto() {
    setState(() => _photo = !_photo);
    _loadDrivingStyle();
  }

  /// Shows the style for the theme and photo chosen, if driving; else they
  /// are used when the next drive starts.
  Future<void> _loadDrivingStyle() async {
    if (!_driving) return;
    final MapTheme theme = _theme;
    final bool photo = _photo;
    final String style = await drivingStyle(_style, theme: theme, photo: photo);
    if (mounted && _driving && theme == _theme && photo == _photo) {
      setState(() {
        _mapStyle = style;
        // The base style itself, if the driving style couldn't be made.
        _photoShown = photo && style != _style;
      });
      _camera?.haze = skyColor(theme);
    }
  }

  bool get _driving => _drive != null;
  bool _opening = false;

  Future<void> _toggleDrive() async {
    if (_opening) return; // a press while the source is still opening
    if (_driving) {
      _stopDrive();
      return;
    }
    _opening = true;
    final VehicleSignals signals;
    final DriveRoute route;
    try {
      route = await loadDriveRoute();
      signals = await openVehicleSignals(DemoMode.freeDrive, route);
    } catch (e) {
      debugPrint('cannot start the drive: $e');
      return;
    } finally {
      _opening = false;
    }
    if (!mounted || _driving) {
      await signals.close();
      return;
    }
    final DriverCamera camera = DriverCamera(_controller, view: _view)
      ..route = route;
    setState(() {
      _signals = signals;
      _camera = camera;
      _drive = signals.states.listen((VehicleState s) {
        camera.update(s);
        _left.value = s.indicatorLeft;
        _right.value = s.indicatorRight;
      });
    });
    await _loadDrivingStyle();
  }

  void _stopDrive() {
    _drive?.cancel();
    _signals?.close();
    _camera?.dispose();
    _left.value = false;
    _right.value = false;
    if (mounted) {
      setState(() {
        _drive = null;
        _signals = null;
        _camera = null;
        _mapStyle = _baseStyle;
        _photoShown = false;
      });
    }
  }

  void _jumpTo(MapCamera camera) {
    _stopDrive();
    _controller.jumpTo(camera);
  }

  @override
  void initState() {
    super.initState();
    if (offlineData != null) {
      baseStyle(_style).then(
        (String style) {
          if (!mounted) return;
          setState(() {
            _baseStyle = style;
            _mapStyle ??= style;
          });
        },
        onError: (Object e) {
          debugPrint('offline style: $e');
          if (mounted) {
            setState(
              () => _offlineError =
                  'Offline map data: cannot read '
                  '$offlineData/style.json',
            );
          }
        },
      );
    }
    // MAPLIBRE_IVI_DRIVE=1 starts driving at once (headless checks).
    if (Platform.environment['MAPLIBRE_IVI_DRIVE'] == '1') _toggleDrive();
    // MAPLIBRE_IVI_SELFTEST=1 runs split, unsplit, remove and add again on a
    // timer, for headless checks with screenshots.
    if (Platform.environment['MAPLIBRE_IVI_SELFTEST'] == '1') {
      void at(int seconds, VoidCallback step) => _selfTest.add(
        Timer(Duration(seconds: seconds), () => setState(step)),
      );
      at(15, () => _split = true);
      at(25, () => _split = false);
      at(30, () => _showMap = false);
      at(33, () => _showMap = true);
    }
  }

  @override
  void dispose() {
    for (final Timer t in _selfTest) {
      t.cancel();
    }
    _drive?.cancel();
    _signals?.close();
    _camera?.dispose();
    _left.dispose();
    _right.dispose();
    super.dispose();
  }

  /// The car, its turn signals and the follow button over the map.
  List<Widget> _driveOverlay(DriverCamera camera) {
    return <Widget>[
      Positioned.fill(child: VehicleOverlay(camera: camera)),
      Positioned(
        top: 12,
        left: 0,
        right: 0,
        child: IgnorePointer(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              TurnSignal(on: _left, right: false),
              const SizedBox(width: 120),
              TurnSignal(on: _right, right: true),
            ],
          ),
        ),
      ),
      Positioned(
        bottom: 24,
        left: 0,
        right: 0,
        child: Center(child: FollowButton(camera: camera)),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: _showMap && _mapStyle != null
                      ? MapLibreMap(
                          styleUrl: _mapStyle!,
                          initialCamera: _places.first.$2,
                          controller: _controller,
                          onUserGesture: () => _camera?.pause(),
                          detailByDistance: true,
                        )
                      : Center(
                          child: Text(
                            !_showMap
                                ? 'Map removed'
                                : _offlineError ?? 'Loading map',
                          ),
                        ),
                ),
                if (_camera != null && _showMap) ..._driveOverlay(_camera!),
                Positioned(
                  left: 12,
                  top: 12,
                  right: 12,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: <Widget>[
                            for (final (String name, MapCamera camera)
                                in _places)
                              FilledButton.tonal(
                                onPressed: () => _jumpTo(camera),
                                child: Text(name),
                              ),
                            IconButton(
                              tooltip: _driving ? 'Stop driving' : 'Drive',
                              isSelected: _driving,
                              onPressed: _toggleDrive,
                              icon: const Icon(Icons.directions_car),
                            ),
                            IconButton(
                              tooltip:
                                  'Driving theme: ${_theme.label}; '
                                  'tap for ${_theme.next.label}',
                              onPressed: _nextTheme,
                              icon: Icon(_theme.icon),
                            ),
                            if (canShowPhoto)
                              PhotoButton(
                                photo: _photo,
                                onPressed: _togglePhoto,
                                driving: _driving,
                              ),
                            IconButton(
                              tooltip:
                                  'Map view: ${_view.label}; '
                                  'tap for ${_view.next.label}',
                              onPressed: _nextView,
                              icon: Icon(_view.icon),
                            ),
                            IconButton(
                              tooltip: 'Turn left',
                              onPressed: () {
                                _camera?.pause();
                                _controller.bearingBy(-15);
                              },
                              icon: const Icon(Icons.rotate_left),
                            ),
                            IconButton(
                              tooltip: 'Turn right',
                              onPressed: () {
                                _camera?.pause();
                                _controller.bearingBy(15);
                              },
                              icon: const Icon(Icons.rotate_right),
                            ),
                            IconButton(
                              tooltip: 'Less tilt',
                              onPressed: () {
                                _camera?.pause();
                                _controller.pitchBy(-10);
                              },
                              icon: const Icon(Icons.arrow_upward),
                            ),
                            IconButton(
                              tooltip: 'More tilt',
                              onPressed: () {
                                _camera?.pause();
                                _controller.pitchBy(10);
                              },
                              icon: const Icon(Icons.arrow_downward),
                            ),
                            IconButton(
                              tooltip: _split ? 'Close panel' : 'Open panel',
                              onPressed: () => setState(() => _split = !_split),
                              icon: Icon(
                                _split
                                    ? Icons.close_fullscreen
                                    : Icons.vertical_split,
                              ),
                            ),
                            IconButton(
                              tooltip: _showMap ? 'Remove map' : 'Add map',
                              onPressed: () =>
                                  setState(() => _showMap = !_showMap),
                              icon: Icon(
                                _showMap ? Icons.layers_clear : Icons.layers,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // Map data credit; wraps instead of running off the edge.
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 4,
                  // Taps go through to the map and the Follow button.
                  child: IgnorePointer(
                    child: MapCredit(
                      mapAttribution(photo: _photoShown),
                      photo: _photoShown,
                      color: Colors.black54,
                      textAlign: TextAlign.right,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_split)
            const SizedBox(
              width: 360,
              child: ColoredBox(
                color: Color(0xFFEFF3F8),
                child: Center(child: Text('Side panel')),
              ),
            ),
        ],
      ),
    );
  }
}
