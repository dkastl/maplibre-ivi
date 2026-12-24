// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  test('over 3D ground the photo keeps the elevation, not its shading', () {
    final Map<String, dynamic> style = _style();
    addHillshade(style, tiles: 'x://y');
    expect(addTerrain(style, wanted: true), isTrue);
    addAerialPhoto(style);
    expect(
      style['sources'] as Map<String, dynamic>,
      contains((style['terrain'] as Map<String, dynamic>)['source']),
    );
    expect(
      _layers(style).map((Map<String, dynamic> l) => l['type']),
      isNot(contains('hillshade')),
    );
  });

  test('by day the photo is as taken, else it gets the light of the theme', () {
    List<Map<String, dynamic>> themed(MapTheme theme) {
      final Map<String, dynamic> style = _style();
      addAerialPhoto(style, theme: theme);
      return _layers(style);
    }

    expect(themed(MapTheme.day)[3]['paint'], isEmpty);
    expect(themed(MapTheme.day)[4]['id'], 'road');
    for (final MapTheme theme in <MapTheme>[MapTheme.night, MapTheme.golden]) {
      final List<Map<String, dynamic>> layers = themed(theme);
      expect(layers[3]['id'], 'aerial-photo');
      expect(layers[4]['id'], 'aerial-photo-light');
      expect(layers[5]['id'], 'road');
    }
  });

  test('the photo is credited as GSI asks', () {
    // The address of the list, and the satellite images of zoom 9 to 13.
    expect(
      aerialPhotoAttribution,
      allOf(
        contains('https://maps.gsi.go.jp/development/ichiran.html'),
        contains('Landsat8画像'),
        contains('GEBCO'),
      ),
    );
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

  testWidgets('before the drive, the button says that it is for the drive', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: PhotoButton(photo: true, driving: false, onPressed: () {}),
        ),
      ),
    );
    expect(
      find.byTooltip('While driving: aerial photo; tap for the drawn map'),
      findsOneWidget,
    );
  });

  testWidgets('the credit fits between the gauges of the cluster', (
    WidgetTester tester,
  ) async {
    // The font of the app: the one of the tests has letters as wide as high.
    final FontLoader font = FontLoader('credit')
      ..addFont(rootBundle.load('assets/fonts/NotoSansJP-Regular-subset.otf'));
    await tester.runAsync(font.load);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: DefaultTextStyle(
          style: const TextStyle(fontFamily: 'credit'),
          child: Center(
            child: SizedBox(
              width: 960,
              child: MapCredit(
                mapAttribution(photo: true),
                photo: true,
                color: Colors.black,
              ),
            ),
          ),
        ),
      ),
    );
    // Below the follow button, 52 pixels up.
    expect(tester.getSize(find.byType(MapCredit)).height, lessThan(46));
  });
}
