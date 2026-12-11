// Vehicle signals through a KUKSA.val databroker (gRPC API kuksa.val.v2), as
// AGL images run it: the map reads them like any other in-vehicle app.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'generated/kuksa/val/v2/types.pb.dart';
import 'generated/kuksa/val/v2/val.pbgrpc.dart';
import 'demo_mode.dart';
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

/// An error without what changes on each retry (the local port in a
/// connection error), so a retry loop logs each kind of error once.
String _errorKind(Object e) => e is GrpcError ? '${e.codeName}' : '$e';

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
  // The overlay signals, subscribed apart: a databroker without the
  // overlay refuses them, and everything else must still come.
  StreamSubscription<SubscribeResponse>? _overlaySub;
  bool _overlayMissingLogged = false;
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
  // A latitude or longitude waiting for its other half.
  _Half? _pendingLat, _pendingLon;
  // When the last latitude and longitude arrived, in microseconds; null
  // before the first.
  int? _latArrived, _lonArrived;
  // Smoothed time between latitudes and between longitudes, microseconds.
  double _latPeriodUs = 100000, _lonPeriodUs = 100000;
  // Latitudes since the last longitude, and the other way round.
  int _latsAlone = 0, _lonsAlone = 0;
  Timer? _lone;
  final Stopwatch _clock = clock.stopwatch()..start(); // fakeable in tests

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
      _sub = responses.listen(
        _onResponse,
        onError: (Object e) => stderr.writeln('[kuksa] $e'),
      );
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
            final String text = _errorKind(e);
            if (text != _lastError) {
              _lastError = text;
              stderr.writeln('[kuksa] $e; retrying every 2 s');
            }
            _reconnect();
          },
          onDone: _reconnect,
          cancelOnError: true,
        );
    _overlaySub = client
        .subscribe(SubscribeRequest(signalPaths: <String>[VssPath.stopRequest]))
        .listen(
          _onResponse,
          onError: (Object e) {
            // Tried again with the next reconnect; until then no requests.
            // A databroker that is down is the main subscription's to log.
            if (e is GrpcError && e.code == StatusCode.unavailable) return;
            if (!_overlayMissingLogged) {
              _overlayMissingLogged = true;
              stderr.writeln(
                '[kuksa] no stop request signal (${_errorKind(e)}): does '
                'the databroker load the overlay vss/overlay.json?',
              );
            }
          },
          cancelOnError: true,
        );
  }

  void _reconnect() {
    if (_closed) return;
    _sub = null;
    unawaited(_overlaySub?.cancel());
    _overlaySub = null;
    unawaited(_ch?.shutdown());
    _ch = null;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 2), _connect);
  }

  void _onResponse(SubscribeResponse r) {
    VehicleState s = _state;
    final int arrived = _clock.elapsedMicroseconds;
    _Half? newLat, newLon;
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
          newLat = (value: d, stamp: _stamp(dp), arrived: arrived);
        case VssPath.longitude when d != null:
          newLon = (value: d, stamp: _stamp(dp), arrived: arrived);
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
        case VssPath.hazard when v.hasBool_12():
          s = s.copyWith(hazard: v.bool_12);
        case VssPath.doorFront when v.hasBool_12():
          s = s.copyWith(doorFrontOpen: v.bool_12);
        case VssPath.doorRear when v.hasBool_12():
          s = s.copyWith(doorRearOpen: v.bool_12);
        case VssPath.stopRequest when v.hasBool_12():
          s = s.copyWith(stopRequested: v.bool_12);
        case VssPath.traveledDistance when v.hasUint32():
          s = s.copyWith(traveledDistance: v.uint32 / 1000);
        case VssPath.range when v.hasUint32():
          s = s.copyWith(range: v.uint32 / 1000);
        case VssPath.airTemperature when d != null:
          s = s.copyWith(airTemperature: d);
        case VssPath.powertrainType when v.hasString():
          s = s.copyWith(powertrain: Powertrain.fromVss(v.string));
        case VssPath.motorPower when v.hasInt32():
          s = s.copyWith(motorPower: v.int32.toDouble());
        case VssPath.batteryCharge when d != null:
          s = s.copyWith(batteryCharge: d);
        case VssPath.fuelLevel when v.hasUint32():
          s = s.copyWith(fuelLevel: v.uint32.toDouble());
      }
    });
    // A feeder publishes the signals one by one, and messages can go
    // missing. Never report a new latitude with the old longitude (the car
    // would sit up to a metre beside the road): the position changes only
    // as a pair, then at once (KuksaPublisher sends the position last, so
    // the rest of the update is in by then). A pair is both in one message
    // (as in the first one after subscribing), or two halves close in time.
    // A lone half, whose other half was lost, is replaced by the next one.
    bool complete = false;
    final _Half? lat = newLat, lon = newLon;
    double period(double old, int? last) =>
        last != null && arrived - last < 2000000
        ? old * 0.8 + (arrived - last) * 0.2
        : old;
    if (lat != null) {
      _latPeriodUs = period(_latPeriodUs, _latArrived);
      _latArrived = arrived;
      _latsAlone++;
      _lonsAlone = 0;
    }
    if (lon != null) {
      _lonPeriodUs = period(_lonPeriodUs, _lonArrived);
      _lonArrived = arrived;
      _lonsAlone++;
      _latsAlone = 0;
    }
    if (lat != null && lon != null) {
      s = s.copyWith(latitude: lat.value, longitude: lon.value);
      _pendingLat = _pendingLon = null;
      complete = true;
    } else {
      if (lat != null) _pendingLat = lat;
      if (lon != null) _pendingLon = lon;
      final _Half? pLat = _pendingLat, pLon = _pendingLon;
      if (pLat != null && pLon != null) {
        if (_close(pLat, pLon)) {
          s = s.copyWith(latitude: pLat.value, longitude: pLon.value);
          _pendingLat = _pendingLon = null;
          complete = true;
        } else if (pLat.arrived < pLon.arrived) {
          _pendingLat = null; // its longitude was lost
        } else {
          _pendingLon = null;
        }
      }
      // A half still alone: see shortly whether it stays alone.
      if (_pendingLat != null || _pendingLon != null) {
        _lone ??= Timer(const Duration(milliseconds: 60), _onLone);
      }
    }
    _state = s;
    _lastError = null;
    // Report nothing until there is a position: (0, 0) is in the ocean.
    if (_state.latitude != 0 || _state.longitude != 0) _hasPosition = true;
    if (!_hasPosition) return;
    if (complete) {
      _emit?.cancel();
      _emit = null;
      if (!_controller.isClosed) _controller.add(_state);
      return;
    }
    // Other changes (speed while standing, the first part of an update):
    // report shortly, once the rest of the update has had time to arrive.
    // The state only ever holds complete positions.
    _emit ??= Timer(const Duration(milliseconds: 40), () {
      _emit = null;
      if (_controller.isClosed) return;
      _controller.add(_state);
    });
  }

  /// Whether two halves belong to one update: their timestamps, or without
  /// both timestamps their arrival times, closer than 40 % of the time
  /// between updates (and at most 50 ms). KUKSA Databroker stamps each value
  /// when it arrives, so a feeder over a slow link (more than about 40 ms
  /// per publish at 10 Hz) pairs nothing.
  bool _close(_Half a, _Half b) {
    // The shorter period: lost values only make one look longer.
    final double window = math.min(
      50000,
      0.4 * math.min(_latPeriodUs, _lonPeriodUs),
    );
    final int? sa = a.stamp, sb = b.stamp;
    final int gap = sa != null && sb != null
        ? (sa - sb).abs()
        : (a.arrived - b.arrived).abs();
    return gap < window;
  }

  /// A half has waited 60 ms without its other half. If at least three
  /// have come in a row and the other not for a second, the feeder sends
  /// only what changed (driving due north, only the latitude): the other
  /// stayed, so take this one alone. A single lone half (its partner lost,
  /// a slow feeder, the first after a pause) waits for the next pair.
  /// Never before a complete position is known.
  void _onLone() {
    _lone = null;
    final int now = _clock.elapsedMicroseconds;
    final _Half? pLat = _pendingLat, pLon = _pendingLon;
    // A newer half came since the timer started: give it its 60 ms too.
    final int youngest = math.max(pLat?.arrived ?? 0, pLon?.arrived ?? 0);
    if ((pLat != null || pLon != null) && now - youngest < 60000) {
      _lone = Timer(Duration(microseconds: 60000 - (now - youngest)), _onLone);
      return;
    }
    bool quiet(int? last) => last == null || now - last > 1000000;
    final bool known = _state.latitude != 0 || _state.longitude != 0;
    VehicleState s = _state;
    if (known && pLat != null && _latsAlone >= 3 && quiet(_lonArrived)) {
      s = s.copyWith(latitude: pLat.value);
      _pendingLat = null;
    } else if (known && pLon != null && _lonsAlone >= 3 && quiet(_latArrived)) {
      s = s.copyWith(longitude: pLon.value);
      _pendingLon = null;
    } else {
      return;
    }
    _state = s;
    _emit?.cancel();
    _emit = null;
    if (!_controller.isClosed) _controller.add(_state);
  }

  static int? _stamp(Datapoint dp) => dp.hasTimestamp()
      ? dp.timestamp.seconds.toInt() * 1000000 + dp.timestamp.nanos ~/ 1000
      : null;

  @override
  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    _emit?.cancel();
    _lone?.cancel();
    await _sub?.cancel();
    await _overlaySub?.cancel();
    await _ch?.shutdown();
    await _controller.close();
  }
}

/// Whether something writes the vehicle position into the databroker at
/// [address] right now: its latitude gets a new timestamp (or value) within
/// [window]. A source standing still counts too, since it keeps writing;
/// values left from an earlier run don't. Null if the databroker cannot be
/// reached.
Future<bool?> kuksaPositionIsWritten(
  String address, {
  Duration window = const Duration(milliseconds: 2500),
}) async {
  final ClientChannel ch = _channel(address);
  final VALClient client = VALClient(ch);
  final Stopwatch watch = Stopwatch()..start();
  try {
    Datapoint? first;
    while (true) {
      final Datapoint dp = (await client.getValue(
        GetValueRequest(signalId: SignalID(path: VssPath.latitude)),
        options: CallOptions(timeout: const Duration(seconds: 2)),
      )).dataPoint;
      if (first == null) {
        first = dp;
      } else if (dp.timestamp != first.timestamp || dp.value != first.value) {
        return true;
      }
      if (watch.elapsed >= window) return false;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  } on GrpcError catch (e) {
    // No databroker (or none answering): for the caller to say.
    return e.code == StatusCode.unavailable ||
            e.code == StatusCode.deadlineExceeded
        ? null
        : false;
  } finally {
    await ch.shutdown();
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
      if (!s.isElectric) (VssPath.engineSpeed, Value(float: s.engineSpeed)),
      (VssPath.gear, Value(int32: s.gear)),
      (VssPath.indicatorLeft, Value(bool_12: s.indicatorLeft)),
      (VssPath.indicatorRight, Value(bool_12: s.indicatorRight)),
      (VssPath.hazard, Value(bool_12: s.hazard)),
      (VssPath.doorFront, Value(bool_12: s.doorFrontOpen)),
      (VssPath.doorRear, Value(bool_12: s.doorRearOpen)),
      if (s.traveledDistance != null)
        (
          VssPath.traveledDistance,
          Value(uint32: (s.traveledDistance! * 1000).round()),
        ),
      if (s.range != null)
        (VssPath.range, Value(uint32: (s.range! * 1000).round())),
      if (s.airTemperature != null)
        (VssPath.airTemperature, Value(float: s.airTemperature)),
      if (s.motorPower != null)
        (
          VssPath.motorPower,
          Value(int32: s.motorPower!.round().clamp(-32768, 32767)),
        ),
      if (s.batteryCharge != null)
        (VssPath.batteryCharge, Value(float: s.batteryCharge)),
      if (s.fuelLevel != null)
        (VssPath.fuelLevel, Value(uint32: s.fuelLevel!.round().clamp(0, 100))),
    ];
    // One value after another: KUKSA Databroker 0.7.2 loses notifications
    // when values arrive at the same time (in a test, half of the
    // longitudes never reached the subscriber).
    Future<void> send(Iterable<(String, Value)> batch) async {
      for (final (String path, Value v) in batch) {
        await _client.publishValue(
          PublishValueRequest(
            signalId: SignalID(path: path),
            dataPoint: dp(v),
          ),
        );
      }
    }

    // The position last: a subscriber that reports once latitude and
    // longitude of an update are in then has the rest of it too.
    bool isPosition((String, Value) e) =>
        e.$1 == VssPath.latitude || e.$1 == VssPath.longitude;
    // The powertrain type, an attribute: sent when it changes (another
    // demo mode), and again after the databroker was away. A databroker
    // that refuses it still gets the drive.
    if (s.powertrain != null &&
        s.powertrain != _sentPowertrain &&
        !_powertrainRefused) {
      try {
        await send(<(String, Value)>[
          (VssPath.powertrainType, Value(string: s.powertrain!.vss)),
        ]);
        _sentPowertrain = s.powertrain;
      } on GrpcError catch (e) {
        if (e.code == StatusCode.unavailable) rethrow;
        _powertrainRefused = true;
        stderr.writeln(
          '[kuksa] the databroker refuses ${VssPath.powertrainType} '
          '(${e.codeName}); sending the drive without it',
        );
      }
    }
    // The stop request (overlay) only while the databroker has it, so a
    // databroker without the overlay still gets the drive.
    if (!_overlayMissing && s.stopRequested != _sentRequest) {
      try {
        await send(<(String, Value)>[
          (VssPath.stopRequest, Value(bool_12: s.stopRequested)),
        ]);
        _sentRequest = s.stopRequested;
      } on GrpcError catch (e) {
        if (e.code != StatusCode.notFound) rethrow;
        _overlayMissing = true;
        stderr.writeln(
          '[kuksa] the databroker has no stop request signal: load the '
          'overlay vss/overlay.json to show requests',
        );
      }
    }
    try {
      await send(values.where((e) => !isPosition(e)));
      await send(values.where(isPosition));
    } on GrpcError catch (e) {
      // The databroker may restart and lose these: send them again.
      if (e.code == StatusCode.unavailable) {
        _sentRequest = null;
        _sentPowertrain = null;
      }
      rethrow;
    }
  }

  Powertrain? _sentPowertrain;
  bool _powertrainRefused = false;

  bool _overlayMissing = false;
  bool? _sentRequest;

  /// Sets the route the vehicle follows ([VssPath.route]): GeoJSON text,
  /// or an empty string for none.
  Future<void> publishRoute(String geojson) =>
      _publishText(VssPath.route, geojson);

  /// Sets the demo mode the displays show ([VssPath.demoMode]).
  Future<void> publishDemoMode(DemoMode mode) =>
      _publishText(VssPath.demoMode, mode.id);

  Future<void> _publishText(String path, String text) async {
    final DateTime now = DateTime.now().toUtc();
    await _client.publishValue(
      PublishValueRequest(
        signalId: SignalID(path: path),
        dataPoint: Datapoint(
          timestamp: Timestamp(
            seconds: Int64(now.millisecondsSinceEpoch ~/ 1000),
            nanos: (now.microsecondsSinceEpoch % 1000000) * 1000,
          ),
          value: Value(string: text),
        ),
      ),
    );
  }

  Future<void> close() => _ch.shutdown();
}

/// The route another app sets over KUKSA ([VssPath.route]).
///
/// [routes] gives the GeoJSON text each time it changes: an empty string
/// when the route was cleared; see [KuksaTextSignal].
class KuksaRoute extends KuksaTextSignal {
  /// Throws [FormatException] for a malformed address.
  KuksaRoute(String address) : super(address, VssPath.route);

  /// Reads [responses] instead of a databroker, for tests.
  KuksaRoute.fromResponses(Stream<SubscribeResponse> responses)
    : super.fromResponses(responses, VssPath.route);

  Stream<String?> get routes => values;
}

/// The demo mode the app on the centre display sets over KUKSA
/// ([VssPath.demoMode]).
///
/// [modes] gives the mode each time it changes, and null while the
/// databroker has none (or an unknown one); see [KuksaTextSignal].
class KuksaDemoMode extends KuksaTextSignal {
  /// Throws [FormatException] for a malformed address.
  KuksaDemoMode(String address) : super(address, VssPath.demoMode);

  /// Reads [responses] instead of a databroker, for tests.
  KuksaDemoMode.fromResponses(Stream<SubscribeResponse> responses)
    : super.fromResponses(responses, VssPath.demoMode);

  Stream<DemoMode?> get modes =>
      values.map((String? id) => id == null ? null : DemoMode.parse(id));
}

/// A text signal another app sets over KUKSA, such as [VssPath.route],
/// resubscribing after errors.
///
/// [values] gives the text each time it changes, and null while the
/// databroker has no value for it (no app has set one yet, or the
/// databroker restarted and lost it). A databroker without the overlay
/// refuses the subscription: that is logged once and retried every 2 s,
/// and [values] stays silent. A broadcast stream without replay: listen
/// before the first value.
class KuksaTextSignal {
  /// Throws [FormatException] for a malformed address.
  KuksaTextSignal(String address, this.path)
    : _channelFactory = (() => _channel(address)),
      _responses = null {
    parseKuksaAddress(address);
  }

  /// Reads [responses] instead of a databroker, for tests.
  KuksaTextSignal.fromResponses(Stream<SubscribeResponse> responses, this.path)
    : _channelFactory = null,
      _responses = responses;

  /// The signal's VSS path.
  final String path;

  final ClientChannel Function()? _channelFactory;
  final Stream<SubscribeResponse>? _responses;
  final StreamController<String?> _controller =
      StreamController<String?>.broadcast();
  ClientChannel? _ch;
  StreamSubscription<SubscribeResponse>? _sub;
  Timer? _retry;
  bool _closed = false;
  bool _started = false;
  bool _seen = false; // a value (or its absence) was reported
  String? _last;
  String? _lastError;

  Stream<String?> get values {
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
      _sub = responses.listen(
        _onResponse,
        onError: (Object e) => stderr.writeln('[kuksa $path] $e'),
      );
      return;
    }
    _ch = _channelFactory!();
    _sub = VALClient(_ch!)
        .subscribe(SubscribeRequest(signalPaths: <String>[path]))
        .listen(
          _onResponse,
          onError: (Object e) {
            final String text = _errorKind(e);
            if (text != _lastError) {
              _lastError = text;
              stderr.writeln('[kuksa $path] $e; retrying every 2 s');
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
    _lastError = null; // connected: log the next failure again
    final Datapoint? dp = r.entries[path];
    if (dp == null) return;
    final String? text = dp.hasValue() && dp.value.hasString()
        ? dp.value.string
        : null;
    if (_seen && text == _last) return; // a resubscription repeats it
    _seen = true;
    _last = text;
    if (!_controller.isClosed) _controller.add(text);
  }

  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    await _sub?.cancel();
    await _ch?.shutdown();
    await _controller.close();
  }
}

/// A latitude or longitude: its value, its timestamp in microseconds since
/// the epoch (none if the datapoint had none) and when it arrived, in
/// microseconds of the reader's clock. Timestamps and arrival times are
/// never compared with each other.
typedef _Half = ({double value, int? stamp, int arrived});
