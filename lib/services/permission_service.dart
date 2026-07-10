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
      smsGranted && locationGranted && phoneGranted;

  bool get smsGranted => sms.isGranted;
  bool get locationGranted => location.isGranted || location.isLimited;
  bool get phoneGranted => phone.isGranted;
}

/// Service centralisé pour gérer les permissions de l'application.
class PermissionService {
  /// Localisation précise (fine) en premier plan — suffisant pour le SOS.
  static const Permission locationPermission = Permission.locationWhenInUse;

  static const List<Permission> _requiredPermissions = [
    Permission.sms,
    locationPermission,
    Permission.phone,
  ];

  /// Retourne l'état actuel de toutes les permissions sans les demander.
  Future<BeaconPermissionsStatus> checkPermissions() async {
    final sms = await Permission.sms.status;
    final location = await locationPermission.status;
    final phone = await Permission.phone.status;
    return BeaconPermissionsStatus(sms: sms, location: location, phone: phone);
  }

  /// Demande toutes les permissions nécessaires au bon fonctionnement de l'app.
  /// Retourne le statut après la demande.
  Future<BeaconPermissionsStatus> requestAllPermissions() async {
    final results = await _requiredPermissions.request();
    return BeaconPermissionsStatus(
      sms: results[Permission.sms] ?? PermissionStatus.denied,
      location: results[locationPermission] ?? PermissionStatus.denied,
      phone: results[Permission.phone] ?? PermissionStatus.denied,
    );
  }

  /// Demande une permission individuelle.
  /// Si elle est refusée définitivement, ouvre les paramètres système.
  /// Retourne `true` si la permission est accordée après l'action.
  Future<bool> requestPermission(Permission permission) async {
    var status = await permission.status;
    if (status.isGranted || status.isLimited) return true;

    if (status.isPermanentlyDenied) {
      await openAppSettings();
      status = await permission.status;
      return status.isGranted || status.isLimited;
    }

    status = await permission.request();
    if (status.isGranted || status.isLimited) return true;

    // Après un refus définitif (ou dialogue impossible), ouvrir les réglages.
    if (status.isPermanentlyDenied) {
      await openAppSettings();
      status = await permission.status;
      return status.isGranted || status.isLimited;
    }

    return false;
  }

  /// Demande uniquement les permissions encore refusées.
  /// Ouvre les paramètres système si au moins une est refusée définitivement.
  Future<BeaconPermissionsStatus> requestMissingPermissions() async {
    final current = await checkPermissions();
    final toRequest = <Permission>[];

    if (!current.smsGranted && !current.sms.isPermanentlyDenied) {
      toRequest.add(Permission.sms);
    }
    if (!current.locationGranted && !current.location.isPermanentlyDenied) {
      toRequest.add(locationPermission);
    }
    if (!current.phoneGranted && !current.phone.isPermanentlyDenied) {
      toRequest.add(Permission.phone);
    }

    if (toRequest.isNotEmpty) {
      await toRequest.request();
    }

    final after = await checkPermissions();
    final needsSettings = (!after.smsGranted &&
            (after.sms.isPermanentlyDenied || current.sms.isPermanentlyDenied)) ||
        (!after.locationGranted &&
            (after.location.isPermanentlyDenied ||
                current.location.isPermanentlyDenied)) ||
        (!after.phoneGranted &&
            (after.phone.isPermanentlyDenied || current.phone.isPermanentlyDenied));

    if (needsSettings) {
      await openAppSettings();
      return checkPermissions();
    }

    return after;
  }

  /// Ouvre les paramètres de l'application pour que l'utilisateur puisse
  /// activer manuellement une permission refusée définitivement.
  Future<bool> openSettings() => openAppSettings();
}
