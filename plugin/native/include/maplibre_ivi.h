/*
 * maplibre-ivi: MapLibre Native rendered into a Flutter texture on
 * ivi-homescreen. C API for Dart FFI.
 *
 * Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
 *
 * Threads: every function may be called from any thread (normally the Dart UI
 * thread). Calls that change the map are queued to the map's own thread and
 * return at once. Sizes are in logical pixels; the framebuffer is
 * size * pixel_ratio.
 */
#ifndef MAPLIBRE_IVI_H_
#define MAPLIBRE_IVI_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MLIVI_EXPORT __attribute__((visibility("default")))
// No C++ exception leaves the library: it has its own hidden C++ runtime
// (#72), so one could not be caught, or unwound, by the caller.
#ifdef __cplusplus
#define MLIVI_NOEXCEPT noexcept
#else
#define MLIVI_NOEXCEPT
#endif

typedef struct MlIviMap MlIviMap;

typedef struct MlIviMapOptions {
  size_t struct_size; /* sizeof(MlIviMapOptions) */
  uint32_t width;     /* logical pixels */
  uint32_t height;
  float pixel_ratio;
  const char* style_url;  /* http(s):// or file:// */
  const char* cache_path; /* SQLite file for the tile cache; NULL for none */
  double latitude;
  double longitude;
  double zoom;
  double bearing; /* degrees */
  double pitch;   /* degrees */
  /* Added after the first version (struct_size tells which fields are
   * there). How detailed distant tiles are at a steep pitch, MapLibre's tile
   * level of detail: 0 MapLibre's default, 1 by distance from the camera
   * (far tiles at lower zoom: much less to draw towards the horizon). */
  uint32_t tile_lod_mode;
  double tile_lod_scale; /* larger: less detail sooner; 0 keeps the default */
} MlIviMapOptions;

/*
 * Creates a map and registers its texture with the engine. Blocks until the
 * texture is registered. Returns NULL on failure; see mlivi_last_error().
 */
MLIVI_EXPORT MlIviMap* mlivi_map_create(const MlIviMapOptions* options) MLIVI_NOEXCEPT;

/* The id to pass to Flutter's Texture widget. */
MLIVI_EXPORT int64_t mlivi_map_texture_id(const MlIviMap* map) MLIVI_NOEXCEPT;

MLIVI_EXPORT void mlivi_map_set_size(MlIviMap* map, uint32_t width,
                                     uint32_t height, float pixel_ratio) MLIVI_NOEXCEPT;
MLIVI_EXPORT void mlivi_map_set_style_url(MlIviMap* map, const char* url) MLIVI_NOEXCEPT;
MLIVI_EXPORT void mlivi_map_jump_to(MlIviMap* map, double latitude,
                                    double longitude, double zoom,
                                    double bearing, double pitch) MLIVI_NOEXCEPT;
/* Moves the camera there over duration_ms at a constant speed, from wherever
 * it is now (interrupting a move in progress), turning the shorter way. For
 * following a vehicle whose position arrives a few times a second. Added
 * after the first version: check for the symbol. */
MLIVI_EXPORT void mlivi_map_ease_to(MlIviMap* map, double latitude,
                                    double longitude, double zoom,
                                    double bearing, double pitch,
                                    uint32_t duration_ms) MLIVI_NOEXCEPT;
/* Free camera: the eye at (eye_latitude, eye_longitude), eye_altitude
 * metres above the ground, looking at a point on the ground. With 3D
 * terrain in the style, both rise and fall with the land (smoothed). For a chase
 * camera close behind a vehicle. Gestures afterwards work as usual. Added
 * after the first version: check for the symbol. */
MLIVI_EXPORT void mlivi_map_look_at(MlIviMap* map, double eye_latitude,
                                    double eye_longitude, double eye_altitude,
                                    double target_latitude,
                                    double target_longitude) MLIVI_NOEXCEPT;
/* Sets the data of the style's GeoJSON source source_id (a GeoJSON text).
 * The style declares the source; the data stays across style changes and
 * applies as soon as a style with that source has loaded. Returns 0 (see
 * mlivi_last_error) if the text is not valid GeoJSON. Parses on the calling
 * thread. Added after the first version: check for the symbol. */
MLIVI_EXPORT int mlivi_map_set_geojson(MlIviMap* map, const char* source_id,
                                       const char* geojson) MLIVI_NOEXCEPT;
/* Follows a point on screen, for a marker drawn over the map: after each
 * camera change the map projects (latitude, longitude) to logical pixels of
 * the map view. enabled = 0 stops it. Asynchronous, like the camera calls.
 * Added after the first version: check for the symbol. */
MLIVI_EXPORT void mlivi_map_track_point(MlIviMap* map, int enabled,
                                        double latitude, double longitude) MLIVI_NOEXCEPT;
/* The tracked point as last projected: out[0..3] = x, y (logical pixels
 * from the top left), the camera's bearing and pitch in degrees. Returns 1
 * if the point is in front of the camera (it may still be off the view),
 * 0 if it is behind it or no point is tracked, and -1 (out unchanged) while
 * the latest mlivi_map_track_point is not projected yet. Any thread. Added
 * after the first version: check for the symbol. */
MLIVI_EXPORT int mlivi_map_tracked_point(MlIviMap* map, double* out) MLIVI_NOEXCEPT;
/* Gestures, in logical pixels of the map view. */
MLIVI_EXPORT void mlivi_map_move_by(MlIviMap* map, double dx, double dy) MLIVI_NOEXCEPT;
MLIVI_EXPORT void mlivi_map_scale_by(MlIviMap* map, double scale, double x,
                                     double y) MLIVI_NOEXCEPT;
MLIVI_EXPORT void mlivi_map_rotate_by(MlIviMap* map, double x0, double y0,
                                      double x1, double y1) MLIVI_NOEXCEPT;
MLIVI_EXPORT void mlivi_map_pitch_by(MlIviMap* map, double degrees) MLIVI_NOEXCEPT;

// Turns the view by degrees: positive turns it to the right (a higher
// compass heading at the top of the screen).
MLIVI_EXPORT void mlivi_map_bearing_by(MlIviMap* map, double degrees) MLIVI_NOEXCEPT;

/* Unregisters the texture, stops the map thread and frees everything. */
MLIVI_EXPORT void mlivi_map_destroy(MlIviMap* map) MLIVI_NOEXCEPT;

/* Tunnels, for 3D terrain: tunnel i is a line of points[i] points, all lines
 * one after another in lat_lon as latitude, longitude. On such a line the
 * camera takes the height between the two entrances, not that of the hill
 * above; until the ground at both has been loaded once, it takes the hill's.
 * The tracked point stays on the hill, where the map draws the road. Replaces
 * the tunnels set before. Does nothing without 3D terrain. Added after the
 * first version: check for the symbol. */
MLIVI_EXPORT void mlivi_map_set_tunnels(MlIviMap* map, const double* lat_lon,
                                        const uint32_t* points,
                                        uint32_t tunnels) MLIVI_NOEXCEPT;

/* Haze over distant 3D terrain, towards a colour (each part 0 to 1), from
 * the next mlivi_map_look_at on. It is complete at distance metres from the
 * eye; 0 turns it off. MapLibre draws it only in steep views (tilted 60
 * degrees and more). Without 3D terrain it does nothing. Added after the
 * first version: check for the symbol. */
MLIVI_EXPORT void mlivi_map_set_haze(MlIviMap* map, float red, float green,
                                     float blue, float distance) MLIVI_NOEXCEPT;

/* What the MapLibre Native inside can draw beyond the usual layers, as
 * MLIVI_FEATURE_* bits. Check before using them in a style: MapLibre drops
 * a whole layer over one property it doesn't know. Added after the first
 * version: check for the symbol. */
#define MLIVI_FEATURE_MODELS 1u  /* layers of type "gltf" */
#define MLIVI_FEATURE_SHADOWS 2u /* fill-extrusion-shadow-* properties */
#define MLIVI_FEATURE_TERRAIN 4u /* the style's "terrain" */
MLIVI_EXPORT uint32_t mlivi_features(void) MLIVI_NOEXCEPT;

/* The last error on this thread, or "". */
MLIVI_EXPORT const char* mlivi_last_error(void) MLIVI_NOEXCEPT;

#ifdef __cplusplus
}
#endif

#endif /* MAPLIBRE_IVI_H_ */
