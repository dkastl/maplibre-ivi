// The drive that begins at a stop and leaves at a planned time.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:test/test.dart';

const String _station = '東京駅丸の内北口';

void main() {
  final DriveRoute file = DriveRoute.fromGeoJson(
    File(
      '../example/assets/routes/imperial-palace-loop.geojson',
    ).readAsStringSync(),
  );
  final DriveRoute route = file.startingAt(_station);

  /// Metres between the vehicle and where a bus stands at [stop].
  double metresTo(VehicleState s, String stop) {
    final RouteStop r = file.stops.firstWhere((RouteStop r) => r.name == stop);
    final (double x, double y) = file.line.pointAt(r.along);
    final (double sx, double sy) = file.line.toXY(s.latitude, s.longitude);
    return math.sqrt(math.pow(sx - x, 2) + math.pow(sy - y, 2));
  }

  test('the loop turned to begin at a stop', () {
    expect(route.loop, isTrue);
    expect(route.line.length, closeTo(file.line.length, 0.5));
    final RouteStop first = route.stops.firstWhere(
      (RouteStop s) => s.name == _station,
    );
    expect(route.line.forward(0, first.along + 1), lessThan(2));
    // The other stops, in the same order from there.
    final List<String> names = <String>[
      for (final RouteStop s in route.stops)
        if (s.name != _station) s.name,
    ];
    expect(names, <String>['丸の内マイプラザ', '日比谷', '警視庁前', '三宅坂', '毎日新聞']);
    expect(route.line.findTurns(), hasLength(file.line.findTurns().length));
    // Also by its English name; an unknown one says which there are.
    expect(
      file.startingAt('Hibiya').line.xy.length,
      greaterThan(file.stops.length),
    );
    expect(
      () => file.startingAt('Shibuya'),
      throwsA(
        isA<ArgumentError>().having(
          (ArgumentError e) => '${e.message}',
          'message',
          contains('日比谷'),
        ),
      ),
    );
  });

  test('tunnels turn with the loop', () {
    final DriveRoute r = DriveRoute(
      file.points,
      stops: <StopPoint>[
        for (final RouteStop s in file.stops)
          StopPoint(s.name, s.latitude, s.longitude),
      ],
      tunnels: <(double, double)>[(2000, 2300)],
    );
    final double at = r.stops.firstWhere((s) => s.name == '日比谷').along;
    final (double from, double to) = r.startingAt('日比谷').tunnels.single;
    expect(from, closeTo(2000 - at, 0.5));
    expect(to, closeTo(2300 - at, 0.5));
    // One across the new start, in two parts; one that ends there, whole.
    DriveRoute with1(double from, double to) => DriveRoute(
      file.points,
      stops: <StopPoint>[StopPoint('日比谷', 35.6758106, 139.7601799)],
      tunnels: <(double, double)>[(from, to)],
    ).startingAt('日比谷');
    final double length = file.line.length;
    final List<(double, double)> two = with1(at - 50, at + 80).tunnels;
    expect(two, hasLength(2));
    expect(two.first.$1, closeTo(length - 50, 0.5));
    expect(two.first.$2, closeTo(length, 0.5));
    expect(two.last.$1, 0);
    expect(two.last.$2, closeTo(80, 0.5));
    expect(with1(at - 50, at).tunnels.single.$1, closeTo(length - 50, 0.5));
  });

  test('a street driven twice: each stop stays on its pass', () {
    // Out along a street and back on it, stops on both sides.
    final DriveRoute there = DriveRoute(
      const <(double, double)>[(35, 139), (35.01, 139), (35, 139)],
      stops: const <StopPoint>[
        StopPoint('A', 35.004, 138.99995),
        StopPoint('B', 35.007, 138.99995),
      ],
      loop: true,
    );
    final DriveRoute turned = there.startingAt('B');
    for (final RouteStop s in there.stops) {
      final RouteStop t = turned.stops.firstWhere(
        (RouteStop r) => r.name == s.name,
      );
      final double from = there.stops.last.along;
      expect(t.along, closeTo((s.along - from) % there.line.length, 0.01));
      expect(t.offset, s.offset);
    }
  });

  test('waits with open doors, leaves on the clock, stops everywhere', () {
    DateTime now = DateTime(2026, 12, 27, 11, 21, 10);
    withClock(Clock(() => now), () {
      final RouteDrive drive = DemoMode.shuttle.drive(
        route,
        everyStop: true,
        startsAtStop: true,
        departEvery: const Duration(minutes: 30),
      );
      VehicleState step() {
        now = now.add(const Duration(milliseconds: 100));
        return drive.advance(0.1);
      }

      VehicleState s = step();
      expect(metresTo(s, _station), lessThan(1));
      final Set<String> opened = <String>{};
      DateTime? left, back;
      double top = 0;
      while (back == null && now.hour < 13) {
        final VehicleState last = s;
        s = step();
        if (left == null && s.speed > 0) left = now;
        if (left == null) continue;
        // Without the very last step to standstill, as in the lap test.
        if (s.speed > 0) {
          top = math.max(top, (last.speed - s.speed) / 3.6 / 0.1);
        }
        if (!s.doorsOpen) continue;
        expect(s.speed, 0);
        for (final RouteStop r in file.stops) {
          if (metresTo(s, r.name) < 2) opened.add(r.name);
        }
        if (opened.contains(_station)) back = now;
      }
      expect(left!.difference(DateTime(2026, 12, 27, 11, 30)).inSeconds, 0);
      expect(opened, file.stops.map((RouteStop r) => r.name).toSet());
      expect(top, lessThan(1.7), reason: 'no hard braking into the stop');
      // Back before 12:00: the next departure.
      while (s.speed == 0 && now.hour < 13) {
        s = step();
      }
      expect(now.difference(DateTime(2026, 12, 27, 12)).inSeconds, 0);
    });
  });

  test('a city bus keeps to its timetable: 18 minutes, every 20', () {
    const List<int> plan = <int>[2, 4, 6, 9, 14];
    for (int seed = 1; seed <= 20; seed++) {
      DateTime now = DateTime(2026, 12, 27, 11, 59);
      withClock(Clock(() => now), () {
        final RouteDrive drive = RouteDrive(
          route,
          electric: true,
          everyStop: true,
          startsAtStop: true,
          departEvery: const Duration(minutes: 20),
          cruiseSpeed: 28,
          openRoadSpeed: 35,
          stopDwell: 25,
          stopTimes: <Duration>[for (final int m in plan) Duration(minutes: m)],
          seed: seed,
        );
        VehicleState step() {
          now = now.add(const Duration(milliseconds: 100));
          return drive.advance(0.1);
        }

        final DateTime noon = DateTime(2026, 12, 27, 12);
        // Two laps: the second is as punctual as the first.
        for (int lap = 0; lap < 2; lap++) {
          final DateTime start = noon.add(Duration(minutes: 20 * lap));
          double late() => now.difference(start).inMilliseconds / 60000;
          final List<double> left = <double>[];
          bool open = false;
          double? back;
          double top = 0;
          VehicleState s = step();
          while (back == null) {
            s = step();
            top = math.max(top, s.speed);
            if (s.doorsOpen && !open && left.isNotEmpty) {
              if (left.length == plan.length + 1) back = late();
            }
            // Pulls out: the first step after the doors closed.
            if (open && !s.doorsOpen) {
              left.add(late() + RouteDrive.doorsClosedBefore / 60);
            }
            open = s.doorsOpen;
          }
          expect(left.first, closeTo(0, 0.01), reason: 'seed $seed');
          for (int i = 0; i < plan.length; i++) {
            expect(
              left[i + 1],
              inInclusiveRange(plan[i] - 0.01, plan[i] + 1),
              reason: 'seed $seed lap $lap stop $i',
            );
          }
          expect(back, inInclusiveRange(16, 18.3), reason: 'seed $seed');
          expect(top, lessThan(45));
        }
      });
    }
  });

  test('car and back to bus while it waits for its time: the time holds', () {
    for (final double scale in <double>[1, 2]) {
      final RouteDrive drive = DemoMode.shuttle.drive(
        route,
        everyStop: true,
        startsAtStop: true,
        timeScale: scale,
        stopTimes: <Duration>[
          for (int m = 5; m <= 25; m += 5) Duration(minutes: m),
        ],
      );
      while (drive.advance(0.1).speed == 0) {}
      double t = 0.1;
      VehicleState step() {
        t += 0.1;
        return drive.advance(0.1);
      }

      while (!step().doorsOpen) {}
      DemoMode.onRoute.applyTo(drive);
      step();
      DemoMode.shuttle.applyTo(drive);
      while (step().speed == 0) {}
      expect(t, closeTo(5 * 60 * scale, 0.5), reason: 'time scale $scale');
    }
  });

  test('planned times must fit the stops', () {
    expect(
      () => DemoMode.shuttle.drive(
        route,
        startsAtStop: true,
        stopTimes: const <Duration>[Duration(minutes: 2)],
      ),
      throwsA(
        isA<ArgumentError>().having(
          (ArgumentError e) => '${e.message}',
          'message',
          contains('日比谷'),
        ),
      ),
    );
  });

  test('just before the departure: at least the usual time at a stop', () {
    withClock(Clock.fixed(DateTime(2026, 12, 27, 11, 29, 57)), () {
      final RouteDrive drive = DemoMode.shuttle.drive(
        route,
        startsAtStop: true,
        departEvery: const Duration(minutes: 30),
      );
      double t = 0;
      while (drive.advance(0.1).speed == 0) {
        t += 0.1;
      }
      expect(t, closeTo(drive.stopDwell, 0.3));
    });
  });

  test('a car does not wait for the bus\'s departure or stop anywhere', () {
    withClock(Clock.fixed(DateTime(2026, 12, 27, 11, 1)), () {
      double standing(RouteDrive drive) {
        double t = 0;
        while (drive.advance(0.1).speed == 0) {
          t += 0.1;
        }
        return t;
      }

      RouteDrive drive(DemoMode m) => m.drive(
        route,
        everyStop: true,
        startsAtStop: true,
        departEvery: const Duration(minutes: 30),
      );
      final RouteDrive car = drive(DemoMode.onRoute);
      expect(standing(car), closeTo(car.stopSeconds, 0.3));
      for (int i = 0; i < 10 * 60 * 12; i++) {
        expect(car.advance(0.1).doorsOpen, isFalse);
      }
      // Switched while the bus waits.
      final RouteDrive bus = drive(DemoMode.shuttle);
      bus.advance(5);
      DemoMode.onRoute.applyTo(bus);
      expect(standing(bus), lessThan(13));
      // And back to a bus, or a bus only then: the departure holds.
      for (final DemoMode first in <DemoMode>[
        DemoMode.shuttle,
        DemoMode.onRoute,
      ]) {
        final RouteDrive d = drive(first)..advance(1);
        DemoMode.onRoute.applyTo(d);
        d.advance(1);
        DemoMode.shuttle.applyTo(d);
        expect(standing(d), closeTo(29 * 60, 1), reason: first.label);
      }
    });
  });
}
