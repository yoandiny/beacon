
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/sim_card.dart';
import 'tracking_service.dart';
import 'user_preferences_service.dart';

class SosDispatchResult {
  const SosDispatchResult({
    required this.success,
    required this.message,
    this.isTrackingActive = false,
  });

  final bool success;
  final String message;
  final bool isTrackingActive;
}

class SosService {
  SosService({
    UserPreferencesService? preferencesService,
    TrackingService? trackingService,
  })  : _preferencesService = preferencesService ?? UserPreferencesService(),
        _trackingService = trackingService ?? TrackingService();

  final UserPreferencesService _preferencesService;
  final TrackingService _trackingService;
  static const MethodChannel _simChannel = MethodChannel('beacon/sim_info');

  /// Vérifie si la permission SMS est accordée via permission_handler.
  Future<bool> requestSmsPermission() async {
    if (await Permission.sms.isGranted) return true;
    if (await Permission.sms.isPermanentlyDenied) return false;
    final status = await Permission.sms.request();
    return status.isGranted;
  }

  Future<SosDispatchResult> sendSosSms() async {
    debugPrint('[SOS] ▶ sendSosSms démarré');

    // 1. Vérifier les contacts d'urgence.
    final contacts = await _preferencesService.getEmergencyContacts();
    debugPrint('[SOS] contacts trouvés : ${contacts.length}');
    if (contacts.isEmpty) {
      return const SosDispatchResult(
        success: false,
        message: "Ajoutez au moins un contact d'urgence avant un SOS.",
      );
    }

    // 2. Vérifier la SIM configurée.
    final selectedSim = await _preferencesService.getSelectedSimCard();
    debugPrint('[SOS] SIM sélectionnée : ${selectedSim?.displayName} (subId=${selectedSim?.subscriptionId})');
    if (selectedSim == null) {
      return const SosDispatchResult(
        success: false,
        message: "Configurez la SIM d'envoi avant de lancer un SOS.",
      );
    }

    // 3. Demander la permission SMS.
    final smsGranted = await requestSmsPermission();
    debugPrint('[SOS] Permission SMS accordée : $smsGranted');
    if (!smsGranted) {
      return const SosDispatchResult(
        success: false,
        message: "Permission d'envoi de SMS refusée.",
      );
    }

    // 4. Obtenir la position GPS.
    debugPrint('[SOS] Récupération de la position GPS…');
    final position = await _resolvePosition();
    debugPrint('[SOS] Position GPS : $position');
    if (position == null) {
      return const SosDispatchResult(
        success: false,
        message: 'Position GPS indisponible. Activez la localisation.',
      );
    }

    // 5. Déterminer la méthode d'envoi et résoudre l'UUID si nécessaire.
    final fallbackEnabled = await _preferencesService.getFallbackEnabled();
    final deliveryModeStr = await _preferencesService.getSosDeliveryMode();
    final isLiveTrackingSelected = deliveryModeStr == 'liveTracking';

    String? trackingUuid;

    // Si fallback est activé, on tente toujours le tracking en premier.
    // Sinon, on le tente uniquement si l'utilisateur l'a choisi.
    if (fallbackEnabled || isLiveTrackingSelected) {
      debugPrint('[SOS] Résolution du lien de tracking…');
      trackingUuid = await _trackingService.resolveTrackingUuid();
      debugPrint('[SOS] UUID de tracking : $trackingUuid');

      if (trackingUuid == null) {
        if (!fallbackEnabled) {
          // L'utilisateur a choisi Live Tracking mais refusé le fallback
          return const SosDispatchResult(
            success: false,
            message: 'Suivi en temps réel indisponible (API hors ligne) et fallback désactivé.',
          );
        } else {
          debugPrint('[SOS] Tracking échoué, fallback automatique vers SMS GPS.');
        }
      }
    } else {
      debugPrint('[SOS] Mode SMS GPS sélectionné (sans fallback).');
    }

    // 6. Construire le message et envoyer à chaque contact.
    final message = _buildMessage(
      position,
      selectedSim,
      trackingUuid != null ? await _trackingService.buildTrackingUrl(trackingUuid) : null,
    );
    debugPrint('[SOS] Message : $message');
    var sent = 0;
    final errors = <String>[];

    for (final contact in contacts) {
      var number = contact.phone.trim();
      if (number.isEmpty) {
        debugPrint('[SOS] Contact ignoré (numéro vide) : ${contact.name}');
        continue;
      }
      // Normaliser le numéro en format international Madagascar (+261XXXXXXXXX).
      number = _normalizeNumber(number);
      debugPrint('[SOS] Envoi vers $number (subId=${selectedSim.subscriptionId})…');
      try {
        await _simChannel.invokeMethod('sendSms', {
          'to': number,
          'message': message,
          'subscriptionId': selectedSim.subscriptionId,
        });
        sent++;
        debugPrint('[SOS] ✅ SMS remis au channel natif pour $number');
      } catch (e, st) {
        final err = '$number: $e';
        errors.add(err);
        debugPrint('[SOS] ❌ Erreur envoi vers $number : $e\n$st');
      }
    }

    debugPrint('[SOS] Résultat : $sent envoyé(s), erreurs : $errors');

    if (sent == 0) {
      final detail = errors.isNotEmpty ? '\n${errors.first}' : '';
      return SosDispatchResult(
        success: false,
        message: "Aucun SMS n'a pu être envoyé.$detail",
      );
    }

    return SosDispatchResult(
      success: true,
      message: 'SOS envoyé à $sent contact(s) via ${selectedSim.displayName}.',
      isTrackingActive: trackingUuid != null,
    );
  }

  Future<Position?> _resolvePosition() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    debugPrint('[SOS] GPS service activé : $serviceEnabled');
    if (!serviceEnabled) return null;

    var permission = await Geolocator.checkPermission();
    debugPrint('[SOS] Permission GPS : $permission');
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      debugPrint('[SOS] Permission GPS après demande : $permission');
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return null;
    }

    // Position la plus précise possible (GPS + capteurs), timeout 15s.
    try {
      debugPrint('[SOS] Tentative GPS précision maximale (timeout 15s)…');
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: _bestLocationSettings(
          timeLimit: const Duration(seconds: 15),
        ),
      );
      debugPrint('[SOS] Position précise obtenue : $pos (accuracy=${pos.accuracy}m)');
      return pos;
    } catch (e) {
      debugPrint('[SOS] GPS précision max échoué/timeout : $e. Tentative haute précision…');
    }

    // Fallback : haute précision avec timeout un peu plus court.
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
      debugPrint('[SOS] Position haute précision obtenue : $pos (accuracy=${pos.accuracy}m)');
      return pos;
    } catch (e) {
      debugPrint('[SOS] GPS haute précision échoué : $e. Tentative dernière position connue…');
    }

    // Dernier recours : dernière position connue (peut être ancienne mais utilisable).
    try {
      final last = await Geolocator.getLastKnownPosition();
      debugPrint('[SOS] Dernière position connue : $last');
      return last;
    } catch (e) {
      debugPrint('[SOS] Aucune position disponible : $e');
      return null;
    }
  }

  /// Réglages GPS pour la meilleure précision disponible sur la plateforme.
  static LocationSettings _bestLocationSettings({required Duration timeLimit}) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
        forceLocationManager: false,
        timeLimit: timeLimit,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.best,
        activityType: ActivityType.otherNavigation,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        timeLimit: timeLimit,
      );
    }
    return LocationSettings(
      accuracy: LocationAccuracy.best,
      timeLimit: timeLimit,
    );
  }

  /// Normalise un numéro Madagascar local (0XXXXXXXXX) → international (+261XXXXXXXXX).
  /// Les numéros déjà en +261 ou au bon format sont retournés tels quels.
  String _normalizeNumber(String number) {
    // Supprimer les espaces et tirets
    final clean = number.replaceAll(RegExp(r'[\s\-\(\)]'), '');
    // Déjà au format international
    if (clean.startsWith('+')) return clean;
    // Format 00261XXXXXXXX → +261XXXXXXXX
    if (clean.startsWith('00261')) return '+${clean.substring(2)}';
    // Format local 0XXXXXXXXX (Madagascar) → +261XXXXXXXXX
    if (clean.startsWith('0') && clean.length == 10) {
      return '+261${clean.substring(1)}';
    }
    // Retourner tel quel si format inconnu
    return clean;
  }

  String _buildMessage(Position position, SimCard sim, [String? trackingUrl]) {
    final lat = position.latitude.toStringAsFixed(6);
    final lng = position.longitude.toStringAsFixed(6);
    final mapsLink = 'https://maps.google.com/?q=$lat,$lng';

    if (trackingUrl != null) {
      return '🚨 SOS Beacon !\n'
          "J'ai besoin d'aide urgente.\n"
          '📍 Suivi en temps réel :\n'
          '$trackingUrl\n'
          '(Position actuelle : $mapsLink)';
    }

    return '🚨 SOS Beacon !\n'
        "J'ai besoin d'aide urgente. Ma position :\n"
        '$mapsLink\n'
        '(lat: $lat, lng: $lng)';
  }
}
