// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_ivi_example/offline.dart';

void main() {
  test('{data}/ becomes the folder URL, in every URL of the style', () {
    const String style =
        '{"sources":{"o":{"url":"pmtiles://{data}/openmaptiles.pmtiles"}},'
        '"glyphs":"{data}/fonts/{fontstack}/{range}.pbf",'
        '"sprite":"{data}/sprites/ofm"}';
    expect(
      resolveDataUrls(style, 'file:///opt/maplibre-ivi-data/'),
      '{"sources":{"o":{"url":"pmtiles://file:///opt/maplibre-ivi-data/openmaptiles.pmtiles"}},'
      '"glyphs":"file:///opt/maplibre-ivi-data/fonts/{fontstack}/{range}.pbf",'
      '"sprite":"file:///opt/maplibre-ivi-data/sprites/ofm"}',
    );
  });

  test('a folder name with a quote stays valid JSON', () {
    expect(resolveDataUrls('"{data}/a"', 'file:///x"y/'), r'"file:///x\"y/a"');
  });
}
