// The map without the internet: style, tiles, fonts and icons from a data
// folder on disk, built by demo/offline/build.sh (see docs/offline.md).
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:convert';
import 'dart:io';

/// The offline data folder, from MAPLIBRE_IVI_DATA; null: maps load online.
String? get offlineData {
  final String? dir = Platform.environment['MAPLIBRE_IVI_DATA'];
  return dir == null || dir.isEmpty ? null : dir;
}

/// The placeholder for the data folder in the folder's style.json.
const String dataPlaceholder = '{data}';

Future<String>? _resolved;

/// The style to use for [onlineUrl]: with a data folder, its style (every
/// style the demo uses becomes the offline one), else [onlineUrl] itself.
Future<String> baseStyle(String onlineUrl) {
  final String? dir = offlineData;
  if (dir == null) return Future<String>.value(onlineUrl);
  return _resolved ??= _resolve(dir).catchError((Object e) {
    _resolved = null; // try again next time
    throw e;
  });
}

/// Writes the folder's style with [dataPlaceholder] replaced by the
/// folder's file URL, so the folder can live anywhere.
Future<String> _resolve(String dir) async {
  final String text = await File('$dir/style.json').readAsString();
  final String folder = Uri.directory(Directory(dir).absolute.path).toString();
  final String resolved = resolveDataUrls(text, folder);
  final Directory tmp = await Directory.systemTemp.createTemp(
    'maplibre-ivi-offline-',
  );
  final File file = File('${tmp.path}/style.json');
  await file.writeAsString(resolved, flush: true);
  return Uri.file(file.path).toString();
}

/// [style] (JSON text) with every `{data}/` replaced by [folderUrl], a
/// `file:` URL ending in a slash. JSON-escaped, as the folder may hold
/// characters JSON quotes.
String resolveDataUrls(String style, String folderUrl) {
  final String escaped = jsonEncode(folderUrl);
  return style.replaceAll(
    '$dataPlaceholder/',
    escaped.substring(1, escaped.length - 1),
  );
}

/// A style with nothing but a grey background, for when the data folder's
/// style can't be read: the map stays offline and shows that it's empty.
Future<String> blankStyle() async {
  final Directory tmp = await Directory.systemTemp.createTemp(
    'maplibre-ivi-blank-',
  );
  final File file = File('${tmp.path}/style.json');
  await file.writeAsString(
    jsonEncode(<String, dynamic>{
      'version': 8,
      'sources': <String, dynamic>{},
      'layers': <dynamic>[
        <String, dynamic>{
          'id': 'background',
          'type': 'background',
          'paint': <String, dynamic>{'background-color': '#8a8f98'},
        },
      ],
    }),
    flush: true,
  );
  return Uri.file(file.path).toString();
}

/// Reads a style: from a file for `file:` URLs, else over HTTP with [http].
Future<String> readStyle(Uri url, HttpClient http) async {
  if (url.scheme == 'file') return File.fromUri(url).readAsString();
  final HttpClientResponse res = await (await http.getUrl(url)).close();
  if (res.statusCode != 200) throw HttpException('${res.statusCode}');
  return res.transform(utf8.decoder).join();
}
