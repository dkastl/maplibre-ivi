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

  /// COMBUSTION, HYBRID or ELECTRIC (string attribute).
  static const String powertrainType = 'Vehicle.Powertrain.Type';
  static const String motorPower =
      'Vehicle.Powertrain.ElectricMotor.Power'; // kW, int16; < 0 regenerating
  static const String batteryCharge =
      'Vehicle.Powertrain.TractionBattery.StateOfCharge.Displayed'; // %
  static const String fuelLevel =
      'Vehicle.Powertrain.FuelSystem.RelativeLevel'; // %, uint8
  static const String airTemperature =
      'Vehicle.Exterior.AirTemperature'; // °C, float
  static const String indicatorLeft =
      'Vehicle.Body.Lights.DirectionIndicator.Left.IsSignaling'; // boolean
  static const String indicatorRight =
      'Vehicle.Body.Lights.DirectionIndicator.Right.IsSignaling';
  static const String hazard =
      'Vehicle.Body.Lights.Hazard.IsSignaling'; // boolean

  /// The passenger doors of a bus in left-hand traffic: on the left, which
  /// is the passenger side; front and middle door.
  static const String doorFront =
      'Vehicle.Cabin.Door.Row1.PassengerSide.IsOpen'; // boolean
  static const String doorRear = 'Vehicle.Cabin.Door.Row2.PassengerSide.IsOpen';

  /// A passenger has pressed the stop button (boolean): not in COVESA VSS,
  /// an overlay of this repository like [route]. Not in [all]: read on its
  /// own, so a databroker without the overlay still gives everything else.
  static const String stopRequest = 'Vehicle.Cabin.StopRequest.IsRequested';

  /// The route the vehicle follows, as GeoJSON text (string): not in COVESA
  /// VSS but an overlay of this repository, `vss/overlay.json`, which
  /// the databroker must load. Not in [all]: it is read on its own.
  static const String route =
      'Vehicle.Cabin.Infotainment.Navigation.Route.GeoJSON';

  /// The demo mode the displays show (string: drive, route, shuttle), set
  /// by the app on the centre display: an overlay as [route], not in [all].
  static const String demoMode = 'Vehicle.Cabin.Infotainment.Demo.Mode';

  static const List<String> all = <String>[
    speed,
    latitude,
    longitude,
    heading,
    engineSpeed,
    gear,
    indicatorLeft,
    indicatorRight,
    hazard,
    doorFront,
    doorRear,
    traveledDistance,
    range,
    airTemperature,
    powertrainType,
    motorPower,
    batteryCharge,
    fuelLevel,
  ];
}

/// What drives the vehicle (VSS `Vehicle.Powertrain.Type`).
enum Powertrain {
  combustion('COMBUSTION'),
  hybrid('HYBRID'),
  electric('ELECTRIC');

  const Powertrain(this.vss);

  /// The value in VSS.
  final String vss;

  /// The powertrain for a VSS value, or null for an unknown one.
  static Powertrain? fromVss(String v) {
    for (final Powertrain p in values) {
      if (p.vss == v) return p;
    }
    return null;
  }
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
    this.hazard = false,
    this.doorFrontOpen = false,
    this.doorRearOpen = false,
    this.stopRequested = false,
    this.traveledDistance,
    this.range,
    this.airTemperature,
    this.powertrain,
    this.motorPower,
    this.batteryCharge,
    this.fuelLevel,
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

  /// The hazard lights are on: both sides blink together.
  final bool hazard;

  /// The passenger doors, front and middle.
  final bool doorFrontOpen;
  final bool doorRearOpen;
  bool get doorsOpen => doorFrontOpen || doorRearOpen;

  /// A passenger wants to get off at the next stop.
  final bool stopRequested;

  /// Odometer, km. Null when the source doesn't report it.
  final double? traveledDistance;

  /// Remaining range, km.
  final double? range;

  /// Outside temperature, °C.
  final double? airTemperature;

  /// What drives the vehicle; null when the source doesn't say.
  final Powertrain? powertrain;

  /// Electric motor power, kW: negative while it brakes and charges the
  /// battery (regeneration).
  final double? motorPower;

  /// Traction battery charge as the driver is shown it, %.
  final double? batteryCharge;

  /// Fuel in the tank, % of a full one.
  final double? fuelLevel;

  /// Electric: said so, or a battery charge reported without a type.
  bool get isElectric =>
      powertrain == Powertrain.electric ||
      (powertrain == null && batteryCharge != null);

  VehicleState copyWith({
    double? latitude,
    double? longitude,
    double? heading,
    double? speed,
    double? engineSpeed,
    int? gear,
    bool? indicatorLeft,
    bool? indicatorRight,
    bool? hazard,
    bool? doorFrontOpen,
    bool? doorRearOpen,
    bool? stopRequested,
    double? traveledDistance,
    double? range,
    double? airTemperature,
    Powertrain? powertrain,
    double? motorPower,
    double? batteryCharge,
    double? fuelLevel,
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
      hazard: hazard ?? this.hazard,
      doorFrontOpen: doorFrontOpen ?? this.doorFrontOpen,
      doorRearOpen: doorRearOpen ?? this.doorRearOpen,
      stopRequested: stopRequested ?? this.stopRequested,
      traveledDistance: traveledDistance ?? this.traveledDistance,
      range: range ?? this.range,
      airTemperature: airTemperature ?? this.airTemperature,
      powertrain: powertrain ?? this.powertrain,
      motorPower: motorPower ?? this.motorPower,
      batteryCharge: batteryCharge ?? this.batteryCharge,
      fuelLevel: fuelLevel ?? this.fuelLevel,
    );
  }

  @override
  String toString() =>
      'VehicleState(${latitude.toStringAsFixed(6)}, '
      '${longitude.toStringAsFixed(6)}, ${heading.toStringAsFixed(1)}°, '
      '${speed.toStringAsFixed(1)} km/h, '
      '${isElectric ? '${motorPower?.round()} kW, ${batteryCharge?.toStringAsFixed(1)} %' : '${engineSpeed.round()} rpm${fuelLevel == null ? '' : ', fuel ${fuelLevel!.round()} %'}'}, '
      'gear $gear${indicatorLeft ? ', ◀' : ''}${indicatorRight ? ', ▶' : ''}'
      '${hazard ? ', hazard' : ''}${doorsOpen ? ', doors open' : ''}'
      '${stopRequested ? ', stop requested' : ''})';
}

/// Where the vehicle state comes from: a simulation or a databroker.
abstract interface class VehicleSignals {
  /// Vehicle states as they change. Broadcast; listen as often as needed.
  Stream<VehicleState> get states;

  Future<void> close();
}
