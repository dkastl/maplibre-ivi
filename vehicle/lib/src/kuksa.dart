// Vehicle signals through a KUKSA.val databroker (gRPC API kuksa.val.v2), as
// AGL images run it: the map reads them like any other in-vehicle app.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';

import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'generated/kuksa/val/v2/types.pb.dart';
import 'generated/kuksa/val/v2/val.pbgrpc.dart';
import 'state.dart';

/// Parses "host:port"; the port defaults to 55555, the databroker's.
(String, int) parseKuksaAddress(String address) {
  final int colon = address.lastIndexOf(':');
  if (colon < 0) return (address, 55555);
  return (
    address.substring(0, colon),
    int.parse(address.substring(colon + 1)),
  );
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
  KuksaVehicleSignals(String address)
    : _channelFactory = (() => _channel(address));

  final ClientChannel Function() _channelFactory;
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

  @override
  Stream<VehicleState> get states {
    if (!_started) {
      _started = true;
      _connect();
    }
    return _controller.stream;
  }

  void _connect() {
    if (_closed) return;
    _ch = _channelFactory();
    final VALClient client = VALClient(_ch!);
    _sub = client
        .subscribe(SubscribeRequest(signalPaths: VssPath.all))
        .listen(
          _onResponse,
          onError: (Object e) => _reconnect(),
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
      }
    });
    _state = s;
    // Report nothing until there is a position: (0, 0) is in the ocean.
    if (_state.latitude != 0 || _state.longitude != 0) _hasPosition = true;
    if (_hasPosition && !_controller.isClosed) _controller.add(_state);
  }

  @override
  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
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
    ];
    await Future.wait(<Future<PublishValueResponse>>[
      for (final (String path, Value v) in values)
        _client.publishValue(
          PublishValueRequest(
            signalId: SignalID(path: path),
            dataPoint: dp(v),
          ),
        ),
    ]);
  }

  Future<void> close() => _ch.shutdown();
}
