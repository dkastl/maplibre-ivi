// Vehicle signals through a KUKSA.val databroker (gRPC API kuksa.val.v2), as
// AGL images run it: the map reads them like any other in-vehicle app.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'generated/kuksa/val/v2/types.pb.dart';
import 'generated/kuksa/val/v2/val.pbgrpc.dart';
import 'state.dart';

/// Parses "host:port"; the port defaults to 55555, the databroker's.
/// IPv6 addresses go in brackets: "[::1]:55555".
(String, int) parseKuksaAddress(String address) {
  String host = address;
  String? port;
  if (address.startsWith('[')) {
    final int end = address.indexOf(']');
    if (end < 0) throw FormatException('bad address', address);
    host = address.substring(1, end);
    final String rest = address.substring(end + 1);
    if (rest.startsWith(':')) port = rest.substring(1);
  } else if (':'.allMatches(address).length == 1) {
    final int colon = address.indexOf(':');
    host = address.substring(0, colon);
    port = address.substring(colon + 1);
  }
  final int p = port == null ? 55555 : int.parse(port);
  if (host.isEmpty || p <= 0 || p > 65535) {
    throw FormatException('bad address', address);
  }
  return (host, p);
}

ClientChannel _channel(String address) {
  final (String host, int port) = parseKuksaAddress(address);
  // The databroker in AGL images and in our container runs without TLS.
  return ClientChannel(
    host,
    port: port,
    options: const ChannelOptions(credentials: ChannelCredentials.insecure()),
  );
}

/// Reads the vehicle state from a databroker, resubscribing after errors.
class KuksaVehicleSignals implements VehicleSignals {
  /// Throws [FormatException] for a malformed address.
  KuksaVehicleSignals(String address)
    : _channelFactory = (() => _channel(address)),
      _responses = null {
    parseKuksaAddress(address);
  }

  /// Reads [responses] instead of a databroker: for tests, and to replay a
  /// recorded subscription.
  KuksaVehicleSignals.fromResponses(Stream<SubscribeResponse> responses)
    : _channelFactory = null,
      _responses = responses;

  final ClientChannel Function()? _channelFactory;
  final Stream<SubscribeResponse>? _responses;
  final StreamController<VehicleState> _controller =
      StreamController<VehicleState>.broadcast();
  ClientChannel? _ch;
  StreamSubscription<SubscribeResponse>? _sub;
  Timer? _retry;
  bool _closed = false;
  bool _started = false;

  VehicleState _state = const VehicleState(
    latitude: 0,
    longitude: 0,
    heading: 0,
    speed: 0,
    engineSpeed: 0,
    gear: 0,
  );
  bool _hasPosition = false;
  Timer? _emit;
  String? _lastError;
  // Timestamps of the last latitude and longitude, and of the last position
  // reported, in microseconds.
  int? _latStamp, _lonStamp, _sentStamp;
  // The last complete position: latitude and longitude of one update.
  double _latitude = 0, _longitude = 0;

  @override
  Stream<VehicleState> get states {
    if (!_started && !_closed) {
      _started = true;
      _connect();
    }
    return _controller.stream;
  }

  void _connect() {
    if (_closed) return;
    final Stream<SubscribeResponse>? responses = _responses;
    if (responses != null) {
      _sub = responses.listen(_onResponse);
      return;
    }
    _ch = _channelFactory!();
    final VALClient client = VALClient(_ch!);
    _sub = client
        .subscribe(SubscribeRequest(signalPaths: VssPath.all))
        .listen(
          _onResponse,
          onError: (Object e) {
            // Log the first error and each new one, not every retry.
            final String text = '$e';
            if (text != _lastError) {
              _lastError = text;
              stderr.writeln('[kuksa] $text; retrying every 2 s');
            }
            _reconnect();
          },
          onDone: _reconnect,
          cancelOnError: true,
        );
  }

  void _reconnect() {
    if (_closed) return;
    _sub = null;
    unawaited(_ch?.shutdown());
    _ch = null;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 2), _connect);
  }

  void _onResponse(SubscribeResponse r) {
    VehicleState s = _state;
    r.entries.forEach((String path, Datapoint dp) {
      if (!dp.hasValue()) return;
      final Value v = dp.value;
      final int? stamp = dp.hasTimestamp()
          ? dp.timestamp.seconds.toInt() * 1000000 + dp.timestamp.nanos ~/ 1000
          : null;
      if (path == VssPath.latitude) _latStamp = stamp;
      if (path == VssPath.longitude) _lonStamp = stamp;
      final double? d = v.hasDouble_18()
          ? v.double_18
          : v.hasFloat()
          ? v.float
          : null;
      switch (path) {
        case VssPath.latitude when d != null:
          s = s.copyWith(latitude: d);
        case VssPath.longitude when d != null:
          s = s.copyWith(longitude: d);
        case VssPath.heading when d != null:
          s = s.copyWith(heading: d);
        case VssPath.speed when d != null:
          s = s.copyWith(speed: d);
        case VssPath.engineSpeed when d != null:
          s = s.copyWith(engineSpeed: d);
        case VssPath.gear when v.hasInt32():
          s = s.copyWith(gear: v.int32);
        case VssPath.indicatorLeft when v.hasBool_12():
          s = s.copyWith(indicatorLeft: v.bool_12);
        case VssPath.indicatorRight when v.hasBool_12():
          s = s.copyWith(indicatorRight: v.bool_12);
        case VssPath.traveledDistance when v.hasUint32():
          s = s.copyWith(traveledDistance: v.uint32 / 1000);
        case VssPath.range when v.hasUint32():
          s = s.copyWith(range: v.uint32 / 1000);
        case VssPath.airTemperature when d != null:
          s = s.copyWith(airTemperature: d);
      }
    });
    _state = s;
    _lastError = null;
    // A position without timestamps counts as complete.
    final bool paired = _latStamp == _lonStamp;
    if (paired) {
      _latitude = _state.latitude;
      _longitude = _state.longitude;
    }
    // Report nothing until there is a position: (0, 0) is in the ocean.
    if (_latitude != 0 || _longitude != 0) _hasPosition = true;
    if (!_hasPosition) return;
    // A feeder publishes the signals one by one. Never report a new latitude
    // with the old longitude: report as soon as both carry the same new
    // timestamp, the feeder's mark of one update. KuksaPublisher sends the
    // position last, so the rest of that update is in by then.
    if (_latStamp != null && paired && _latStamp != _sentStamp) {
      _sentStamp = _latStamp;
      _emit?.cancel();
      _emit = null;
      if (!_controller.isClosed) _controller.add(_state);
      return;
    }
    // Other changes (speed while standing, the first part of an update):
    // report shortly, once the rest of the update has had time to arrive.
    // Always with the last complete position: if the timer fires between
    // the new latitude and the new longitude, the car would otherwise sit
    // up to a metre beside the road for one update.
    _emit ??= Timer(const Duration(milliseconds: 40), () {
      _emit = null;
      if (_controller.isClosed) return;
      _controller.add(
        _state.copyWith(latitude: _latitude, longitude: _longitude),
      );
    });
  }

  @override
  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    _emit?.cancel();
    await _sub?.cancel();
    await _ch?.shutdown();
    await _controller.close();
  }
}

/// Publishes vehicle states into a databroker, as a feeder or provider does.
class KuksaPublisher {
  KuksaPublisher(String address) : _ch = _channel(address) {
    _client = VALClient(_ch);
  }

  final ClientChannel _ch;
  late final VALClient _client;

  Future<void> publish(VehicleState s) async {
    final DateTime now = DateTime.now().toUtc();
    final Timestamp ts = Timestamp(
      seconds: Int64(now.millisecondsSinceEpoch ~/ 1000),
      nanos: (now.microsecondsSinceEpoch % 1000000) * 1000,
    );
    Datapoint dp(Value v) => Datapoint(timestamp: ts, value: v);
    final List<(String, Value)> values = <(String, Value)>[
      (VssPath.latitude, Value(double_18: s.latitude)),
      (VssPath.longitude, Value(double_18: s.longitude)),
      (VssPath.heading, Value(double_18: s.heading)),
      (VssPath.speed, Value(float: s.speed)),
      (VssPath.engineSpeed, Value(float: s.engineSpeed)),
      (VssPath.gear, Value(int32: s.gear)),
      (VssPath.indicatorLeft, Value(bool_12: s.indicatorLeft)),
      (VssPath.indicatorRight, Value(bool_12: s.indicatorRight)),
      if (s.traveledDistance != null)
        (
          VssPath.traveledDistance,
          Value(uint32: (s.traveledDistance! * 1000).round()),
        ),
      if (s.range != null)
        (VssPath.range, Value(uint32: (s.range! * 1000).round())),
      if (s.airTemperature != null)
        (VssPath.airTemperature, Value(float: s.airTemperature)),
    ];
    Future<void> send(Iterable<(String, Value)> batch) =>
        Future.wait(<Future<PublishValueResponse>>[
          for (final (String path, Value v) in batch)
            _client.publishValue(
              PublishValueRequest(
                signalId: SignalID(path: path),
                dataPoint: dp(v),
              ),
            ),
        ]);
    // The position last: a subscriber that reports once latitude and
    // longitude of an update are in then has the rest of it too.
    bool isPosition((String, Value) e) =>
        e.$1 == VssPath.latitude || e.$1 == VssPath.longitude;
    await send(values.where((e) => !isPosition(e)));
    await send(values.where(isPosition));
  }

  Future<void> close() => _ch.shutdown();
}
