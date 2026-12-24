// Instrument cluster demo: the map fills a wide 1920x720 cluster panel
// (scaled to fit other sizes, which also scales the map image), with two
// round gauges on darkened sides and a bar of trip data on top. For an
// electric vehicle the left gauge shows the motor's power instead of the
// engine speed, and the bar the battery instead of the tank.
//
// Everything shown comes from the vehicle signals (drive.dart):
// a KUKSA.val databroker, or a simulated drive inside the app.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_ivi/maplibre_ivi.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

import 'aerial.dart';
import 'cluster_info.dart';
import 'drive.dart';
import 'map_views.dart';
import 'plateau.dart';
import 'route_view.dart';
import 'themes.dart';

// On Gyoko-dori, between Tokyo Station and the Imperial Palace, heading to
// the palace.
const MapCamera _clusterCamera = MapCamera(
  latitude: 35.6819,
  longitude: 139.76275,
  zoom: 17,
  pitch: 55,
  bearing: -72,
);

const Color _background = Color(0xFF000000);
const Color _scale = Color(0xFFE8E8E8);
const Color _dim = Color(0xFF8A8F98);
const Color _accent = Color(0xFFE53935);
const Color _charge = Color(0xFF3DDC84); // regeneration: charging

class ClusterApp extends StatelessWidget {
  const ClusterApp({super.key, this.mode = DemoMode.shuttle});

  /// What the cluster shows of the route, and which vehicle it simulates
  /// without KUKSA.
  final DemoMode mode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'maplibre_ivi cluster',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _background,
        // Stop names in Japanese, also where the system has no such font.
        fontFamilyFallback: const <String>['Noto Sans JP'],
      ),
      home: ClusterPage(mode: mode),
    );
  }
}

class ClusterPage extends StatefulWidget {
  const ClusterPage({super.key, this.mode = DemoMode.shuttle});

  final DemoMode mode;

  @override
  State<ClusterPage> createState() => _ClusterPageState();
}

class _ClusterPageState extends State<ClusterPage> {
  final MapLibreMapController _controller = MapLibreMapController();
  late final DriverCamera _camera = DriverCamera(_controller, view: _view);

  /// How the map follows the vehicle (issue #52).
  MapView _view = MapView.fromEnvironment(MapView.immersive);

  void _nextView() {
    setState(() => _view = _view.next);
    _camera.view = _view;
    _routeView?.flat = _view.flat;
    // Back to following: a switch while the map was moved by hand.
    if (!_camera.following.value) _camera.resume();
  }

  VehicleSignals? _signals;
  StreamSubscription<VehicleState>? _sub;
  RouteGuide? _guide;
  RouteView? _routeView;
  KuksaRoute? _routeSignal;
  StreamSubscription<String?>? _routeSub;
  KuksaDemoMode? _modeSignal;
  StreamSubscription<DemoMode?>? _modeSub;

  /// The demo mode: the start mode until the app on the centre display
  /// sets one over KUKSA.
  late final ValueNotifier<DemoMode> _mode = ValueNotifier<DemoMode>(
    widget.mode,
  );

  /// The route the vehicle follows (bundled, or set over KUKSA), shown
  /// when the mode shows routes.
  DriveRoute? _route;
  final ValueNotifier<RouteProgress?> _progress = ValueNotifier<RouteProgress?>(
    null,
  );
  final ValueNotifier<StopStatus> _stopStatus = ValueNotifier<StopStatus>(
    const StopStatus(),
  );
  int? _doorsOpenedAt; // the stop where the doors opened, while there
  String? _style; // the themed driving style, once loaded
  MapTheme _theme = MapTheme.fromEnvironment(MapTheme.night);
  bool _photo = startWithPhoto;
  bool _photoShown = false; // by [_style]

  // Notifiers instead of setState: only what changed repaints, the map and
  // the rest of the tree are not rebuilt. Rounded values notify only when
  // the shown text changes.
  final ValueNotifier<double> _speed = ValueNotifier<double>(0); // km/h
  final ValueNotifier<double> _rpm = ValueNotifier<double>(800);
  final ValueNotifier<double> _power = ValueNotifier<double>(0); // kW
  final ValueNotifier<bool> _electric = ValueNotifier<bool>(false);
  final ValueNotifier<int?> _battery = ValueNotifier<int?>(null); // %
  final ValueNotifier<int?> _fuel = ValueNotifier<int?>(null); // %
  final ValueNotifier<bool> _charging = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _left = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _right = ValueNotifier<bool>(false);
  final ValueNotifier<int?> _range = ValueNotifier<int?>(null); // km
  final ValueNotifier<double?> _trip = ValueNotifier<double?>(null); // km
  final ValueNotifier<int?> _temperature = ValueNotifier<int?>(null); // °C
  double? _odometerAtStart;

  @override
  void initState() {
    super.initState();
    _loadStyle();
    _start();
  }

  Future<void> _start() async {
    // Without the route file the cluster still follows the vehicle over
    // KUKSA, just without the route.
    final DriveRoute? route = await loadDriveRoute().then<DriveRoute?>(
      (DriveRoute r) => r,
      onError: (Object e) {
        debugPrint('no route: $e');
        return null;
      },
    );
    final VehicleSignals signals;
    try {
      signals = await openVehicleSignals(widget.mode, route);
    } catch (e) {
      debugPrint('no vehicle signals: $e');
      return;
    }
    if (!mounted) {
      await signals.close();
      return;
    }
    // Free drive shows no route; the simulation still drives round it.
    _useRoute(route);
    // Over KUKSA another app can set the route and the demo mode; until it
    // does, the bundled route and the start mode stay.
    _routeSignal = openRouteSignal();
    _routeSub = _routeSignal?.routes.listen(_onRouteSignal);
    _modeSignal = openDemoModeSignal();
    _modeSub = _modeSignal?.modes.listen(_onModeSignal);
    _signals = signals;
    _sub = signals.states.listen(_onState);
  }

  void _loadStyle() {
    final MapTheme theme = _theme;
    final bool photo = _photo;
    drivingStyle(themeBaseStyle, theme: theme, photo: photo).then((String url) {
      if (!mounted || theme != _theme || photo != _photo) return;
      setState(() {
        _style = url;
        // The base style itself, if the driving style couldn't be made.
        _photoShown = photo && url != themeBaseStyle;
      });
      _camera.haze = skyColor(theme);
    });
  }

  void _nextTheme() {
    setState(() => _theme = _theme.next);
    _loadStyle();
  }

  void _togglePhoto() {
    setState(() => _photo = !_photo);
    _loadStyle();
  }

  void _useRoute(DriveRoute? route) {
    _route = route;
    _camera.route = route;
    _showRoute();
  }

  /// Shows [_route] as the mode does: not at all in free drive, without
  /// its stops for a car.
  void _showRoute() {
    final DriveRoute? route = _mode.value.showsRoute ? _route : null;
    _routeView?.update(null); // takes the old route off the map
    _guide = route == null ? null : RouteGuide(route);
    _routeView = route == null
        ? null
        : (RouteView(_controller, route, stops: _mode.value.busStops)
            ..flat = _view.flat);
    _progress.value = null;
    _camera.turnAhead = false;
  }

  void _onModeSignal(DemoMode? mode) {
    // Not set (yet), or not a mode this app knows: keep the one shown.
    if (mode == null || mode == _mode.value) return;
    debugPrint('demo mode set over KUKSA: ${mode.label}');
    _mode.value = mode;
    _showRoute();
  }

  void _onRouteSignal(String? geojson) {
    if (geojson == null) return; // not set (yet): keep the route shown
    if (geojson.isEmpty) {
      debugPrint('route cleared over KUKSA');
      _useRoute(null);
      return;
    }
    try {
      final DriveRoute route = DriveRoute.fromGeoJson(geojson);
      debugPrint(
        'route set over KUKSA: ${(route.line.length / 1000).toStringAsFixed(1)}'
        ' km, ${route.loop ? 'a loop' : 'open'}, ${route.stops.length} stops',
      );
      _useRoute(route);
    } on Object catch (e) {
      // A broken route never replaces a working one.
      debugPrint('route over KUKSA ignored: $e');
    }
  }

  void _onState(VehicleState s) {
    _speed.value = s.speed;
    _rpm.value = s.engineSpeed;
    _electric.value = s.isElectric;
    if (s.motorPower != null) _power.value = s.motorPower!;
    // Charging while it brakes; a little regeneration rolling is noise.
    _charging.value = (s.motorPower ?? 0) < -5;
    if (s.batteryCharge != null) _battery.value = s.batteryCharge!.round();
    if (s.fuelLevel != null) _fuel.value = s.fuelLevel!.round();
    // Hazard lights: both arrows, blinking together.
    _left.value = s.indicatorLeft || s.hazard;
    _right.value = s.indicatorRight || s.hazard;
    if (s.range != null) _range.value = s.range!.round();
    if (s.traveledDistance != null) {
      // Start the trip at the first value, and again if the odometer goes
      // back (a feeder restarted, or a stale value from before).
      if (_odometerAtStart == null || s.traveledDistance! < _odometerAtStart!) {
        _odometerAtStart = s.traveledDistance;
      }
      _trip.value =
          ((s.traveledDistance! - _odometerAtStart!) * 10).floor() / 10;
    }
    if (s.airTemperature != null)
      _temperature.value = s.airTemperature!.round();
    final RouteProgress? p = _guide?.update(s);
    if (!GuidancePanel.sameShown(_progress.value, p)) _progress.value = p;
    final bool atStop = p != null && p.atStop;
    if (!atStop) {
      _doorsOpenedAt = null;
    } else if (s.doorsOpen) {
      _doorsOpenedAt = p.nextStopIndex;
    }
    _stopStatus.value = StopStatus(
      requested: s.stopRequested,
      doorsOpen: s.doorsOpen,
      doorsClosedAgain:
          atStop &&
          _doorsOpenedAt == p.nextStopIndex &&
          !s.doorsOpen &&
          !s.stopRequested,
    );
    _routeView?.update(p, requested: s.stopRequested);
    // Close in before a turn of the route, like for a turn signal.
    _camera.turnAhead =
        p != null &&
        p.offRoute <= RouteGuide.offRouteAfter &&
        p.toTurn != null &&
        p.toTurn! < 60;
    _camera.update(s);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _signals?.close();
    _routeSub?.cancel();
    _routeSignal?.close();
    _modeSub?.cancel();
    _modeSignal?.close();
    _camera.dispose();
    for (final ChangeNotifier n in <ChangeNotifier>[
      _speed,
      _rpm,
      _power,
      _electric,
      _battery,
      _fuel,
      _charging,
      _left,
      _right,
      _range,
      _trip,
      _temperature,
      _progress,
      _stopStatus,
      _mode,
    ]) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) {
          // Laid out for 1920x720 and scaled to whatever the panel is.
          return FittedBox(
            child: SizedBox(width: 1920, height: 720, child: _cluster()),
          );
        },
      ),
    );
  }

  Widget _cluster() {
    const double gauge = 440;
    return Stack(
      children: <Widget>[
        // The map fills the panel; the gauges sit on darkened sides.
        if (_style != null)
          Positioned.fill(
            child: MapLibreMap(
              styleUrl: _style!,
              initialCamera: _clusterCamera,
              controller: _controller,
              onUserGesture: _camera.pause,
              detailByDistance: true,
            ),
          ),
        const Positioned.fill(child: IgnorePointer(child: _SideShade())),
        Positioned.fill(child: VehicleOverlay(camera: _camera, size: 52)),
        Positioned(
          left: 40,
          top: (720 - gauge) / 2,
          width: gauge,
          height: gauge,
          child: ValueListenableBuilder<bool>(
            valueListenable: _electric,
            builder: (_, bool electric, _) {
              final Widget gear = ValueListenableBuilder<double>(
                valueListenable: _speed,
                builder: (_, double speed, _) => _Gear(speed: speed),
              );
              // Electric: the motor's power, kW; below zero (green) it
              // brakes and charges the battery.
              return _scaled(
                electric
                    ? _Gauge(
                        value: _power,
                        min: -150,
                        max: 250,
                        step: 50,
                        chargeTo: 0,
                        label: 'kW',
                        centre: gear,
                      )
                    : _Gauge(
                        value: _rpm,
                        scale: 0.001,
                        max: 8,
                        step: 1,
                        redFrom: 6.5,
                        label: '1/min × 1000',
                        centre: gear,
                      ),
              );
            },
          ),
        ),
        Positioned(
          right: 40,
          top: (720 - gauge) / 2,
          width: gauge,
          height: gauge,
          child: _scaled(
            _Gauge(
              value: _speed,
              max: 180,
              step: 20,
              centre: ValueListenableBuilder<double>(
                valueListenable: _speed,
                builder: (_, double speed, _) => _Speed(speed: speed),
              ),
            ),
          ),
        ),
        // Under the gauges, in the open bottom of their arcs: energy next
        // to the power or engine speed, the distances next to the speed.
        Positioned(
          left: 40,
          width: 440,
          top: 540,
          child: Center(
            child: EnergyPanel(
              electric: _electric,
              battery: _battery,
              fuel: _fuel,
              charging: _charging,
            ),
          ),
        ),
        Positioned(
          right: 40,
          width: 440,
          top: 540,
          child: Center(
            // Smaller rather than past the box with long distances.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: DistancePanel(range: _range, trip: _trip),
            ),
          ),
        ),
        // Between the turn arrows, above the turn and stop panel.
        Positioned(
          left: 0,
          right: 0,
          top: 26,
          child: Center(child: ClockBar(temperature: _temperature)),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 92,
          child: Center(
            child: ValueListenableBuilder<DemoMode>(
              valueListenable: _mode,
              builder: (_, DemoMode mode, _) => GuidancePanel(
                progress: _progress,
                stop: _stopStatus,
                showStops: mode.busStops,
              ),
            ),
          ),
        ),
        Positioned(
          left: 520,
          top: 14,
          child: TurnSignal(on: _left, right: false),
        ),
        Positioned(
          right: 520,
          top: 14,
          child: TurnSignal(on: _right, right: true),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: _photoShown ? 52 : 28,
          child: Center(child: FollowButton(camera: _camera)),
        ),
        // Map data credit, small, under the follow button, between the
        // gauges.
        Positioned(
          left: 480,
          right: 480,
          bottom: 6,
          child: MapCredit(
            mapAttribution(photo: _photoShown),
            photo: _photoShown,
            color: _dim.withValues(alpha: 0.7),
          ),
        ),
        if (canShowPhoto)
          Positioned(
            right: 140,
            bottom: 24,
            child: PhotoButton(
              photo: _photo,
              onPressed: _togglePhoto,
              iconSize: 40,
              color: _dim,
            ),
          ),
        Positioned(
          right: 84,
          bottom: 24,
          child: IconButton(
            tooltip: 'Map view: ${_view.label}; tap for ${_view.next.label}',
            onPressed: _nextView,
            iconSize: 40,
            color: _dim,
            icon: Icon(_view.icon),
          ),
        ),
        Positioned(
          right: 28,
          bottom: 24,
          child: IconButton(
            tooltip: '${_theme.label}: tap for ${_theme.next.label}',
            onPressed: _nextTheme,
            iconSize: 40,
            color: _dim,
            icon: Icon(_theme.icon),
          ),
        ),
      ],
    );
  }
}

/// A gauge drawn at its 580 px design size, scaled to the box it is in.
Widget _scaled(Widget gauge) =>
    FittedBox(child: SizedBox.square(dimension: 580, child: gauge));

/// Darkens the sides behind the gauges and the top behind the turn signals
/// and the turn and stop panel, so they stay readable over the map.
class _SideShade extends StatelessWidget {
  const _SideShade();

  @override
  Widget build(BuildContext context) {
    return const Stack(
      fit: StackFit.expand,
      children: <Widget>[
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: <Color>[
                Color(0xF0000000),
                Color(0xB0000000),
                Color(0x00000000),
                Color(0x00000000),
                Color(0xB0000000),
                Color(0xF0000000),
              ],
              stops: <double>[0, 0.2, 0.34, 0.66, 0.8, 1],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0xC0000000),
                Color(0x00000000),
                Color(0x00000000),
                Color(0x80000000),
              ],
              stops: <double>[0, 0.18, 0.85, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// A round gauge: the scale is painted once, the needle on each change.
class _Gauge extends StatelessWidget {
  const _Gauge({
    required this.value,
    required this.max,
    required this.step,
    required this.centre,
    this.scale = 1,
    this.min = 0,
    this.redFrom,
    this.chargeTo,
    this.label,
  });

  final ValueListenable<double> value;
  final double scale;
  final double min;
  final double max;

  /// A green zone from [min] up to this: charging, in a power gauge.
  final double? chargeTo;
  final double step;
  final double? redFrom;
  final String? label;
  final Widget centre;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        RepaintBoundary(
          child: CustomPaint(
            painter: _ScalePainter(
              min: min,
              max: max,
              step: step,
              redFrom: redFrom,
              chargeTo: chargeTo,
              label: label,
            ),
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(
            painter: _NeedlePainter(
              value: value,
              scale: scale,
              min: min,
              max: max,
            ),
          ),
        ),
        Center(child: RepaintBoundary(child: centre)),
      ],
    );
  }
}

const double _gaugeStart = math.pi * 5 / 6; // 150°, lower left
const double _gaugeSweep = math.pi * 4 / 3; // 240°, clockwise

double _gaugeAngle(double v, double min, double max) =>
    _gaugeStart + _gaugeSweep * ((v.clamp(min, max) - min) / (max - min));

double _gaugeRadius(Size size) => size.shortestSide / 2 - 10;

/// The fixed part: ring, red zone, ticks, numbers and unit.
class _ScalePainter extends CustomPainter {
  _ScalePainter({
    required this.min,
    required this.max,
    required this.step,
    this.redFrom,
    this.chargeTo,
    this.label,
  });

  final double min;
  final double max;
  final double step;
  final double? redFrom;
  final double? chargeTo;
  final String? label;

  double _angle(double v) => _gaugeAngle(v, min, max);

  @override
  void paint(Canvas canvas, Size size) {
    final Offset c = size.center(Offset.zero);
    final double r = _gaugeRadius(size);

    // Outer ring.
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      _gaugeStart,
      _gaugeSweep,
      false,
      Paint()
        ..color = const Color(0xFF2A2D33)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    if (redFrom != null) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r - 22),
        _angle(redFrom!),
        _angle(max) - _angle(redFrom!),
        false,
        Paint()
          ..color = _accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 40,
      );
    }
    if (chargeTo != null) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r - 22),
        _angle(min),
        _angle(chargeTo!) - _angle(min),
        false,
        Paint()
          ..color = _charge.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 40,
      );
    }

    // Ticks and numbers.
    const int minorPerStep = 4;
    final int ticks = ((max - min) / step * minorPerStep).round();
    for (int i = 0; i <= ticks; i++) {
      final double v = min + i * step / minorPerStep;
      final double a = _angle(v);
      final bool major = i % minorPerStep == 0;
      final Offset dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(
        c + dir * (r - (major ? 44 : 22)),
        c + dir * (r - 4),
        Paint()
          ..color = major ? _scale : _dim
          ..strokeWidth = major ? 5 : 2,
      );
      if (major) {
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: v.round().toString(),
            style: TextStyle(
              color: redFrom != null && v >= redFrom!
                  ? _accent
                  : chargeTo != null && v < chargeTo!
                  ? _charge
                  : _scale,
              fontSize: 40,
              fontWeight: FontWeight.w500,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          c + dir * (r - 84) - Offset(tp.width / 2, tp.height / 2),
        );
        tp.dispose();
      }
    }

    // Unit label at the bottom.
    if (label != null) {
      final TextPainter unit = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(color: _dim, fontSize: 22),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      unit.paint(canvas, c + Offset(-unit.width / 2, r * 0.62));
      unit.dispose();
    }

    canvas.drawCircle(
      c,
      r * 0.42,
      Paint()
        ..color = const Color(0xFF1C1F24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_ScalePainter old) =>
      old.min != min ||
      old.chargeTo != chargeTo ||
      old.max != max ||
      old.step != step ||
      old.redFrom != redFrom ||
      old.label != label;
}

/// The moving part: the needle, from the inner circle outwards.
class _NeedlePainter extends CustomPainter {
  _NeedlePainter({
    required this.value,
    required this.scale,
    required this.min,
    required this.max,
  }) : super(repaint: value);

  final ValueListenable<double> value;
  final double scale;
  final double min;
  final double max;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset c = size.center(Offset.zero);
    final double r = _gaugeRadius(size);
    final double a = _gaugeAngle(value.value * scale, min, max);
    final Offset dir = Offset(math.cos(a), math.sin(a));
    canvas.drawLine(
      c + dir * (r * 0.42),
      c + dir * (r - 8),
      Paint()
        ..color = _accent
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_NeedlePainter old) =>
      old.value != value ||
      old.scale != scale ||
      old.min != min ||
      old.max != max;
}

class _Speed extends StatelessWidget {
  const _Speed({required this.speed});

  final double speed;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          speed.round().toString(),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 110,
            fontWeight: FontWeight.w300,
            height: 1,
          ),
        ),
        const Text('km/h', style: TextStyle(color: _dim, fontSize: 26)),
      ],
    );
  }
}

class _Gear extends StatelessWidget {
  const _Gear({required this.speed});

  final double speed;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          speed < 1 ? 'P' : 'D',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 110,
            fontWeight: FontWeight.w300,
            height: 1,
          ),
        ),
        const Text('READY', style: TextStyle(color: _dim, fontSize: 22)),
      ],
    );
  }
}
