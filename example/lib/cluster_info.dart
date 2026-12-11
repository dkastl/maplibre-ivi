// The cluster's readouts under the gauges: energy under the left one
// (battery or fuel, and the range), time, outside temperature and trip
// under the right one. Numbers bright, units small and dim; an icon only
// where the shape says more than a word.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const Color _bright = Color(0xFFE8E8E8);
const Color _dim = Color(0xFF8A8F98);
const Color _track = Color(0xFF2A2F36);
const Color _charging = Color(0xFF3DDC84); // as the gauge's charging zone
const Color _low = Color(0xFFFFB300); // amber: plan a charge or a stop
const Color _empty = Color(0xFFE53935);

/// The level's colour: amber at 20 % and below, red at 10 % and below.
Color levelColor(int? percent) {
  if (percent == null) return _dim;
  if (percent <= 10) return _empty;
  if (percent <= 20) return _low;
  return _bright;
}

/// [value] large and bright, [unit] small and dim after it.
Widget _reading(String value, String unit, {double size = 36}) {
  return Text.rich(
    TextSpan(
      children: <InlineSpan>[
        TextSpan(
          text: value,
          // Even-width digits: the number doesn't shift as it changes.
          style: TextStyle(
            color: _bright,
            fontSize: size,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        TextSpan(
          text: ' $unit',
          style: TextStyle(color: _dim, fontSize: size * 0.6),
        ),
      ],
    ),
  );
}

/// Energy: an electric vehicle's battery (a battery shape filled to the
/// charge, a bolt while it charges) or a car's fuel (a bar from E to F),
/// and the range.
class EnergyPanel extends StatelessWidget {
  const EnergyPanel({
    super.key,
    required this.electric,
    required this.battery,
    required this.fuel,
    required this.charging,
    required this.range,
  });

  final ValueListenable<bool> electric;
  final ValueListenable<int?> battery; // %
  final ValueListenable<int?> fuel; // %
  final ValueListenable<bool> charging;
  final ValueListenable<int?> range; // km

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: electric,
      builder: (_, bool electric, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (electric) _battery() else _fuel(),
          const SizedBox(height: 10),
          ValueListenableBuilder<int?>(
            valueListenable: range,
            builder: (_, int? km, _) => _reading(km?.toString() ?? '–', 'km'),
          ),
        ],
      ),
    );
  }

  Widget _battery() {
    return ValueListenableBuilder<int?>(
      valueListenable: battery,
      builder: (_, int? percent, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ValueListenableBuilder<bool>(
            valueListenable: charging,
            builder: (_, bool charging, _) => CustomPaint(
              size: const Size(132, 44),
              painter: _BatteryPainter(percent, charging: charging),
            ),
          ),
          const SizedBox(width: 18),
          SizedBox(
            width: 96,
            child: _reading(percent?.toString() ?? '–', '%', size: 32),
          ),
        ],
      ),
    );
  }

  Widget _fuel() {
    return ValueListenableBuilder<int?>(
      valueListenable: fuel,
      builder: (_, int? percent, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.local_gas_station, color: levelColor(percent), size: 30),
          const SizedBox(width: 12),
          const Text('E', style: TextStyle(color: _dim, fontSize: 18)),
          const SizedBox(width: 8),
          CustomPaint(
            size: const Size(150, 44),
            painter: _FuelPainter(percent),
          ),
          const SizedBox(width: 8),
          const Text('F', style: TextStyle(color: _dim, fontSize: 18)),
        ],
      ),
    );
  }
}

/// A battery outline with its terminal, filled to the charge; a bolt over
/// it while the motor brakes and charges it.
class _BatteryPainter extends CustomPainter {
  _BatteryPainter(this.percent, {required this.charging});

  final int? percent;
  final bool charging;

  @override
  void paint(Canvas canvas, Size size) {
    const double nub = 7, stroke = 2.5, gap = 4;
    final Rect body = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - nub - stroke,
      size.height - stroke,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(body, const Radius.circular(7)),
      Paint()
        ..color = _dim
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(body.right + 1, size.height / 2 - 8, nub - 1, 16),
        const Radius.circular(2),
      ),
      Paint()..color = _dim,
    );
    final Rect inside = body.deflate(stroke / 2 + gap);
    if (percent != null && percent! > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            inside.left,
            inside.top,
            inside.width * (percent!.clamp(0, 100) / 100),
            inside.height,
          ),
          const Radius.circular(4),
        ),
        Paint()..color = levelColor(percent),
      );
    }
    if (charging) _bolt(canvas, body.center, body.height * 0.8);
  }

  /// A lightning bolt [h] high around [c], dark-edged so it reads over the
  /// fill.
  void _bolt(Canvas canvas, Offset c, double h) {
    final double w = h * 0.55;
    final Path p = Path()
      ..moveTo(c.dx + w * 0.15, c.dy - h / 2)
      ..lineTo(c.dx - w / 2, c.dy + h * 0.08)
      ..lineTo(c.dx - w * 0.02, c.dy + h * 0.08)
      ..lineTo(c.dx - w * 0.15, c.dy + h / 2)
      ..lineTo(c.dx + w / 2, c.dy - h * 0.1)
      ..lineTo(c.dx + w * 0.02, c.dy - h * 0.1)
      ..close();
    canvas.drawPath(
      p,
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(p, Paint()..color = _charging);
  }

  @override
  bool shouldRepaint(_BatteryPainter old) =>
      old.percent != percent || old.charging != charging;
}

/// A fuel bar from E to F with a tick at each quarter.
class _FuelPainter extends CustomPainter {
  _FuelPainter(this.percent);

  final int? percent;

  @override
  void paint(Canvas canvas, Size size) {
    const double h = 12;
    final double y = size.height / 2 - h / 2;
    final RRect track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, y, size.width, h),
      const Radius.circular(h / 2),
    );
    canvas.drawRRect(track, Paint()..color = _track);
    if (percent != null && percent! > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, y, size.width * (percent!.clamp(0, 100) / 100), h),
          const Radius.circular(h / 2),
        ),
        Paint()..color = levelColor(percent),
      );
    }
    final Paint tick = Paint()
      ..color = _dim
      ..strokeWidth = 2;
    for (int i = 0; i <= 4; i++) {
      final double x = 1 + (size.width - 2) * i / 4;
      canvas.drawLine(Offset(x, y + h + 4), Offset(x, y + h + 10), tick);
    }
  }

  @override
  bool shouldRepaint(_FuelPainter old) => old.percent != percent;
}

/// The time, large, and below it the outside temperature and the trip.
class TripPanel extends StatefulWidget {
  const TripPanel({super.key, required this.temperature, required this.trip});

  final ValueListenable<int?> temperature; // °C
  final ValueListenable<double?> trip; // km

  @override
  State<TripPanel> createState() => _TripPanelState();
}

class _TripPanelState extends State<TripPanel> {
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
    final String time =
        '${_now.hour.toString().padLeft(2, '0')}:'
        '${_now.minute.toString().padLeft(2, '0')}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          time,
          style: const TextStyle(
            color: _bright,
            fontSize: 48,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ValueListenableBuilder<int?>(
              valueListenable: widget.temperature,
              builder: (_, int? c, _) =>
                  _reading(c?.toString() ?? '–', '°C', size: 30),
            ),
            Container(
              width: 2,
              height: 26,
              margin: const EdgeInsets.symmetric(horizontal: 20),
              color: _track,
            ),
            const Text(
              'TRIP ',
              style: TextStyle(color: _dim, fontSize: 18, letterSpacing: 1),
            ),
            ValueListenableBuilder<double?>(
              valueListenable: widget.trip,
              builder: (_, double? km, _) =>
                  _reading(km?.toStringAsFixed(1) ?? '–', 'km', size: 30),
            ),
          ],
        ),
      ],
    );
  }
}
