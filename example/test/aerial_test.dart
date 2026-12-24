// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_ivi_example/aerial.dart';
import 'package:maplibre_ivi_example/elevation.dart';
import 'package:maplibre_ivi_example/map_views.dart';
import 'package:maplibre_ivi_example/plateau.dart';
import 'package:maplibre_ivi_example/themes.dart';

Map<String, dynamic> _style() => <String, dynamic>{
  'version': 8,
  'sources': <String, dynamic>{},
  'layers': <dynamic>[
    <String, dynamic>{'id': 'background', 'type': 'background'},
    <String, dynamic>{'id': 'wood', 'source-layer': 'landcover'},
    <String, dynamic>{'id': 'lake', 'source-layer': 'water'},
    <String, dynamic>{'id': 'road', 'source-layer': 'transportation'},
    <String, dynamic>{'id': 'building', 'source-layer': 'building'},
  ],
};

List<Map<String, dynamic>> _layers(Map<String, dynamic> style) =>
    (style['layers'] as List<dynamic>).cast<Map<String, dynamic>>();

void main() {
  test('the photo covers land and water, not roads and buildings', () {
    final Map<String, dynamic> style = _style();
    addHillshade(style, tiles: 'x://y');
    addAerialPhoto(style);
    expect(_layers(style).map((Map<String, dynamic> l) => l['id']), <String>[
      'background',
      'wood',
      'lake',
      'aerial-photo',
      'road',
      'building',
    ]);
  });

  test('by day the photo is as taken, at night it is darker', () {
    Map<String, dynamic> paint(MapTheme theme) {
      final Map<String, dynamic> style = _style();
      addAerialPhoto(style, theme: theme);
      return _layers(style)[3]['paint'] as Map<String, dynamic>;
    }

    expect(paint(MapTheme.day), isEmpty);
    expect(paint(MapTheme.night)['raster-brightness-max'], lessThan(0.5));
  });

  test('the photo is credited while it shows', () {
    expect(mapAttribution(photo: true), contains(aerialPhotoAttribution));
    expect(mapAttribution(), isNot(contains(aerialPhotoAttribution)));
  });

  testWidgets('the button shows what the map shows, and switches', (
    WidgetTester tester,
  ) async {
    bool photo = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) => PhotoButton(
            photo: photo,
            onPressed: () => setState(() => photo = !photo),
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.map), findsOneWidget);
    await tester.tap(find.byType(PhotoButton));
    await tester.pump();
    expect(find.byIcon(Icons.satellite_alt), findsOneWidget);
    expect(photo, isTrue);
  });
}
