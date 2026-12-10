// Instrument cluster demo: two round gauges with the map between them, laid
// out for a wide 1920x720 cluster panel (scaled to fit other sizes, which
// also scales the map image). Black background, so on an LCD the edges of
// the panel disappear into the dashboard.
//
// Speed, engine speed and position come from the vehicle signals (drive.dart):
// a KUKSA.val databroker, or a simulated drive inside the app.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_ivi/maplibre_ivi.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';

import 'drive.dart';

const String _clusterStyle = String.fromEnvironment(
  'CLUSTER_STYLE_URL',
  defaultValue: 'https://tiles.openfreemap.org/styles/fiord',
);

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
const Color _route = Color(0xFF2E9BFF);

class ClusterApp extends StatelessWidget {
  const ClusterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'maplibre_ivi cluster',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _background,
      ),
      home: const ClusterPage(),
    );
  }
}

class ClusterPage extends StatefulWidget {
  const ClusterPage({super.key});

  @override
  State<ClusterPage> createState() => _ClusterPageState();
}

class _ClusterPageState extends State<ClusterPage> {
  final MapLibreMapController _controller = MapLibreMapController();
  VehicleSignals? _signals;
  StreamSubscription<VehicleState>? _sub;
  late final CameraFollower _camera = CameraFollower(_controller);
  final ValueNotifier<bool> _left = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _right = ValueNotifier<bool>(false);
  String? _style; // the driving version of the cluster style, once loaded

  // Notifiers instead of setState: only the gauges repaint, the map and the
  // rest of the tree are not rebuilt.
  final ValueNotifier<double> _speed = ValueNotifier<double>(0); // km/h
  final ValueNotifier<double> _rpm = ValueNotifier<double>(800);

  @override
  void initState() {
    super.initState();
    drivingStyle(_clusterStyle).then((String url) {
      if (mounted) setState(() => _style = url);
    });
    openVehicleSignals().then(
      (VehicleSignals signals) {
        if (!mounted) {
          signals.close();
          return;
        }
        _signals = signals;
        _sub = signals.states.listen(_onState);
      },
      onError: (Object e) => debugPrint('no vehicle signals: $e'),
    );
  }

  void _onState(VehicleState s) {
    _speed.value = s.speed;
    _rpm.value = s.engineSpeed;
    _left.value = s.indicatorLeft;
    _right.value = s.indicatorRight;
    _camera.update(s);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _signals?.close();
    _speed.dispose();
    _rpm.dispose();
    _left.dispose();
    _right.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) {
          // Laid out for 1920x720 and scaled to whatever the panel is.
          return FittedBox(
            child: SizedBox(
              width: 1920,
              height: 720,
              child: _cluster(),
            ),
          );
        },
      ),
    );
  }

  Widget _cluster() {
    return Stack(
      children: <Widget>[
        // Map between the gauges, fading into the black at its edges.
        Positioned(
          left: 620,
          top: 110,
          width: 680,
          height: 470,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (_style != null)
                  MapLibreMap(
                    styleUrl: _style!,
                    initialCamera: _clusterCamera,
                    controller: _controller,
                  ),
                const IgnorePointer(child: _EdgeFade()),
                const Center(child: VehicleMarker()),
              ],
            ),
          ),
        ),
        Positioned(
          left: 30,
          top: 70,
          width: 580,
          height: 580,
          child: _Gauge(
            value: _rpm,
            scale: 0.001,
            max: 8,
            step: 1,
            redFrom: 6.5,
            label: '1/min × 1000',
            centre: ValueListenableBuilder<double>(
              valueListenable: _speed,
              builder: (_, double speed, _) => _Gear(speed: speed),
            ),
          ),
        ),
        Positioned(
          right: 30,
          top: 70,
          width: 580,
          height: 580,
          child: _Gauge(
            value: _speed,
            max: 180,
            step: 20,
            centre: ValueListenableBuilder<double>(
              valueListenable: _speed,
              builder: (_, double speed, _) => _Speed(speed: speed),
            ),
          ),
        ),
        const Positioned(left: 620, right: 620, top: 40, child: _TopBar()),
        Positioned(
          left: 540,
          top: 24,
          child: TurnSignal(on: _left, right: false),
        ),
        Positioned(
          right: 540,
          top: 24,
          child: TurnSignal(on: _right, right: true),
        ),
        const Positioned(
          left: 620,
          right: 620,
          bottom: 60,
          child: _BottomBar(),
        ),
      ],
    );
  }
}

/// Darkens the map towards its edges so it blends into the black panel.
class _EdgeFade extends StatelessWidget {
  const _EdgeFade();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          radius: 0.95,
          colors: <Color>[Color(0x00000000), Color(0x00000000), _background],
          stops: <double>[0, 0.6, 1],
        ),
      ),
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
    this.redFrom,
    this.label,
  });

  final ValueListenable<double> value;
  final double scale;
  final double max;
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
              max: max,
              step: step,
              redFrom: redFrom,
              label: label,
            ),
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(
            painter: _NeedlePainter(value: value, scale: scale, max: max),
          ),
        ),
        Center(child: RepaintBoundary(child: centre)),
      ],
    );
  }
}

const double _gaugeStart = math.pi * 5 / 6; // 150°, lower left
const double _gaugeSweep = math.pi * 4 / 3; // 240°, clockwise

double _gaugeAngle(double v, double max) =>
    _gaugeStart + _gaugeSweep * (v.clamp(0, max) / max);

double _gaugeRadius(Size size) => size.shortestSide / 2 - 10;

/// The fixed part: ring, red zone, ticks, numbers and unit.
class _ScalePainter extends CustomPainter {
  _ScalePainter({
    required this.max,
    required this.step,
    this.redFrom,
    this.label,
  });

  final double max;
  final double step;
  final double? redFrom;
  final String? label;

  double _angle(double v) => _gaugeAngle(v, max);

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

    // Ticks and numbers.
    const int minorPerStep = 4;
    final int ticks = (max / step * minorPerStep).round();
    for (int i = 0; i <= ticks; i++) {
      final double v = i * step / minorPerStep;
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
              color: redFrom != null && v >= redFrom! ? _accent : _scale,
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
      old.max != max ||
      old.step != step ||
      old.redFrom != redFrom ||
      old.label != label;
}

/// The moving part: the needle, from the inner circle outwards.
class _NeedlePainter extends CustomPainter {
  _NeedlePainter({required this.value, required this.scale, required this.max})
    : super(repaint: value);

  final ValueListenable<double> value;
  final double scale;
  final double max;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset c = size.center(Offset.zero);
    final double r = _gaugeRadius(size);
    final double a = _gaugeAngle(value.value * scale, max);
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
      old.value != value || old.scale != scale || old.max != max;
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

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    const TextStyle style = TextStyle(color: _scale, fontSize: 26);
    return const Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(Icons.local_gas_station, color: _scale, size: 28),
            SizedBox(width: 8),
            Text('480 km', style: style),
          ],
        ),
        Row(
          children: <Widget>[
            Icon(Icons.navigation, color: _route, size: 28),
            SizedBox(width: 8),
            Text('Marunouchi', style: style),
          ],
        ),
      ],
    );
  }
}

class _BottomBar extends StatefulWidget {
  const _BottomBar();

  @override
  State<_BottomBar> createState() => _BottomBarState();
}

class _BottomBarState extends State<_BottomBar> {
  late final Timer _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final DateTime now = DateTime.now();
      if (now.minute != _now.minute) setState(() => _now = now);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const TextStyle style = TextStyle(color: _scale, fontSize: 30);
    final String time =
        '${_now.hour.toString().padLeft(2, '0')}:'
        '${_now.minute.toString().padLeft(2, '0')}';
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: <Widget>[
        Text(time, style: style),
        const Row(
          children: <Widget>[
            Icon(Icons.ac_unit, color: _dim, size: 26),
            SizedBox(width: 6),
            Text('8 °C', style: style),
          ],
        ),
      ],
    );
  }
}
