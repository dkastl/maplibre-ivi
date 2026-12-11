// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';

import 'package:maplibre_ivi_vehicle/maplibre_ivi_vehicle.dart';
import 'package:maplibre_ivi_vehicle/src/generated/kuksa/val/v2/types.pb.dart';
import 'package:maplibre_ivi_vehicle/src/generated/kuksa/val/v2/val.pb.dart';
import 'package:test/test.dart';

SubscribeResponse _response(String? text) => SubscribeResponse(
  entries: <String, Datapoint>{
    VssPath.route: text == null
        ? Datapoint()
        : Datapoint(value: Value(string: text)),
  }.entries,
);

void main() {
  test('the route: none yet, set, repeated, changed, cleared', () async {
    final StreamController<SubscribeResponse> responses =
        StreamController<SubscribeResponse>();
    final KuksaRoute route = KuksaRoute.fromResponses(responses.stream);
    final List<String?> seen = <String?>[];
    final StreamSubscription<String?> sub = route.routes.listen(seen.add);

    responses
      ..add(_response(null)) // no app has set a route yet
      ..add(_response('{"a":1}'))
      ..add(_response('{"a":1}')) // the same again: no new route
      ..add(_response('{"b":2}'))
      ..add(_response('')) // cleared
      ..add(_response('{"b":2}'))
      ..add(_response(null)) // the databroker restarted and lost it
      ..add(SubscribeResponse()); // another signal's update: ignored
    await Future<void>.delayed(Duration.zero);

    expect(seen, <String?>[null, '{"a":1}', '{"b":2}', '', '{"b":2}', null]);
    await sub.cancel();
    await route.close();
    await responses.close();
  });

  test('a malformed address is refused', () {
    expect(() => KuksaRoute('host:99999'), throwsFormatException);
    expect(() => KuksaDemoMode('host:99999'), throwsFormatException);
  });

  test('the demo mode: none yet, set, changed, unknown', () async {
    SubscribeResponse mode(String? id) => SubscribeResponse(
      entries: <String, Datapoint>{
        VssPath.demoMode: id == null
            ? Datapoint()
            : Datapoint(value: Value(string: id)),
      }.entries,
    );
    final StreamController<SubscribeResponse> responses =
        StreamController<SubscribeResponse>();
    final KuksaDemoMode signal = KuksaDemoMode.fromResponses(responses.stream);
    final List<DemoMode?> seen = <DemoMode?>[];
    final StreamSubscription<DemoMode?> sub = signal.modes.listen(seen.add);

    responses
      ..add(mode(null))
      ..add(mode('route'))
      ..add(mode('route')) // repeated: nothing new
      ..add(mode('shuttle'))
      ..add(mode('bus')) // not a mode: as if none
      ..add(_response('{"a":1}')); // the route's update: ignored
    await Future<void>.delayed(Duration.zero);

    expect(seen, <DemoMode?>[null, DemoMode.onRoute, DemoMode.shuttle, null]);
    await sub.cancel();
    await signal.close();
    await responses.close();
  });
}
