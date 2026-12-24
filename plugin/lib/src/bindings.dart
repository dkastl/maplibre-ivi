// FFI bindings for libmaplibre_ivi.so (plugin/native/include/maplibre_ivi.h).
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final class MlIviMapOptions extends Struct {
  @Size()
  external int structSize;
  @Uint32()
  external int width;
  @Uint32()
  external int height;
  @Float()
  external double pixelRatio;
  external Pointer<Utf8> styleUrl;
  external Pointer<Utf8> cachePath;
  @Double()
  external double latitude;
  @Double()
  external double longitude;
  @Double()
  external double zoom;
  @Double()
  external double bearing;
  @Double()
  external double pitch;
  // Added after the first version.
  @Uint32()
  external int tileLodMode;
  @Double()
  external double tileLodScale;
}

final class MlIviMap extends Opaque {}

/// The native library. MAPLIBRE_IVI_LIBRARY names it explicitly; otherwise
/// the dynamic linker searches (LD_LIBRARY_PATH, the bundle's lib folder).
DynamicLibrary _open() {
  final String? path = Platform.environment['MAPLIBRE_IVI_LIBRARY'];
  return DynamicLibrary.open(
    path != null && path.isNotEmpty ? path : 'libmaplibre_ivi.so',
  );
}

class Bindings {
  Bindings._(DynamicLibrary lib)
    : create = lib
          .lookupFunction<
            Pointer<MlIviMap> Function(Pointer<MlIviMapOptions>),
            Pointer<MlIviMap> Function(Pointer<MlIviMapOptions>)
          >('mlivi_map_create'),
      textureId = lib
          .lookupFunction<
            Int64 Function(Pointer<MlIviMap>),
            int Function(Pointer<MlIviMap>)
          >('mlivi_map_texture_id'),
      setSize = lib
          .lookupFunction<
            Void Function(Pointer<MlIviMap>, Uint32, Uint32, Float),
            void Function(Pointer<MlIviMap>, int, int, double)
          >('mlivi_map_set_size'),
      setStyleUrl = lib
          .lookupFunction<
            Void Function(Pointer<MlIviMap>, Pointer<Utf8>),
            void Function(Pointer<MlIviMap>, Pointer<Utf8>)
          >('mlivi_map_set_style_url'),
      jumpTo = lib
          .lookupFunction<
            Void Function(
              Pointer<MlIviMap>,
              Double,
              Double,
              Double,
              Double,
              Double,
            ),
            void Function(
              Pointer<MlIviMap>,
              double,
              double,
              double,
              double,
              double,
            )
          >('mlivi_map_jump_to'),
      moveBy = lib
          .lookupFunction<
            Void Function(Pointer<MlIviMap>, Double, Double),
            void Function(Pointer<MlIviMap>, double, double)
          >('mlivi_map_move_by'),
      scaleBy = lib
          .lookupFunction<
            Void Function(Pointer<MlIviMap>, Double, Double, Double),
            void Function(Pointer<MlIviMap>, double, double, double)
          >('mlivi_map_scale_by'),
      rotateBy = lib
          .lookupFunction<
            Void Function(Pointer<MlIviMap>, Double, Double, Double, Double),
            void Function(Pointer<MlIviMap>, double, double, double, double)
          >('mlivi_map_rotate_by'),
      pitchBy = lib
          .lookupFunction<
            Void Function(Pointer<MlIviMap>, Double),
            void Function(Pointer<MlIviMap>, double)
          >('mlivi_map_pitch_by'),
      // Newer than the first version: a library built before them still
      // loads; easeTo then jumps, bearingBy does nothing.
      lookAt = lib.providesSymbol('mlivi_map_look_at')
          ? lib.lookupFunction<
              Void Function(
                Pointer<MlIviMap>,
                Double,
                Double,
                Double,
                Double,
                Double,
              ),
              void Function(
                Pointer<MlIviMap>,
                double,
                double,
                double,
                double,
                double,
              )
            >('mlivi_map_look_at')
          : null,
      easeTo = lib.providesSymbol('mlivi_map_ease_to')
          ? lib.lookupFunction<
              Void Function(
                Pointer<MlIviMap>,
                Double,
                Double,
                Double,
                Double,
                Double,
                Uint32,
              ),
              void Function(
                Pointer<MlIviMap>,
                double,
                double,
                double,
                double,
                double,
                int,
              )
            >('mlivi_map_ease_to')
          : null,
      bearingBy = lib.providesSymbol('mlivi_map_bearing_by')
          ? lib.lookupFunction<
              Void Function(Pointer<MlIviMap>, Double),
              void Function(Pointer<MlIviMap>, double)
            >('mlivi_map_bearing_by')
          : ((Pointer<MlIviMap> _, double _) {}),
      trackPoint = lib.providesSymbol('mlivi_map_track_point')
          ? lib.lookupFunction<
              Void Function(Pointer<MlIviMap>, Int32, Double, Double),
              void Function(Pointer<MlIviMap>, int, double, double)
            >('mlivi_map_track_point')
          : null,
      trackedPoint = lib.providesSymbol('mlivi_map_tracked_point')
          ? lib.lookupFunction<
              Int32 Function(Pointer<MlIviMap>, Pointer<Double>),
              int Function(Pointer<MlIviMap>, Pointer<Double>)
            >('mlivi_map_tracked_point')
          : null,
      setGeoJson = lib.providesSymbol('mlivi_map_set_geojson')
          ? lib.lookupFunction<
              Int32 Function(Pointer<MlIviMap>, Pointer<Utf8>, Pointer<Utf8>),
              int Function(Pointer<MlIviMap>, Pointer<Utf8>, Pointer<Utf8>)
            >('mlivi_map_set_geojson')
          : null,
      setTunnels = lib.providesSymbol('mlivi_map_set_tunnels')
          ? lib.lookupFunction<
              Void Function(
                Pointer<MlIviMap>,
                Pointer<Double>,
                Pointer<Uint32>,
                Uint32,
              ),
              void Function(
                Pointer<MlIviMap>,
                Pointer<Double>,
                Pointer<Uint32>,
                int,
              )
            >('mlivi_map_set_tunnels')
          : null,
      setHaze = lib.providesSymbol('mlivi_map_set_haze')
          ? lib.lookupFunction<
              Void Function(Pointer<MlIviMap>, Float, Float, Float, Float),
              void Function(Pointer<MlIviMap>, double, double, double, double)
            >('mlivi_map_set_haze')
          : null,
      features = lib.providesSymbol('mlivi_features')
          ? lib.lookupFunction<Uint32 Function(), int Function()>(
              'mlivi_features',
            )
          : (() => 0),
      destroy = lib
          .lookupFunction<
            Void Function(Pointer<MlIviMap>),
            void Function(Pointer<MlIviMap>)
          >('mlivi_map_destroy'),
      lastError = lib
          .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
            'mlivi_last_error',
          );

  static final Bindings instance = Bindings._(_open());

  final Pointer<MlIviMap> Function(Pointer<MlIviMapOptions>) create;
  final int Function(Pointer<MlIviMap>) textureId;
  final void Function(Pointer<MlIviMap>, int, int, double) setSize;
  final void Function(Pointer<MlIviMap>, Pointer<Utf8>) setStyleUrl;
  final void Function(Pointer<MlIviMap>, double, double, double, double, double)
  jumpTo;
  final void Function(Pointer<MlIviMap>, double, double) moveBy;
  final void Function(Pointer<MlIviMap>, double, double, double) scaleBy;
  final void Function(Pointer<MlIviMap>, double, double, double, double)
  rotateBy;
  final void Function(Pointer<MlIviMap>, double) pitchBy;
  final void Function(Pointer<MlIviMap>, double) bearingBy;
  final void Function(
    Pointer<MlIviMap>,
    double,
    double,
    double,
    double,
    double,
  )?
  lookAt;
  final void Function(
    Pointer<MlIviMap>,
    double,
    double,
    double,
    double,
    double,
    int,
  )?
  easeTo;
  final void Function(Pointer<MlIviMap>, int, double, double)? trackPoint;
  final int Function(Pointer<MlIviMap>, Pointer<Double>)? trackedPoint;
  final int Function(Pointer<MlIviMap>, Pointer<Utf8>, Pointer<Utf8>)?
  setGeoJson;
  final void Function(Pointer<MlIviMap>, Pointer<Double>, Pointer<Uint32>, int)?
  setTunnels;
  final void Function(Pointer<MlIviMap>, double, double, double, double)?
  setHaze;
  final int Function() features;
  final void Function(Pointer<MlIviMap>) destroy;
  final Pointer<Utf8> Function() lastError;
}
