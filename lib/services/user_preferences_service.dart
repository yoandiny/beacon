import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/emergency_contact.dart';
import '../models/sim_card.dart';

class UserPreferencesService {
  static SharedPreferences? _prefsInstance;

  Future<SharedPreferences> get _prefs async {
    _prefsInstance ??= await SharedPreferences.getInstance();
    return _prefsInstance!;
  }

  static const _selectedSimKey = 'selected_sim';
  static const _fallbackEnabledKey = 'fallback_enabled';
  static const _sosDeliveryModeKey = 'sos_delivery_mode';
  static const _emergencyContactsKey = 'emergency_contacts';
  static const _simCardsKey = 'sim_cards';
  static const _countdownVibrationKey = 'countdown_vibration';
  static const _countdownSecondsKey = 'countdown_seconds';
  static const _trackingUuidKey = 'tracking_uuid';
  static const _trackingUrlKey = 'tracking_url';
  static const _deviceIdKey = 'generated_device_id';
  static const _backgroundEnabledKey = 'background_enabled';
  static const _powerButtonSosKey = 'power_button_sos';

  /// Durée minimale et par défaut du compte à rebours SOS (secondes).
  static const int minCountdownSeconds = 5;
  static const int defaultCountdownSeconds = 5;
  static const int maxCountdownSeconds = 30;

  /// Identifiant unique local, persisté une fois pour toutes dans
  /// SharedPreferences. Utilisé si l'ANDROID_ID natif est indisponible.
  Future<String> getOrGenerateDeviceId() async {
    final preferences = await _prefs;
    final existing = preferences.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    final id = _generateUuidV4();
    await preferences.setString(_deviceIdKey, id);
    return id;
  }

  /// UUID v4 (RFC 4122) généré localement, sans dépendance externe.
  static String _generateUuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    // Version 4
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    // Variant RFC 4122
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    String hex(int byte) => byte.toRadixString(16).padLeft(2, '0');
    final b = bytes.map(hex).join();
    return '${b.substring(0, 8)}-${b.substring(8, 12)}-'
        '${b.substring(12, 16)}-${b.substring(16, 20)}-${b.substring(20)}';
  }

  Future<String?> getSelectedSimId() async {
    final preferences = await _prefs;
    return preferences.getString(_selectedSimKey);
  }

  Future<void> saveSelectedSimId(String? id) async {
    final preferences = await _prefs;
    if (id == null) {
      await preferences.remove(_selectedSimKey);
    } else {
      await preferences.setString(_selectedSimKey, id);
    }
  }

  Future<List<SimCard>> getSimCards() async {
    final preferences = await _prefs;
    final raw = preferences.getString(_simCardsKey);
    if (raw == null || raw.isEmpty) {
      return [];
    }
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((item) => SimCard.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveSimCards(List<SimCard> simCards) async {
    final preferences = await _prefs;
    final encoded =
        jsonEncode(simCards.map((sim) => sim.toJson()).toList());
    await preferences.setString(_simCardsKey, encoded);
  }

  Future<SimCard?> getSelectedSimCard() async {
    final id = await getSelectedSimId();
    if (id == null) {
      return null;
    }
    final simCards = await getSimCards();
    for (final sim in simCards) {
      if (sim.id == id) {
        return sim;
      }
    }
    return null;
  }

  Future<bool> getFallbackEnabled() async {
    final preferences = await _prefs;
    return preferences.getBool(_fallbackEnabledKey) ?? true;
  }

  Future<void> saveFallbackEnabled(bool enabled) async {
    final preferences = await _prefs;
    await preferences.setBool(_fallbackEnabledKey, enabled);
  }

  Future<String> getSosDeliveryMode() async {
    final preferences = await _prefs;
    return preferences.getString(_sosDeliveryModeKey) ?? 'smsGps';
  }

  Future<void> saveSosDeliveryMode(String mode) async {
    final preferences = await _prefs;
    await preferences.setString(_sosDeliveryModeKey, mode);
  }

  Future<bool> getCountdownVibrationEnabled() async {
    final preferences = await _prefs;
    return preferences.getBool(_countdownVibrationKey) ?? true;
  }

  Future<void> saveCountdownVibrationEnabled(bool enabled) async {
    final preferences = await _prefs;
    await preferences.setBool(_countdownVibrationKey, enabled);
  }

  /// Durée du compte à rebours SOS (secondes), bornée entre
  /// [minCountdownSeconds] et [maxCountdownSeconds].
  Future<int> getCountdownSeconds() async {
    final preferences = await _prefs;
    final value = preferences.getInt(_countdownSecondsKey);
    return _clampCountdown(value ?? defaultCountdownSeconds);
  }

  Future<void> saveCountdownSeconds(int seconds) async {
    final preferences = await _prefs;
    await preferences.setInt(_countdownSecondsKey, _clampCountdown(seconds));
  }

  static int _clampCountdown(int seconds) {
    if (seconds < minCountdownSeconds) return minCountdownSeconds;
    if (seconds > maxCountdownSeconds) return maxCountdownSeconds;
    return seconds;
  }

  Future<String?> getTrackingUuid() async {
    final preferences = await _prefs;
    return preferences.getString(_trackingUuidKey);
  }

  Future<void> saveTrackingUuid(String uuid) async {
    final preferences = await _prefs;
    await preferences.setString(_trackingUuidKey, uuid);
  }

  Future<void> clearTrackingUuid() async {
    final preferences = await _prefs;
    await preferences.remove(_trackingUuidKey);
    await preferences.remove(_trackingUrlKey);
  }

  Future<String?> getTrackingUrl() async {
    final preferences = await _prefs;
    return preferences.getString(_trackingUrlKey);
  }

  Future<void> saveTrackingUrl(String url) async {
    final preferences = await _prefs;
    await preferences.setString(_trackingUrlKey, url);
  }

  Future<bool> getBackgroundEnabled() async {
    final preferences = await _prefs;
    return preferences.getBool(_backgroundEnabledKey) ?? false;
  }

  Future<void> saveBackgroundEnabled(bool value) async {
    final preferences = await _prefs;
    await preferences.setBool(_backgroundEnabledKey, value);
  }

  Future<bool> getPowerButtonSosEnabled() async {
    final preferences = await _prefs;
    return preferences.getBool(_powerButtonSosKey) ?? false;
  }

  Future<void> savePowerButtonSosEnabled(bool value) async {
    final preferences = await _prefs;
    await preferences.setBool(_powerButtonSosKey, value);
  }

  Future<List<EmergencyContact>> getEmergencyContacts() async {
    final preferences = await _prefs;
    final raw = preferences.getString(_emergencyContactsKey);
    if (raw == null || raw.isEmpty) {
      return [];
    }
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((item) =>
            EmergencyContact.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveEmergencyContacts(List<EmergencyContact> contacts) async {
    final preferences = await _prefs;
    final encoded =
        jsonEncode(contacts.map((contact) => contact.toJson()).toList());
    await preferences.setString(_emergencyContactsKey, encoded);
  }
}
