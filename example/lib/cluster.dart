// Instrument cluster demo: two round gauges with the map between them, for a
// wide cluster panel (1920x720). Black background, so on an LCD the edges of
// the panel disappear into the dashboard.
//
// Speed and engine speed are simulated until vehicle signals come in (#10).
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:maplibre_ivi/maplibre_ivi.dart';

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
  late final Timer _timer;
  final Stopwatch _clock = Stopwatch()..start();

  double _speed = 0; // km/h
  double _rpm = 800;

  @override
  void initState() {
    super.initState();
    // A calm simulated city drive: speed swings between 15 and 55 km/h.
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final double t = _clock.elapsedMilliseconds / 1000;
      final double speed = 35 + 20 * math.sin(t / 8);
      final double gearSpeed = speed % 20;
      setState(() {
        _speed = speed;
        _rpm = speed < 1 ? 800 : 1100 + gearSpeed * 110;
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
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
                MapLibreMap(
                  styleUrl: _clusterStyle,
                  initialCamera: _clusterCamera,
                  controller: _controller,
                ),
                const IgnorePointer(child: _EdgeFade()),
                const Center(child: _VehicleMarker()),
              ],
            ),
          ),
        ),
        Positioned(
          left: 30,
          top: 70,
          width: 580,
          height: 580,
          child: CustomPaint(
            painter: _GaugePainter(
              value: _rpm / 1000,
              max: 8,
              step: 1,
              redFrom: 6.5,
              label: '1/min × 1000',
            ),
            child: Center(child: _Gear(speed: _speed)),
          ),
        ),
        Positioned(
          right: 30,
          top: 70,
          width: 580,
          height: 580,
          child: CustomPaint(
            painter: _GaugePainter(
              value: _speed,
              max: 180,
              step: 20,
              label: 'km/h',
            ),
            child: Center(child: _Speed(speed: _speed)),
          ),
        ),
        const Positioned(left: 620, right: 620, top: 40, child: _TopBar()),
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

/// The own vehicle: an arrow in the middle of the map.
class _VehicleMarker extends StatelessWidget {
  const _VehicleMarker();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: const Size(44, 44), painter: _ArrowPainter());
  }
}

class _ArrowPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Path arrow = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(size.width / 2, size.height * 0.72)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawShadow(arrow, Colors.black, 6, false);
    canvas.drawPath(arrow, Paint()..color = _route);
    canvas.drawPath(
      arrow,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A round gauge: 240° of scale, ticks, numbers and a red needle.
class _GaugePainter extends CustomPainter {
  _GaugePainter({
    required this.value,
    required this.max,
    required this.step,
    required this.label,
    this.redFrom,
  });

  final double value;
  final double max;
  final double step;
  final String label;
  final double? redFrom;

  static const double _start = math.pi * 5 / 6; // 150°, lower left
  static const double _sweep = math.pi * 4 / 3; // 240°

  double _angle(double v) => _start + _sweep * (v.clamp(0, max) / max);

  @override
  void paint(Canvas canvas, Size size) {
    final Offset c = size.center(Offset.zero);
    final double r = size.shortestSide / 2 - 10;

    // Outer ring.
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      _start,
      _sweep,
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
    final int minorPerStep = 4;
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
      }
    }

    // Unit label at the bottom.
    final TextPainter unit = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(color: _dim, fontSize: 22),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    unit.paint(canvas, c + Offset(-unit.width / 2, r * 0.62));

    // Needle, from the inner circle outwards.
    final double a = _angle(value);
    final Offset dir = Offset(math.cos(a), math.sin(a));
    canvas.drawLine(
      c + dir * (r * 0.42),
      c + dir * (r - 8),
      Paint()
        ..color = _accent
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round,
    );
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
  bool shouldRepaint(_GaugePainter old) => old.value != value;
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

class _BottomBar extends StatelessWidget {
  const _BottomBar();

  @override
  Widget build(BuildContext context) {
    const TextStyle style = TextStyle(color: _scale, fontSize: 30);
    return StreamBuilder<DateTime>(
      stream: Stream<DateTime>.periodic(
        const Duration(seconds: 1),
        (_) => DateTime.now(),
      ),
      initialData: DateTime.now(),
      builder: (BuildContext context, AsyncSnapshot<DateTime> s) {
        final DateTime now = s.data!;
        final String time =
            '${now.hour.toString().padLeft(2, '0')}:'
            '${now.minute.toString().padLeft(2, '0')}';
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
      },
    );
  }
}
