// The cluster's readouts: energy under the left gauge (battery or fuel),
// the distances under the right one (range and trip), time and outside
// temperature at the top centre. Numbers bright, units small and dim; an
// icon only where the shape says more than a word.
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
        if (unit.isNotEmpty)
          TextSpan(
            text: ' $unit',
            style: TextStyle(color: _dim, fontSize: size * 0.6),
          ),
      ],
    ),
  );
}

/// Energy: an electric vehicle's battery (a battery shape filled to the
/// charge, a bolt while it charges) or a car's fuel (a bar from E to F).
class EnergyPanel extends StatelessWidget {
  const EnergyPanel({
    super.key,
    required this.electric,
    required this.battery,
    required this.fuel,
    required this.charging,
  });

  final ValueListenable<bool> electric;
  final ValueListenable<int?> battery; // %
  final ValueListenable<int?> fuel; // %
  final ValueListenable<bool> charging;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: electric,
      builder: (_, bool electric, _) => electric ? _battery() : _fuel(),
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

/// A small dim caption before a reading, such as TRIP.
Widget _caption(String text) => Text(
  '$text ',
  style: const TextStyle(color: _dim, fontSize: 18, letterSpacing: 1),
);

/// A thin upright line between two readings: a text bar, so a Row aligned
/// on the baseline sets it with the digits.
Widget _divider() => const Padding(
  padding: EdgeInsets.symmetric(horizontal: 18),
  child: Text(
    '|',
    style: TextStyle(color: _track, fontSize: 32, fontWeight: FontWeight.w300),
  ),
);

/// The distances: the range left, and the trip.
class DistancePanel extends StatelessWidget {
  const DistancePanel({super.key, required this.range, required this.trip});

  final ValueListenable<int?> range; // km
  final ValueListenable<double?> trip; // km

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: <Widget>[
        _caption('RANGE'),
        ValueListenableBuilder<int?>(
          valueListenable: range,
          builder: (_, int? km, _) =>
              _reading(km?.toString() ?? '–', 'km', size: 32),
        ),
        _divider(),
        _caption('TRIP'),
        ValueListenableBuilder<double?>(
          valueListenable: trip,
          builder: (_, double? km, _) =>
              _reading(km?.toStringAsFixed(1) ?? '–', 'km', size: 32),
        ),
      ],
    );
  }
}

/// The time and the outside temperature, small, for the top centre.
class ClockBar extends StatefulWidget {
  const ClockBar({super.key, required this.temperature});

  final ValueListenable<int?> temperature; // °C

  @override
  State<ClockBar> createState() => _ClockBarState();
}

class _ClockBarState extends State<ClockBar> {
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: <Widget>[
        _reading(time, '', size: 32),
        _divider(),
        ValueListenableBuilder<int?>(
          valueListenable: widget.temperature,
          builder: (_, int? c, _) =>
              _reading(c?.toString() ?? '–', '°C', size: 32),
        ),
      ],
    );
  }
}
