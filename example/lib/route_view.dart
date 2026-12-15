// The route on the map: the line ahead of the vehicle, the stops as signs
// standing at the roadside, and where the vehicle will stop marked on the
// road; and a calm panel with the next turn and the next stop.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_ivi/maplibre_ivi.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

const String _aheadSource = 'route-ahead';
const String _stopsSource = 'route-stops';

const String _routeColor = '#3d9bff'; // the vehicle arrow's blue
const String _nextColor = '#f8b500'; // the next stop: warm yellow
const String _requestColor = '#e8452c'; // requested: the stop lamp's red
const String _laterColor = '#8d9bb3'; // the stops after it: quiet grey-blue

/// Adds the route's sources (empty until [RouteView] fills them) and layers
/// to a driving style: the line on the road below the buildings, the stop
/// signs as 3D shapes, and the next stop's name above its sign in [font].
void addRouteLayers(Map<String, dynamic> style, {List<dynamic>? font}) {
  final Map<String, dynamic> sources =
      (style['sources'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  style['sources'] = sources;
  const Map<String, dynamic> empty = <String, dynamic>{
    'type': 'FeatureCollection',
    'features': <dynamic>[],
  };
  sources[_aheadSource] = <String, dynamic>{'type': 'geojson', 'data': empty};
  sources[_stopsSource] = <String, dynamic>{'type': 'geojson', 'data': empty};

  // A width in metres on the ground, as pixels at each zoom (at Tokyo's
  // latitude about 2 px per metre at zoom 18). On a line marked flat (the
  // 2D views, see RouteView.flat) never under [minPx]: seen from high up it
  // would be a hairline. The tilted views keep the plain width.
  List<dynamic> metres(double m, {double minPx = 0}) {
    final double atZoom18 = m * 2.06;
    final double low = atZoom18 / 256; // at zoom 10
    final double high = atZoom18 * 64; // at zoom 24
    // The zoom where the plain width reaches minPx; the floor only matters
    // below it. Between 10 and 24 it is a stop of its own (on the plain
    // curve, so the plain width stays exact); else the floor is the same
    // at both ends.
    final double from = 18 + math.log(minPx / atZoom18) / math.ln2;
    dynamic floored(double plain) => <dynamic>[
      'case',
      <dynamic>['==', <dynamic>['get', 'flat'], true],
      math.max(plain, minPx),
      plain,
    ];
    final bool floor = minPx > 0 && m > 0;
    return <dynamic>[
      'interpolate',
      <dynamic>['exponential', 2],
      <dynamic>['zoom'],
      10,
      floor ? floored(low) : low,
      if (floor && from > 10 && from < 24) ...<dynamic>[from, minPx],
      24,
      floor ? floored(high) : high,
    ];
  }

  dynamic part(String name) => <dynamic>[
    '==',
    <dynamic>['get', 'part'],
    name,
  ];

  final List<dynamic> layers = style['layers'] as List<dynamic>;
  // On the road: below the first 3D layer (the buildings).
  int below = layers.indexWhere(
    (dynamic l) => (l as Map<String, dynamic>)['type'] == 'fill-extrusion',
  );
  if (below < 0) below = layers.length;
  layers.insertAll(below, <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'route-ahead-casing',
      'type': 'line',
      'source': _aheadSource,
      'layout': <String, dynamic>{'line-join': 'round', 'line-cap': 'round'},
      'paint': <String, dynamic>{
        'line-color': '#0b3d73',
        'line-width': metres(5.5, minPx: 16),
        'line-opacity': 0.55,
      },
    },
    <String, dynamic>{
      'id': 'route-ahead',
      'type': 'line',
      'source': _aheadSource,
      'layout': <String, dynamic>{'line-join': 'round', 'line-cap': 'round'},
      'paint': <String, dynamic>{
        'line-color': _routeColor,
        'line-width': metres(3.6, minPx: 10),
        'line-opacity': 0.75,
      },
    },
    <String, dynamic>{
      'id': 'route-stop-area',
      'type': 'fill',
      'source': _stopsSource,
      'filter': part('area'),
      'paint': <String, dynamic>{
        'fill-color': <dynamic>['get', 'color'],
        'fill-opacity': 0.45,
      },
    },
  ]);
  // The signs: a pole and a plate facing the traffic, drawn like the
  // buildings, so they stand in the scene.
  layers.add(<String, dynamic>{
    'id': 'route-stop-signs',
    'type': 'fill-extrusion',
    'source': _stopsSource,
    'filter': <dynamic>['any', part('pole'), part('plate')],
    'paint': <String, dynamic>{
      'fill-extrusion-color': <dynamic>['get', 'color'],
      'fill-extrusion-base': <dynamic>['get', 'base'],
      'fill-extrusion-height': <dynamic>['get', 'height'],
      'fill-extrusion-opacity': 1,
    },
  });
  // The stops as round markers in their colour, for the flat views (see
  // RouteView.flat); on the tilted ones the 3D signs stand in the scene.
  layers.add(<String, dynamic>{
    'id': 'route-stop-dot',
    'type': 'circle',
    'source': _stopsSource,
    'filter': part('dot'),
    'paint': <String, dynamic>{
      'circle-color': <dynamic>['get', 'color'],
      'circle-radius': <dynamic>[
        '*',
        10,
        <dynamic>['get', 'size'],
      ],
      'circle-stroke-color': '#ffffff',
      'circle-stroke-width': 3,
      'circle-pitch-alignment': 'map',
    },
  });
  if (font != null) {
    layers.add(<String, dynamic>{
      'id': 'route-stop-name',
      'type': 'symbol',
      'source': _stopsSource,
      'filter': part('label'),
      'layout': <String, dynamic>{
        'text-field': <dynamic>[
          'format',
          <dynamic>['get', 'name'],
          <String, dynamic>{'font-scale': 1},
          '\n',
          <String, dynamic>{},
          <dynamic>['get', 'name_en'],
          <String, dynamic>{'font-scale': 0.6},
        ],
        'text-font': font,
        'text-size': 26,
        'text-anchor': 'bottom',
        'text-offset': <num>[0, -2.2],
        'text-allow-overlap': true,
        'text-ignore-placement': true,
      },
      'paint': <String, dynamic>{
        'text-color': '#ffffff',
        'text-halo-color': '#1a1f29',
        'text-halo-width': 2.5,
      },
    });
  }
}

/// Keeps the route layers on the map in step with the vehicle's progress:
/// the line from a little behind the vehicle to [ahead] metres in front,
/// and the stops from the next one on.
class RouteView {
  RouteView(
    this.controller,
    this.route, {
    this.ahead = 2000,
    this.nameWithin = 400,
    this.stops = true,
  });

  final MapLibreMapController controller;
  final DriveRoute route;
  final double ahead;

  /// Shows the stops (a bus); without, only the line.
  final bool stops;

  /// The next stop's name stands above its sign from this many metres
  /// away; from farther it would float in the sky.
  final double nameWithin;

  /// The map is seen from straight above (the 2D views): the stops show
  /// as round markers, since the 3D signs are mere dots from up there.
  bool flat = false;
  bool _sentFlat = false;

  double? _sentAlong;
  int? _sentStop;
  bool _sentName = false;
  bool _sentRequested = false;
  int _sentGeneration = -1;

  /// Updates the map for [p]: the line when the vehicle has moved 20 m,
  /// the stops when the next stop changes. With [requested] (a passenger
  /// pressed the stop button) the next stop is marked in the stop lamp's
  /// red. Cheap to call for every position.
  void update(RouteProgress? p, {bool requested = false}) {
    if (!controller.isReady) return;
    final bool newMap = controller.generation != _sentGeneration;
    final bool off = p == null || p.offRoute > RouteGuide.offRouteAfter;
    final double? along = off ? null : p.along;
    final int? stop = off ? null : p.nextStopIndex;
    final bool name = !off && p.toStop != null && p.toStop! < nameWithin;
    final bool lineChanged =
        (along == null) != (_sentAlong == null) ||
        (along != null && _ahead(along, _sentAlong!) > 20);
    // Sent at most once per change, also if the library can't take it.
    if (newMap || lineChanged || flat != _sentFlat) {
      _send(_aheadSource, _aheadData(along));
      _sentAlong = along;
    }
    if (newMap ||
        stop != _sentStop ||
        name != _sentName ||
        requested != _sentRequested ||
        flat != _sentFlat) {
      _send(_stopsSource, _stopsData(stop, name: name, requested: requested));
      _sentFlat = flat;
      _sentStop = stop;
      _sentName = name;
      _sentRequested = requested;
    }
    _sentGeneration = controller.generation;
  }

  /// How far the vehicle moved from [from] to [to], metres. Round a loop
  /// a small step back (position jitter while standing) counts as none.
  double _ahead(double to, double from) {
    final RouteLine line = route.line;
    if (!line.loop) return (to - from).abs();
    final double d = line.forward(from, to);
    return d > line.length - 50 ? 0 : d;
  }

  bool _send(String source, Map<String, dynamic> data) =>
      controller.setGeoJson(source, jsonEncode(data));

  Map<String, dynamic> _aheadData(double? along) {
    if (along == null) return _collection(const <Map<String, dynamic>>[]);
    // From behind the camera's eye, so the line's start is never seen.
    final List<(double, double)> line = route.line.slice(
      along - 80,
      along + ahead,
    );
    return _collection(<Map<String, dynamic>>[
      _feature(<String, dynamic>{'flat': flat}, 'LineString', <dynamic>[
        for (final (double lat, double lon) in line) <double>[lon, lat],
      ]),
    ]);
  }

  /// The stops from [next] on (round a loop, up to the last stop of an
  /// open route), as far as [ahead] beyond it, the next one marked; the
  /// ones just passed are left out.
  Map<String, dynamic> _stopsData(
    int? next, {
    required bool name,
    required bool requested,
  }) {
    final List<Map<String, dynamic>> features = <Map<String, dynamic>>[];
    if (next == null || !this.stops) return _collection(features);
    final List<RouteStop> stops = route.stops;
    final double from = stops[next].along;
    for (int j = 0; j < stops.length; j++) {
      if (!route.loop && next + j >= stops.length) break;
      final RouteStop s = stops[(next + j) % stops.length];
      if (j > 0 && route.line.forward(from, s.along) > ahead) break;
      features.addAll(
        _stopFeatures(
          s,
          isNext: j == 0,
          name: j == 0 && name,
          requested: j == 0 && requested,
        ),
      );
    }
    return _collection(features);
  }

  List<Map<String, dynamic>> _stopFeatures(
    RouteStop s, {
    required bool isNext,
    required bool name,
    required bool requested,
  }) {
    final RouteLine line = route.line;
    final double h = line.headingAt(s.along, 10);
    // Along the road and to its left, in metres east and north.
    final (double, double) fwd = (math.sin(h), math.cos(h));
    final (double, double) left = (-math.cos(h), math.sin(h));
    final (double sx, double sy) = line.toXY(s.latitude, s.longitude);
    List<dynamic> ring(List<(double, double)> xy) => <dynamic>[
      <dynamic>[
        for (final (double x, double y) in <(double, double)>[...xy, xy.first])
          () {
            final (double lat, double lon) = line.toLatLon(x, y);
            return <double>[lon, lat];
          }(),
      ],
    ];
    // A box centred at (cx, cy): a along the road, b across it.
    List<dynamic> box(double cx, double cy, double a, double b) {
      (double, double) at(double f, double l) =>
          (cx + fwd.$1 * f + left.$1 * l, cy + fwd.$2 * f + left.$2 * l);
      return ring(<(double, double)>[
        at(-a / 2, -b / 2),
        at(a / 2, -b / 2),
        at(a / 2, b / 2),
        at(-a / 2, b / 2),
      ]);
    }

    // The next stop stands taller, so it is seen from farther away.
    final double k = isNext ? 1.5 : 1;
    final String color = requested
        ? _requestColor
        : isNext
        ? _nextColor
        : _laterColor;
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[
      _feature(
        <String, dynamic>{
          'part': 'pole',
          'color': '#d6dbe4',
          'base': 0,
          'height': 3.2 * k,
        },
        'Polygon',
        box(sx, sy, 0.35 * k, 0.35 * k),
      ),
      // The plate across the road, facing the traffic.
      _feature(
        <String, dynamic>{
          'part': 'plate',
          'color': color,
          'base': 2.2 * k,
          'height': 3.6 * k,
        },
        'Polygon',
        box(sx, sy, 0.25 * k, 1.4 * k),
      ),
    ];
    if (isNext) {
      // Where the bus stops: a band in the lane next to the kerb, from 14 m
      // before the sign to 4 m after it.
      final double side = s.offset.sign == 0 ? 1 : s.offset.sign;
      final double outer = math.max(s.offset.abs() - 0.6, 3.0);
      final double inner = math.max(outer - 2.8, 0.4);
      final List<(double, double)> edge = <(double, double)>[];
      final List<(double, double)> kerb = <(double, double)>[];
      for (double d = -14; d <= 4; d += 2) {
        final (double px, double py) = line.pointAt(s.along + d);
        final double hd = line.headingAt(s.along + d, 10);
        final (double, double) l = (-math.cos(hd), math.sin(hd));
        edge.add((px + l.$1 * inner * side, py + l.$2 * inner * side));
        kerb.add((px + l.$1 * outer * side, py + l.$2 * outer * side));
      }
      out.add(
        _feature(
          <String, dynamic>{'part': 'area', 'color': color},
          'Polygon',
          ring(<(double, double)>[...edge, ...kerb.reversed]),
        ),
      );
    }
    if (flat) {
      out.add(
        _feature(
          <String, dynamic>{'part': 'dot', 'color': color, 'size': k},
          'Point',
          <double>[s.longitude, s.latitude],
        ),
      );
    }
    if (name) {
      out.add(
        _feature(
          <String, dynamic>{
            'part': 'label',
            'name': s.name,
            'name_en': s.nameEn ?? '',
          },
          'Point',
          <double>[s.longitude, s.latitude],
        ),
      );
    }
    return out;
  }

  static Map<String, dynamic> _collection(List<Map<String, dynamic>> f) =>
      <String, dynamic>{'type': 'FeatureCollection', 'features': f};

  static Map<String, dynamic> _feature(
    Map<String, dynamic> properties,
    String type,
    List<dynamic> coordinates,
  ) => <String, dynamic>{
    'type': 'Feature',
    'properties': properties,
    'geometry': <String, dynamic>{'type': type, 'coordinates': coordinates},
  };
}

/// What happens at the next stop: a passenger asked to get off, the doors
/// are open, or they have closed again after opening there, so nothing
/// holds the bus (it is the driver's call when to go).
@immutable
class StopStatus {
  const StopStatus({
    this.requested = false,
    this.doorsOpen = false,
    this.doorsClosedAgain = false,
  });

  final bool requested;
  final bool doorsOpen;
  final bool doorsClosedAgain;

  @override
  bool operator ==(Object other) =>
      other is StopStatus &&
      other.requested == requested &&
      other.doorsOpen == doorsOpen &&
      other.doorsClosedAgain == doorsClosedAgain;

  @override
  int get hashCode => Object.hash(requested, doorsOpen, doorsClosedAgain);
}

/// The next turn and the next stop, in two calm chips. Shows nothing off
/// the route; the turn only within [turnWithin] metres. With [stop], the
/// stop chip also shows a stop request and, at the stop, the doors.
class GuidancePanel extends StatelessWidget {
  const GuidancePanel({
    super.key,
    required this.progress,
    this.stop,
    this.showStops = true,
    this.turnWithin = 800,
  });

  final ValueListenable<RouteProgress?> progress;
  final ValueListenable<StopStatus>? stop;

  /// Shows the next stop (a bus); without, only the next turn.
  final bool showStops;
  final double turnWithin;

  /// Whether the panel would look the same for [a] and [b], so it need not
  /// rebuild for every position.
  static bool sameShown(RouteProgress? a, RouteProgress? b) {
    bool off(RouteProgress? p) =>
        p == null || p.offRoute > RouteGuide.offRouteAfter;
    if (off(a) || off(b)) return off(a) == off(b);
    String? metres(double? m) => m == null ? null : _distance(m);
    return identical(a!.nextTurn, b!.nextTurn) &&
        metres(a.toTurn) == metres(b.toTurn) &&
        a.nextStopIndex == b.nextStopIndex &&
        metres(a.toStop) == metres(b.toStop) &&
        a.atStop == b.atStop;
  }

  static const Color _chip = Color(0xCC12161E);
  static const Color _text = Color(0xFFF2F4F8);
  static const Color _dim = Color(0xFF9AA3B2);
  static const Color _stop = Color(0xFFF8B500);
  static const Color _request = Color(0xFFE8452C);
  static const Color _ok = Color(0xFF3DDC84); // the turn signals' green

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable?>[progress, stop]),
      builder: (BuildContext context, _) {
        final RouteProgress? p = progress.value;
        if (p == null || p.offRoute > RouteGuide.offRouteAfter) {
          return const SizedBox.shrink();
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (p.nextTurn != null && p.toTurn! <= turnWithin)
              _turnChip(p.nextTurn!, p.toTurn!),
            if (showStops && p.nextStop != null) ...<Widget>[
              if (p.nextTurn != null && p.toTurn! <= turnWithin)
                const SizedBox(width: 16),
              _stopChip(p, stop?.value ?? const StopStatus()),
            ],
          ],
        );
      },
    );
  }

  Widget _box(List<Widget> children) => DecoratedBox(
    decoration: BoxDecoration(
      color: _chip,
      borderRadius: BorderRadius.circular(18),
      // Seen also over the night sky, which is about as dark as the chip.
      border: Border.all(color: const Color(0x40FFFFFF)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );

  Widget _turnChip(RouteTurn t, double metres) {
    final IconData icon = t.angle < 70
        ? (t.right ? Icons.turn_slight_right : Icons.turn_slight_left)
        : t.angle > 130
        ? (t.right ? Icons.turn_sharp_right : Icons.turn_sharp_left)
        : (t.right ? Icons.turn_right : Icons.turn_left);
    return _box(<Widget>[
      Icon(icon, color: _text, size: 48),
      const SizedBox(width: 12),
      Text(
        _distance(metres),
        style: const TextStyle(color: _text, fontSize: 34),
      ),
    ]);
  }

  /// Two short lines, Japanese above English, as the stop names.
  static Widget _twoLines(String ja, String en, Color color) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Text(ja, style: TextStyle(color: color, fontSize: 26)),
      Text(en, style: const TextStyle(color: _dim, fontSize: 16)),
    ],
  );

  Widget _stopChip(RouteProgress p, StopStatus st) {
    final RouteStop s = p.nextStop!;
    // At the stop the doors matter, not the distance: open, then closed
    // again. Only a statement of the doors, never a prompt to go.
    final Widget where = !p.atStop
        ? Text(
            _distance(p.toStop!),
            style: const TextStyle(color: _text, fontSize: 30),
          )
        : st.doorsOpen
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.door_sliding, color: _text, size: 36),
              const SizedBox(width: 10),
              _twoLines('ドア開', 'Doors open', _text),
            ],
          )
        : st.doorsClosedAgain
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Green, as a doors-closed lamp; with the words a
              // statement of the doors, not "go".
              const Icon(Icons.check_circle, color: _ok, size: 34),
              const SizedBox(width: 10),
              _twoLines('ドア閉', 'Doors closed', _text),
            ],
          )
        : const Text('here', style: TextStyle(color: _text, fontSize: 30));
    return _box(<Widget>[
      const Icon(Icons.directions_bus, color: _stop, size: 40),
      const SizedBox(width: 14),
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(s.name, style: const TextStyle(color: _text, fontSize: 30)),
          if (s.nameEn != null)
            Text(s.nameEn!, style: const TextStyle(color: _dim, fontSize: 18)),
        ],
      ),
      const SizedBox(width: 18),
      where,
      // The stop button was pressed: like the lamp in the bus.
      if (st.requested && !st.doorsOpen) ...<Widget>[
        const SizedBox(width: 16),
        DecoratedBox(
          decoration: BoxDecoration(
            color: _request,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: _twoLines('止まります', 'Stopping', Colors.white),
          ),
        ),
      ],
    ]);
  }

  /// Rounded as a driver reads it: 10 m steps up close, then 50 m, then
  /// tenths of a kilometre.
  static String _distance(double m) {
    if (m < 200) return '${(m / 10).round() * 10} m';
    if (m < 1000) return '${(m / 50).round() * 50} m';
    return '${(m / 1000).toStringAsFixed(1)} km';
  }
}
