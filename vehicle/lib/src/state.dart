// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

/// VSS paths of the signals the demos use (COVESA VSS 6.0).
abstract final class VssPath {
  static const String speed = 'Vehicle.Speed'; // km/h, float
  static const String latitude = 'Vehicle.CurrentLocation.Latitude'; // double
  static const String longitude = 'Vehicle.CurrentLocation.Longitude';
  static const String heading = 'Vehicle.CurrentLocation.Heading'; // degrees
  static const String engineSpeed =
      'Vehicle.Powertrain.CombustionEngine.Speed'; // rpm, float
  static const String gear =
      'Vehicle.Powertrain.Transmission.CurrentGear'; // int8
  static const String traveledDistance =
      'Vehicle.TraveledDistance'; // m, uint32
  static const String range = 'Vehicle.Powertrain.Range'; // m, uint32
  static const String airTemperature =
      'Vehicle.Exterior.AirTemperature'; // °C, float
  static const String indicatorLeft =
      'Vehicle.Body.Lights.DirectionIndicator.Left.IsSignaling'; // boolean
  static const String indicatorRight =
      'Vehicle.Body.Lights.DirectionIndicator.Right.IsSignaling';

  /// The route the vehicle follows, as GeoJSON text (string): not in COVESA
  /// VSS but an overlay of this repository, `vss/route-overlay.json`, which
  /// the databroker must load. Not in [all]: it is read on its own.
  static const String route =
      'Vehicle.Cabin.Infotainment.Navigation.Route.GeoJSON';

  static const List<String> all = <String>[
    speed,
    latitude,
    longitude,
    heading,
    engineSpeed,
    gear,
    indicatorLeft,
    indicatorRight,
    traveledDistance,
    range,
    airTemperature,
  ];
}

/// One snapshot of the vehicle, as the map and the cluster need it.
class VehicleState {
  const VehicleState({
    required this.latitude,
    required this.longitude,
    required this.heading,
    required this.speed,
    required this.engineSpeed,
    required this.gear,
    this.indicatorLeft = false,
    this.indicatorRight = false,
    this.traveledDistance,
    this.range,
    this.airTemperature,
  });

  final double latitude;
  final double longitude;

  /// Degrees clockwise from north, 0 to 360.
  final double heading;

  /// km/h.
  final double speed;

  /// rpm.
  final double engineSpeed;

  /// 0 when standing, else the gear in use.
  final int gear;

  /// The turn signal is on (blinking) on that side. The flashing itself is
  /// up to the display.
  final bool indicatorLeft;
  final bool indicatorRight;

  /// Odometer, km. Null when the source doesn't report it.
  final double? traveledDistance;

  /// Remaining range, km.
  final double? range;

  /// Outside temperature, °C.
  final double? airTemperature;

  VehicleState copyWith({
    double? latitude,
    double? longitude,
    double? heading,
    double? speed,
    double? engineSpeed,
    int? gear,
    bool? indicatorLeft,
    bool? indicatorRight,
    double? traveledDistance,
    double? range,
    double? airTemperature,
  }) {
    return VehicleState(
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      heading: heading ?? this.heading,
      speed: speed ?? this.speed,
      engineSpeed: engineSpeed ?? this.engineSpeed,
      gear: gear ?? this.gear,
      indicatorLeft: indicatorLeft ?? this.indicatorLeft,
      indicatorRight: indicatorRight ?? this.indicatorRight,
      traveledDistance: traveledDistance ?? this.traveledDistance,
      range: range ?? this.range,
      airTemperature: airTemperature ?? this.airTemperature,
    );
  }

  @override
  String toString() =>
      'VehicleState(${latitude.toStringAsFixed(6)}, '
      '${longitude.toStringAsFixed(6)}, ${heading.toStringAsFixed(1)}°, '
      '${speed.toStringAsFixed(1)} km/h, ${engineSpeed.round()} rpm, '
      'gear $gear${indicatorLeft ? ', ◀' : ''}${indicatorRight ? ', ▶' : ''})';
}

/// Where the vehicle state comes from: a simulation or a databroker.
abstract interface class VehicleSignals {
  /// Vehicle states as they change. Broadcast; listen as often as needed.
  Stream<VehicleState> get states;

  Future<void> close();
}
