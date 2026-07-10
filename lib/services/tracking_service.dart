import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import 'user_preferences_service.dart';

/// Client API Beacon — aligné sur `server.js`.
///
/// - `POST /api/devices` body `{ androidId, displayName? }`
///   → `{ uuid, trackingUrl }`
/// - `GET  /api/track/:uuid`
/// - `POST /api/track/:uuid/position` body `{ latitude, longitude, accuracy?, sosActive? }`
class TrackingService {
  TrackingService({UserPreferencesService? preferencesService})
      : _preferencesService = preferencesService ?? UserPreferencesService();

  static const _simChannel = MethodChannel('beacon/sim_info');
  static const _baseUrl = 'https://beacon-api.yotech.mg';

  final UserPreferencesService _preferencesService;

  Timer? _pushTimer;
  http.Client? _httpClient;

  // --------------------------------------------------
  // Identifiant appareil envoyé à POST /api/devices (champ androidId)
  // --------------------------------------------------

  /// 1. ANDROID_ID natif si disponible
  /// 2. sinon UUID v4 unique persisté dans SharedPreferences
  Future<String> getAndroidId() async {
    try {
      final id = await _simChannel.invokeMethod<String>('getAndroidId');
      if (id != null && id.trim().isNotEmpty) {
        final nativeId = id.trim();
        debugPrint('[Tracking] androidId natif : $nativeId');
        return nativeId;
      }
      debugPrint('[Tracking] ANDROID_ID natif vide — fallback local');
    } catch (e) {
      debugPrint('[Tracking] Erreur getAndroidId natif : $e — fallback local');
    }

    final localId = await _preferencesService.getOrGenerateDeviceId();
    debugPrint('[Tracking] androidId local persisté : $localId');
    return localId;
  }

  // --------------------------------------------------
  // Enregistrement device → TrackingLink.uuid
  // --------------------------------------------------

  /// Retourne l'UUID du lien de tracking.
  /// Réutilise le cache local, sinon `POST /api/devices` avec l'`androidId`.
  Future<String?> resolveTrackingUuid() async {
    final cached = await _preferencesService.getTrackingUuid();
    if (cached != null && cached.isNotEmpty) {
      debugPrint('[Tracking] UUID en cache : $cached');
      return cached;
    }

    final androidId = await getAndroidId();
    if (androidId.isEmpty) {
      debugPrint('[Tracking] androidId indisponible');
      return null;
    }

    debugPrint('[Tracking] POST /api/devices androidId=$androidId');

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/api/devices'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'androidId': androidId,
              'displayName': 'Beacon SOS',
            }),
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final body = jsonDecode(response.body);
        if (body is! Map<String, dynamic>) {
          debugPrint('[Tracking] Réponse devices invalide : ${response.body}');
          return null;
        }

        final uuid = body['uuid'] as String?;
        final trackingUrl = body['trackingUrl'] as String?;

        if (uuid == null || uuid.isEmpty) {
          debugPrint('[Tracking] Réponse sans uuid : ${response.body}');
          return null;
        }

        await _preferencesService.saveTrackingUuid(uuid);
        if (trackingUrl != null && trackingUrl.isNotEmpty) {
          await _preferencesService.saveTrackingUrl(trackingUrl);
        }

        debugPrint('[Tracking] Device enregistré → uuid=$uuid url=$trackingUrl');
        return uuid;
      }

      debugPrint(
        '[Tracking] Erreur POST /api/devices ${response.statusCode} : ${response.body}',
      );
      return null;
    } catch (e) {
      debugPrint('[Tracking] Erreur réseau POST /api/devices : $e');
      return null;
    }
  }

  // --------------------------------------------------
  // Push périodique — POST /api/track/:uuid/position
  // --------------------------------------------------

  void startTracking({int intervalSeconds = 10}) {
    _pushTimer?.cancel();
    _httpClient?.close();
    _httpClient = http.Client();
    debugPrint('[Tracking] Démarrage du push GPS (intervalle : ${intervalSeconds}s)');
    _pushTimer = Timer.periodic(Duration(seconds: intervalSeconds), (_) {
      _pushCurrentPosition(sosActive: true);
    });
    _pushCurrentPosition(sosActive: true);
  }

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
    if (uuid == null || uuid.isEmpty) {
      debugPrint('[Tracking] Pas d\'UUID — push ignoré');
      return;
    }

    Position? position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: _bestLocationSettings(
          timeLimit: const Duration(seconds: 10),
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

    final payload = <String, dynamic>{
      'latitude': position.latitude,
      'longitude': position.longitude,
      'accuracy': position.accuracy,
      'sosActive': sosActive,
    };

    try {
      final postFn = _httpClient?.post ?? http.post;
      final response = await postFn(
        Uri.parse('$_baseUrl/api/track/$uuid/position'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200 || response.statusCode == 201) {
        debugPrint('[Tracking] Push position → OK (uuid=$uuid)');
      } else if (response.statusCode == 404) {
        debugPrint('[Tracking] Push → 404 (lien invalide) — reset UUID');
        await _preferencesService.clearTrackingUuid();
        stopTracking();
      } else {
        debugPrint(
          '[Tracking] Push → ${response.statusCode} ${response.body}',
        );
      }
    } catch (e) {
      debugPrint('[Tracking] Erreur réseau pushPosition : $e');
    }
  }

  // --------------------------------------------------
  // URL publique
  // --------------------------------------------------

  Future<String> buildTrackingUrl(String uuid) async {
    final cachedUrl = await _preferencesService.getTrackingUrl();
    if (cachedUrl != null && cachedUrl.isNotEmpty) {
      return cachedUrl;
    }
    return 'https://beacon.yotech.mg/$uuid';
  }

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
}
