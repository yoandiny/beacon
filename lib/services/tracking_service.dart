import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import 'user_preferences_service.dart';

class TrackingService {
  TrackingService({UserPreferencesService? preferencesService})
      : _preferencesService = preferencesService ?? UserPreferencesService();

  static const _simChannel = MethodChannel('beacon/sim_info');
  static const _baseUrl = 'https://beacon-api.yotech.mg';

  final UserPreferencesService _preferencesService;

  Timer? _pushTimer;
  http.Client? _httpClient;


  // --------------------------------------------------
  // Android ID
  // --------------------------------------------------

  /// Récupère l'identifiant stable de l'appareil (Settings.Secure.ANDROID_ID).
  /// Si indisponible, génère un ID local unique en fallback.
  Future<String> getAndroidId() async {
    try {
      final id = await _simChannel.invokeMethod<String>('getAndroidId');
      if (id != null && id.isNotEmpty) return id;
    } catch (e) {
      debugPrint('[Tracking] Erreur getAndroidId : $e');
    }
    // Fallback si l'ID natif est null (ex: émulateur)
    return await _preferencesService.getOrGenerateDeviceId();
  }

  // --------------------------------------------------
  // Enregistrement du device / récupération de l'UUID
  // --------------------------------------------------

  /// Retourne le tracking UUID persisté, ou en obtient un nouveau depuis le backend.
  /// Stratégie : réutiliser le même UUID (lien permanent par appareil).
  Future<String?> resolveTrackingUuid() async {
    // 1. UUID déjà en cache ?
    final cached = await _preferencesService.getTrackingUuid();
    if (cached != null && cached.isNotEmpty) {
      debugPrint('[Tracking] UUID en cache : $cached');
      return cached;
    }

    // 2. Récupérer l'android_id.
    final androidId = await getAndroidId();
    if (androidId.isEmpty) {
      debugPrint('[Tracking] android_id indisponible');
      return null;
    }

    // 3. Enregistrer le device sur le backend → obtenir l'UUID du TrackingLink.
    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/api/devices'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'androidId': androidId}),
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final uuid = body['uuid'] as String?;
        final url = body['trackingUrl'] as String?;
        if (uuid != null && uuid.isNotEmpty) {
          await _preferencesService.saveTrackingUuid(uuid);
          if (url != null && url.isNotEmpty) {
            await _preferencesService.saveTrackingUrl(url);
          }
          debugPrint('[Tracking] UUID obtenu et sauvegardé : $uuid');
          return uuid;
        }
        debugPrint('[Tracking] Réponse backend sans UUID : ${response.body}');
        return null;
      } else {
        debugPrint('[Tracking] Erreur backend ${response.statusCode} : ${response.body}');
        return null;
      }
    } catch (e) {
      debugPrint('[Tracking] Erreur réseau registerDevice : $e');
      return null;
    }
  }

  // --------------------------------------------------
  // Push périodique de position
  // --------------------------------------------------

  /// Démarre le push GPS toutes les [intervalSeconds] secondes.
  void startTracking({int intervalSeconds = 10}) {
    _pushTimer?.cancel();
    _httpClient?.close();
    _httpClient = http.Client();
    debugPrint('[Tracking] Démarrage du push GPS (intervalle : ${intervalSeconds}s)');
    _pushTimer = Timer.periodic(Duration(seconds: intervalSeconds), (_) {
      _pushCurrentPosition(sosActive: true);
    });
    // Premier push immédiat.
    _pushCurrentPosition(sosActive: true);
  }

  /// Arrête le push GPS.
  void stopTracking() {
    _pushTimer?.cancel();
    _pushTimer = null;
    debugPrint('[Tracking] Arrêt du push GPS');
    _pushCurrentPosition(sosActive: false).whenComplete(() {
      _httpClient?.close();
      _httpClient = null;
    });
  }

  Future<void> _pushCurrentPosition({required bool sosActive}) async {
    final uuid = await _preferencesService.getTrackingUuid();
    if (uuid == null) return;

    Position? position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
    } catch (_) {
      try {
        position = await Geolocator.getLastKnownPosition();
      } catch (e) {
        debugPrint("[Tracking] Impossible d'obtenir la position : $e");
        return;
      }
    }

    if (position == null) return;

    try {
      final postFn = _httpClient?.post ?? http.post;
      final response = await postFn(
        Uri.parse('$_baseUrl/api/track/$uuid/position'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracy': position.accuracy,
          'sosActive': sosActive,
        }),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200 || response.statusCode == 201) {
        debugPrint('[Tracking] Push position → OK');
      } else if (response.statusCode == 404) {
        debugPrint('[Tracking] Push position → 404 (Lien invalide/expiré)');
        await _preferencesService.clearTrackingUuid();
        stopTracking();
      } else {
        debugPrint('[Tracking] Push position → Erreur ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('[Tracking] Erreur réseau pushPosition : $e');
    }
  }

  // --------------------------------------------------
  // URL publique de tracking
  // --------------------------------------------------

  Future<String> buildTrackingUrl(String uuid) async {
    final cachedUrl = await _preferencesService.getTrackingUrl();
    if (cachedUrl != null && cachedUrl.isNotEmpty) {
      return cachedUrl;
    }
    // Fallback in case trackingUrl wasn't saved or using old backend
    return 'https://beacon.yotech.mg/$uuid';
  }
}
