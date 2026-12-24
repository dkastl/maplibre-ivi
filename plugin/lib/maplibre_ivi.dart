// MapLibre Native maps for Flutter apps on ivi-homescreen.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:ffi' hide Size;
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'src/bindings.dart';

/// Whether the MapLibre Native in the library draws glTF models (layers of
/// type `gltf`). Without it, it leaves such layers out.
final bool mapDrawsModels = Bindings.instance.features() & 1 != 0;

/// Whether it draws building shadows (`fill-extrusion-shadow-*`, an
/// experimental patch). Without it, leave these properties out of the style:
/// MapLibre drops the whole layer over a property it doesn't know.
final bool mapDrawsShadows = Bindings.instance.features() & 2 != 0;

/// Whether it draws 3D terrain (the style's `terrain`, a draft in MapLibre
/// Native). Without it, the ground is flat.
final bool mapDrawsTerrain = Bindings.instance.features() & 4 != 0;

/// Where a map showed a tracked point: see
/// [MapLibreMapController.trackedPoint].
class TrackedPoint {
  const TrackedPoint._(this.position, this.bearing, this.pitch)
    : pending = false;
  const TrackedPoint._pending()
    : position = null,
      bearing = 0,
      pitch = 0,
      pending = true;

  /// In logical pixels from the map's top left; null if the point is behind
  /// the camera or none is tracked.
  final Offset? position;

  /// The camera's bearing and pitch, in degrees, when it was projected.
  final double bearing, pitch;

  /// The map has not projected the latest point yet; nothing else is set.
  final bool pending;
}

/// Where the map starts.
class MapCamera {
  const MapCamera({
    required this.latitude,
    required this.longitude,
    this.zoom = 14,
    this.bearing = 0,
    this.pitch = 0,
  });

  final double latitude;
  final double longitude;
  final double zoom;
  final double bearing;
  final double pitch;
}

/// Gives access to a [MapLibreMap] once it has been created.
class MapLibreMapController {
  Pointer<MlIviMap> __map = nullptr;
  int _generation = 0;

  Pointer<MlIviMap> get _map => __map;
  set _map(Pointer<MlIviMap> map) {
    if (map != nullptr && map != __map) _generation++;
    __map = map;
  }

  /// Goes up each time a new map is attached (created anew after a removal
  /// or a pixel ratio change, which starts at its initial camera).
  int get generation => _generation;

  bool get isReady => _map != nullptr;

  void jumpTo(MapCamera camera) {
    if (!isReady) return;
    Bindings.instance.jumpTo(
      _map,
      camera.latitude,
      camera.longitude,
      camera.zoom,
      camera.bearing,
      camera.pitch,
    );
  }

  void setStyleUrl(String url) {
    if (!isReady) return;
    final Pointer<Utf8> u = url.toNativeUtf8();
    Bindings.instance.setStyleUrl(_map, u);
    malloc.free(u);
  }

  /// Tilts the map by [degrees] (positive tilts towards the horizon).
  void pitchBy(double degrees) {
    if (isReady) Bindings.instance.pitchBy(_map, degrees);
  }

  /// Moves the camera to [camera] over [duration] at a constant speed,
  /// turning the shorter way. Call it with each new vehicle position to
  /// follow the vehicle smoothly.
  void easeTo(MapCamera camera, Duration duration) {
    if (!isReady) return;
    final Bindings b = Bindings.instance;
    final ease = b.easeTo;
    if (ease == null) {
      jumpTo(camera);
      return;
    }
    ease(
      _map,
      camera.latitude,
      camera.longitude,
      camera.zoom,
      camera.bearing,
      camera.pitch,
      duration.inMilliseconds,
    );
  }

  /// Places the eye at [eyeLatitude]/[eyeLongitude], [eyeAltitude] metres
  /// up, looking at a point on the ground: a chase camera close behind a
  /// vehicle. Returns false (and does nothing) with a library older than
  /// this call.
  bool lookAt({
    required double eyeLatitude,
    required double eyeLongitude,
    required double eyeAltitude,
    required double targetLatitude,
    required double targetLongitude,
  }) {
    final look = Bindings.instance.lookAt;
    if (!isReady || look == null) return false;
    look(
      _map,
      eyeLatitude,
      eyeLongitude,
      eyeAltitude,
      targetLatitude,
      targetLongitude,
    );
    return true;
  }

  /// Tunnels, each a line of (latitude, longitude): over 3D terrain,
  /// [lookAt] takes the height between the two entrances there, not that of
  /// the hill above. Replaces those set before.
  void setTunnels(List<List<(double, double)>> tunnels) {
    final set = Bindings.instance.setTunnels;
    if (!isReady || set == null) return;
    final List<(double, double)> all = <(double, double)>[
      for (final List<(double, double)> t in tunnels) ...t,
    ];
    final Pointer<Double> points = malloc<Double>(all.length * 2 + 1);
    final Pointer<Uint32> counts = malloc<Uint32>(tunnels.length + 1);
    for (int i = 0; i < all.length; i++) {
      points[2 * i] = all[i].$1;
      points[2 * i + 1] = all[i].$2;
    }
    for (int i = 0; i < tunnels.length; i++) {
      counts[i] = tunnels[i].length;
    }
    set(_map, points, counts, tunnels.length);
    malloc.free(points);
    malloc.free(counts);
  }

  /// Haze over distant 3D terrain, towards [color], from the next [lookAt]
  /// on; complete at [distance] metres from the eye, 0 for none.
  void setHaze(Color color, double distance) {
    if (!isReady) return;
    Bindings.instance.setHaze?.call(_map, color.r, color.g, color.b, distance);
  }

  /// Sets the data of the style's GeoJSON source [sourceId] to [geojson]
  /// (GeoJSON text). The style declares the source; the data stays across
  /// style changes. Returns false if the map is not ready, the text is not
  /// valid GeoJSON, or the library is older than this call.
  bool setGeoJson(String sourceId, String geojson) {
    final set = Bindings.instance.setGeoJson;
    if (!isReady || set == null) return false;
    final Pointer<Utf8> id = sourceId.toNativeUtf8();
    final Pointer<Utf8> data = geojson.toNativeUtf8();
    try {
      return set(_map, id, data) != 0;
    } finally {
      malloc.free(id);
      malloc.free(data);
    }
  }

  /// Whether this library can follow a point on screen ([trackPoint]).
  bool get canTrackPoints =>
      Bindings.instance.trackPoint != null &&
      Bindings.instance.trackedPoint != null;

  /// Follows the point at [latitude]/[longitude] on screen, for a marker
  /// drawn over the map: after each camera change the map works out where
  /// it shows the point (see [trackedPoint]). With null, stops. Returns
  /// false (and does nothing) if the map is not ready or the library is
  /// older than this call.
  bool trackPoint(double? latitude, double? longitude) {
    final track = Bindings.instance.trackPoint;
    if (!isReady || track == null) return false;
    if (latitude == null || longitude == null) {
      track(_map, 0, 0, 0);
    } else {
      track(_map, 1, latitude, longitude);
    }
    return true;
  }

  /// Where the map showed the [trackPoint] point after its last camera
  /// change, in logical pixels from the map's top left (maybe off the
  /// view), with the camera's bearing and pitch then; see [TrackedPoint].
  /// Null if the map is not ready or the library is older than this call.
  /// The camera moves on the map's own thread, so this may be a frame
  /// behind.
  TrackedPoint? trackedPoint() {
    final read = Bindings.instance.trackedPoint;
    if (!isReady || read == null) return null;
    final Pointer<Double> out = _trackedOut;
    final int result = read(_map, out);
    if (result < 0) return const TrackedPoint._pending();
    return TrackedPoint._(
      result == 0 ? null : Offset(out[0], out[1]),
      out[2],
      out[3],
    );
  }

  // Read each frame while the map is moved by hand: one buffer for all
  // (Dart calls this on one thread).
  static final Pointer<Double> _trackedOut = malloc<Double>(4);

  /// Turns the view by [degrees] (positive turns it to the right, like a
  /// higher compass heading).
  void bearingBy(double degrees) {
    if (isReady) Bindings.instance.bearingBy(_map, degrees);
  }
}

/// A MapLibre map, rendered by MapLibre Native into a Flutter texture.
///
/// Pan with one finger, zoom and rotate with two, tilt with two fingers
/// moving up or down together. With a mouse: drag to pan, wheel to zoom,
/// right-drag to rotate (left/right) and tilt (up/down).
class MapLibreMap extends StatefulWidget {
  const MapLibreMap({
    super.key,
    required this.styleUrl,
    required this.initialCamera,
    this.cachePath,
    this.controller,
    this.onUserGesture,
    this.detailByDistance = false,
  });

  final String styleUrl;
  final MapCamera initialCamera;

  /// A file for MapLibre's tile cache; none when null. Read once, when the
  /// map is created.
  final String? cachePath;
  final MapLibreMapController? controller;

  /// Called when the user starts moving the map (drag, pinch, scroll, right
  /// drag), for example to stop following a vehicle.
  final VoidCallback? onUserGesture;

  /// At a steep pitch, loads tiles by their distance from the camera: near
  /// ones in full detail, far ones at a lower zoom (MapLibre's distance
  /// tile level of detail). Much less to draw towards the horizon, so much
  /// faster on devices without a fast GPU (in our CPU-rendered test, 30
  /// frames a second instead of 4 with 3D buildings at about 80°). Read
  /// once, when the map is created. Only applies above 60° of pitch.
  final bool detailByDistance;

  @override
  State<MapLibreMap> createState() => _MapLibreMapState();
}

class _MapLibreMapState extends State<MapLibreMap> {
  Pointer<MlIviMap> _map = nullptr;
  int? _textureId;
  String? _error;
  Size _size = Size.zero;
  double _ratio = 1;

  // Gesture state.
  double _lastScale = 1;
  double _lastRotation = 0;
  Offset _lastFocal = Offset.zero;
  int _pointers = 0;

  void _create(Size size, double ratio) {
    final Bindings b = Bindings.instance;
    final Pointer<MlIviMapOptions> o = calloc<MlIviMapOptions>();
    final Pointer<Utf8> style = widget.styleUrl.toNativeUtf8();
    final Pointer<Utf8> cache = widget.cachePath?.toNativeUtf8() ?? nullptr;
    try {
      o.ref
        ..structSize = sizeOf<MlIviMapOptions>()
        ..width = size.width.round()
        ..height = size.height.round()
        ..pixelRatio = ratio
        ..styleUrl = style
        ..cachePath = cache
        ..latitude = widget.initialCamera.latitude
        ..longitude = widget.initialCamera.longitude
        ..zoom = widget.initialCamera.zoom
        ..bearing = widget.initialCamera.bearing
        ..pitch = widget.initialCamera.pitch
        ..tileLodMode = widget.detailByDistance ? 1 : 0
        ..tileLodScale = 0;
      _map = b.create(o);
      if (_map == nullptr) {
        _error = b.lastError().toDartString();
        return;
      }
      _textureId = b.textureId(_map);
      widget.controller?._map = _map;
      _size = size;
      _ratio = ratio;
    } finally {
      malloc.free(style);
      if (cache != nullptr) malloc.free(cache);
      calloc.free(o);
    }
  }

  void _resize(Size size, double ratio) {
    if (_map == nullptr || (size == _size && ratio == _ratio)) return;
    if (!size.isFinite || size.width < 1 || size.height < 1) return;
    if (ratio != _ratio) {
      // MapLibre's renderer keeps the pixel ratio it was created with (for
      // example when the window moves to a screen with another scale): start
      // a new map. The camera goes back to initialCamera.
      _destroy();
      _create(size, ratio);
      return;
    }
    _size = size;
    Bindings.instance.setSize(
      _map,
      size.width.round(),
      size.height.round(),
      ratio,
    );
  }

  void _destroy() {
    if (_map == nullptr) return;
    widget.controller?._map = nullptr;
    Bindings.instance.destroy(_map);
    _map = nullptr;
    _textureId = null;
  }

  @override
  void didUpdateWidget(MapLibreMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._map = nullptr;
      widget.controller?._map = _map;
    }
    if (oldWidget.styleUrl != widget.styleUrl && _map != nullptr) {
      final Pointer<Utf8> url = widget.styleUrl.toNativeUtf8();
      try {
        Bindings.instance.setStyleUrl(_map, url);
      } finally {
        malloc.free(url);
      }
    }
  }

  @override
  void dispose() {
    _destroy();
    super.dispose();
  }

  void _onScaleStart(ScaleStartDetails d) {
    widget.onUserGesture?.call();
    _lastScale = 1;
    _lastRotation = 0;
    _lastFocal = d.localFocalPoint;
    _pointers = d.pointerCount;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (_map == nullptr) return;
    final Bindings b = Bindings.instance;
    final Offset delta = d.localFocalPoint - _lastFocal;
    _lastFocal = d.localFocalPoint;
    if (d.pointerCount != _pointers) {
      // A finger was added or lifted: start over without a jump.
      _pointers = d.pointerCount;
      _lastScale = d.scale;
      _lastRotation = d.rotation;
      return;
    }
    if (d.pointerCount >= 2 &&
        (d.scale - 1).abs() < 0.05 &&
        delta.dy.abs() > 2 * delta.dx.abs()) {
      // Two fingers moving up or down together: tilt.
      b.pitchBy(_map, -delta.dy * 0.5);
    } else if (delta != Offset.zero) {
      b.moveBy(_map, delta.dx, delta.dy);
    }
    if (d.pointerCount >= 2) {
      final double scale = d.scale / _lastScale;
      if ((scale - 1).abs() > 1e-4) {
        b.scaleBy(_map, scale, d.localFocalPoint.dx, d.localFocalPoint.dy);
      }
      final double rotation = d.rotation - _lastRotation;
      if (rotation.abs() > 1e-4) {
        // Fingers turning clockwise turn the map clockwise: bearing goes down.
        b.bearingBy(_map, -rotation * 180 / math.pi);
      }
    }
    _lastScale = d.scale;
    _lastRotation = d.rotation;
  }

  /// Right mouse button drag: left/right rotates, up/down tilts. Dragging
  /// right raises the bearing, as MapLibre GL JS does below the centre.
  void _onPointerMove(PointerMoveEvent e) {
    if (_map == nullptr || (e.buttons & kSecondaryMouseButton) == 0) return;
    widget.onUserGesture?.call();
    final Bindings b = Bindings.instance;
    if (e.delta.dx != 0) b.bearingBy(_map, e.delta.dx * 0.4);
    if (e.delta.dy != 0) b.pitchBy(_map, -e.delta.dy * 0.3);
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (_map == nullptr || e is! PointerScrollEvent) return;
    widget.onUserGesture?.call();
    final double scale = math.pow(2, -e.scrollDelta.dy / 300).toDouble();
    Bindings.instance.scaleBy(
      _map,
      scale,
      e.localPosition.dx,
      e.localPosition.dy,
    );
  }

  @override
  Widget build(BuildContext context) {
    final double ratio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = constraints.biggest;
        if (_map == nullptr &&
            _error == null &&
            size.width >= 1 &&
            size.height >= 1 &&
            size.isFinite) {
          _create(size, ratio);
        } else {
          _resize(size, ratio);
        }
        if (_error != null) {
          return Center(child: Text('Map error: $_error'));
        }
        if (_textureId == null) return const SizedBox.expand();
        return Listener(
          onPointerSignal: _onPointerSignal,
          onPointerMove: _onPointerMove,
          child: GestureDetector(
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            // OpenGL renders bottom-up; Flutter's textures are top-down.
            child: Transform.flip(
              flipY: true,
              child: Texture(textureId: _textureId!),
            ),
          ),
        );
      },
    );
  }
}
