import 'dart:convert';
import 'dart:math' as math;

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
  static const _trackingUuidKey = 'tracking_uuid';
  static const _trackingUrlKey = 'tracking_url';
  static const _deviceIdKey = 'generated_device_id';
  static const _backgroundEnabledKey = 'background_enabled';
  static const _powerButtonSosKey = 'power_button_sos';

  Future<String> getOrGenerateDeviceId() async {
    final preferences = await _prefs;
    var id = preferences.getString(_deviceIdKey);
    if (id == null || id.isEmpty) {
      final rand = math.Random();
      id = 'device_${DateTime.now().millisecondsSinceEpoch}_${rand.nextInt(100000)}';
      await preferences.setString(_deviceIdKey, id);
    }
    return id;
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
