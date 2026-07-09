import 'package:permission_handler/permission_handler.dart';

/// Statut agrégé de toutes les permissions requises par Beacon.
class BeaconPermissionsStatus {
  const BeaconPermissionsStatus({
    required this.sms,
    required this.location,
    required this.phone,
  });

  final PermissionStatus sms;
  final PermissionStatus location;
  final PermissionStatus phone;

  bool get allGranted =>
      sms.isGranted && location.isGranted && phone.isGranted;

  bool get smsGranted => sms.isGranted;
  bool get locationGranted => location.isGranted;
  bool get phoneGranted => phone.isGranted;
}

/// Service centralisé pour gérer les permissions de l'application.
class PermissionService {
  static const List<Permission> _requiredPermissions = [
    Permission.sms,
    Permission.location,
    Permission.phone,
  ];

  /// Retourne l'état actuel de toutes les permissions sans les demander.
  Future<BeaconPermissionsStatus> checkPermissions() async {
    final sms = await Permission.sms.status;
    final location = await Permission.location.status;
    final phone = await Permission.phone.status;
    return BeaconPermissionsStatus(sms: sms, location: location, phone: phone);
  }

  /// Demande toutes les permissions nécessaires au bon fonctionnement de l'app.
  /// Retourne le statut après la demande.
  Future<BeaconPermissionsStatus> requestAllPermissions() async {
    final results = await _requiredPermissions.request();
    return BeaconPermissionsStatus(
      sms: results[Permission.sms] ?? PermissionStatus.denied,
      location: results[Permission.location] ?? PermissionStatus.denied,
      phone: results[Permission.phone] ?? PermissionStatus.denied,
    );
  }

  /// Demande uniquement les permissions encore refusées.
  Future<BeaconPermissionsStatus> requestMissingPermissions() async {
    final current = await checkPermissions();
    final toRequest = <Permission>[];

    if (!current.smsGranted) toRequest.add(Permission.sms);
    if (!current.locationGranted) toRequest.add(Permission.location);
    if (!current.phoneGranted) toRequest.add(Permission.phone);

    if (toRequest.isNotEmpty) {
      await toRequest.request();
    }

    return checkPermissions();
  }

  /// Ouvre les paramètres de l'application pour que l'utilisateur puisse
  /// activer manuellement une permission refusée définitivement.
  Future<bool> openSettings() => openAppSettings();
}
