import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_ivi_example/map_views.dart';

void main() {
  test('every view keeps the vehicle on screen', () {
    for (final v in MapView.values) {
      expect(v.geometry.vehicleY, inInclusiveRange(0.45, 0.9), reason: v.name);
    }
  });

  test('immersive: the vehicle in the lower part, steeply tilted', () {
    final g = MapView.immersive.geometry;
    expect(g.vehicleY, greaterThan(0.6));
    expect(g.pitch, greaterThan(75));
  });

  test('overview: tilted about 45°, the vehicle below the middle', () {
    final g = MapView.overview.geometry;
    expect(g.pitch, closeTo(45, 1));
    expect(g.vehicleY, inExclusiveRange(0.5, MapView.immersive.geometry.vehicleY));
  });

  test('2D views: flat; heading up shows more road ahead', () {
    for (final v in [MapView.headingUp, MapView.northUp]) {
      expect(v.geometry.pitch, lessThan(0.1), reason: v.name);
    }
    expect(MapView.headingUp.geometry.vehicleY, closeTo(0.71, 0.01));
    // North up: ahead turns with every turn, so the vehicle stays centred.
    expect(MapView.northUp.geometry.vehicleY, closeTo(0.5, 1e-6));
    expect(MapView.northUp.fixedNorth, isTrue);
    expect(MapView.headingUp.fixedNorth, isFalse);
  });

  test('the switcher goes round all four views', () {
    var v = MapView.immersive;
    final seen = <MapView>[];
    for (var i = 0; i < 4; i++) {
      seen.add(v);
      v = v.next;
    }
    expect(seen, MapView.values);
    expect(v, MapView.immersive);
  });

  test('gliding between any two views never puts the eye above the look point', () {
    for (final a in MapView.values) {
      for (final b in MapView.values) {
        for (final t in [0.25, 0.5, 0.75]) {
          final g = a.geometry.lerp(b.geometry, t);
          expect(g.back + g.ahead, greaterThan(0.4), reason: '${a.name} → ${b.name} at $t');
        }
      }
    }
  });

  test('gliding: part of the way, then near enough to stop', () {
    final from = MapView.immersive.geometry;
    final to = MapView.northUp.geometry;
    final half = from.lerp(to, 0.5);
    expect(half.up, closeTo((from.up + to.up) / 2, 1e-9));
    expect(from.lerp(to, 1).near(to), isTrue);
    expect(half.near(to), isFalse);
    // A long glide (immersive to 2D) ends: within 0.5 % counts as there.
    expect(const ViewGeometry(back: 0.5, up: 697, ahead: 0).near(to), isTrue);
    expect(const ViewGeometry(back: 0.5, up: 690, ahead: 0).near(to), isFalse);
  });
}
