// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:io';

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:test/test.dart';

void main() {
  final DriveRoute route = DriveRoute.fromGeoJson(
    File(
      '../example/assets/routes/imperial-palace-loop.geojson',
    ).readAsStringSync(),
  );

  /// Drives [drive] for one lap: whether it stood with open doors, and
  /// its first state.
  (bool, VehicleState) lap(RouteDrive drive) {
    final VehicleState first = drive.advance(0.05);
    bool doors = false;
    for (int i = 0; i < 20 * 60 * 30; i++) {
      final VehicleState s = drive.advance(0.05);
      doors |= s.doorsOpen;
      if (s.traveledDistance! - first.traveledDistance! > 6.5) break;
    }
    return (doors, first);
  }

  test('names', () {
    expect(DemoMode.parse('drive'), DemoMode.freeDrive);
    expect(DemoMode.parse('route'), DemoMode.onRoute);
    expect(DemoMode.parse('shuttle'), DemoMode.shuttle);
    expect(DemoMode.parse('cluster'), DemoMode.shuttle, reason: 'old name');
    expect(DemoMode.parse('map'), isNull, reason: 'not a cluster mode');
    expect(DemoMode.parse('bus'), isNull);
  });

  test('a car passes the stops, the shuttle bus stops', () {
    for (final DemoMode m in <DemoMode>[DemoMode.freeDrive, DemoMode.onRoute]) {
      final (bool doors, VehicleState s) = lap(m.drive(route));
      expect(doors, isFalse, reason: '${m.label}: no doors open');
      expect(s.powertrain, Powertrain.combustion, reason: m.label);
    }
    final (bool doors, VehicleState s) = lap(
      DemoMode.shuttle.drive(route, hazardAtStops: true),
    );
    expect(doors, isTrue);
    expect(s.powertrain, Powertrain.electric);
  });

  test('a drive switches mode while driving', () {
    final RouteDrive drive = DemoMode.shuttle.drive(route);
    expect(drive.advance(0.05).powertrain, Powertrain.electric);
    DemoMode.onRoute.applyTo(drive);
    final (bool doors, VehicleState s) = lap(drive);
    expect(s.powertrain, Powertrain.combustion);
    expect(s.engineSpeed, greaterThan(0));
    expect(doors, isFalse, reason: 'a car passes the stops');
    DemoMode.shuttle.applyTo(drive);
    expect(drive.advance(0.05).powertrain, Powertrain.electric);
  });

  test('switching to the bus at speed never brakes harder than its limit', () {
    // Switch at many points of a lap, often right before a stop.
    for (int at = 200; at < 8000; at += 150) {
      final RouteDrive drive = DemoMode.onRoute.drive(route);
      double last = 0;
      for (int i = 0; i < at; i++) {
        last = drive.advance(0.05).speed;
      }
      DemoMode.shuttle.applyTo(drive);
      for (int i = 0; i < 1200; i++) {
        final double now = drive.advance(0.05).speed;
        final double brake = (last - now) / 3.6 / 0.05; // m/s²
        // The step to standstill may round off a little more.
        if (now > 0) {
          expect(
            brake,
            lessThanOrEqualTo(drive.maxBrake + 0.01),
            reason:
                'switched at step $at, ${last.toStringAsFixed(1)} -> '
                '${now.toStringAsFixed(1)} km/h',
          );
        } else {
          expect(
            last,
            lessThan(6),
            reason:
                'switched at step $at: '
                'stopped from ${last.toStringAsFixed(1)} km/h',
          );
        }
        last = now;
      }
    }
  });

  test('the vehicle can be changed', () {
    expect(
      DemoMode.shuttle.drive(route, electric: false).advance(0.05).powertrain,
      Powertrain.combustion,
    );
    expect(
      DemoMode.onRoute.drive(route, electric: true).advance(0.05).powertrain,
      Powertrain.electric,
    );
    // Hazard lights are for a bus at its stops.
    expect(
      DemoMode.onRoute.drive(route, hazardAtStops: true).hazardAtStops,
      isFalse,
    );
  });
}
