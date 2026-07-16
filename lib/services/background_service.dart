import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'sos_service.dart';
import 'tracking_service.dart';
import 'user_preferences_service.dart';

const _powerButtonChannel = EventChannel('power_button_plugin/events');
const _sosNotifId = 9001;
const _sosChannelId = 'beacon_sos_alert';

const _beaconNotifIcon = NotificationIcon(
  metaDataName: 'mg.yotech.beacon.NOTIFICATION_ICON',
  backgroundColor: Color(0xFFF41424),
);

const _cancelSosButton = NotificationButton(
  id: 'cancel_sos',
  text: 'ANNULER',
  textColor: Color(0xFFF41424),
);

const _notifSmallIcon = 'ic_stat_beacon';
const _notifLargeIcon = DrawableResourceAndroidBitmap('ic_notification_logo');

final FlutterLocalNotificationsPlugin _localNotif =
    FlutterLocalNotificationsPlugin();

@pragma('vm:entry-point')
void startBeaconTask() {
  FlutterForegroundTask.setTaskHandler(BeaconTaskHandler());
}

/// Handler exécuté dans l'isolate du service en arrière-plan.
class BeaconTaskHandler extends TaskHandler {
  StreamSubscription<dynamic>? _powerButtonSub;
  Timer? _sosTimer;
  int _countdown = 0;
  int _countdownTotal = UserPreferencesService.defaultCountdownSeconds;
  bool _sosInProgress = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    debugPrint('[BeaconBg] Service démarré (${starter.name})');

    await _localNotif.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_stat_beacon'),
      ),
    );

    debugPrint('[BeaconBg] Abonnement canal Volume…');
    _powerButtonSub = _powerButtonChannel.receiveBroadcastStream().listen(
      (event) async {
        debugPrint('[BeaconBg] Event volume reçu : $event');
        if (event != 'sos_trigger') return;

        final enabled =
            await UserPreferencesService().getPowerButtonSosEnabled();
        if (!enabled) {
          debugPrint('[BeaconBg] SOS Volume désactivé — event ignoré');
          return;
        }

        debugPrint('[BeaconBg] SOS déclenché via Volume Haut + Volume Bas');
        await _startSosCountdown();
      },
      onError: (Object e, StackTrace st) {
        debugPrint('[BeaconBg] Erreur canal Volume : $e\n$st');
      },
    );
  }

  void _sendToMain(Map<String, dynamic> data) {
    try {
      FlutterForegroundTask.sendDataToMain(data);
    } catch (e) {
      debugPrint('[BeaconBg] sendDataToMain échoué : $e');
    }
  }

  /// Lance un compte à rebours synchronisé avec l'UI + notif ANNULER.
  Future<void> _startSosCountdown() async {
    if (_sosInProgress || (_sosTimer != null && _sosTimer!.isActive)) {
      debugPrint('[BeaconBg] SOS déjà en cours — ignoré');
      return;
    }

    _countdownTotal = await UserPreferencesService().getCountdownSeconds();
    _sosInProgress = true;
    _countdown = _countdownTotal;
    _publishCountdown();

    _sosTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _countdown--;

      if (_countdown <= 0) {
        timer.cancel();
        _sosTimer = null;
        // Publier countdown=0 AVANT de dispatcher pour que l'UI ne reste
        // pas bloquée à 1 sur les appareils lents.
        _publishCountdown();
        Future.microtask(_dispatchSos);
      } else {
        _publishCountdown();
      }
    });
  }

  void _publishCountdown() {
    _sendToMain({
      'type': 'sos_countdown',
      'seconds': _countdown,
      'total': _countdownTotal,
    });
    _updateServiceSosNotification();
    _showHeadsUpNotification();
  }

  void _updateServiceSosNotification() {
    FlutterForegroundTask.updateService(
      notificationTitle: '🚨 SOS en cours…',
      notificationText:
          'Envoi dans $_countdown s. Appuyez sur ANNULER pour interrompre.',
      notificationIcon: _beaconNotifIcon,
      notificationButtons: const [_cancelSosButton],
    );
  }

  void _showHeadsUpNotification() {
    final androidDetails = AndroidNotificationDetails(
      _sosChannelId,
      'Alertes SOS',
      channelDescription: 'Notifications urgentes pour le déclenchement SOS.',
      importance: Importance.max,
      priority: Priority.max,
      fullScreenIntent: true,
      ongoing: true,
      autoCancel: false,
      color: const Color(0xFFF41424),
      icon: _notifSmallIcon,
      largeIcon: _notifLargeIcon,
      ticker: '🚨 SOS en cours',
      // Pas d'action ici : l'ANNULER fiable est sur la notif du foreground service.
      category: AndroidNotificationCategory.alarm,
    );

    _localNotif.show(
      _sosNotifId,
      '🚨 SOS en cours…',
      'Envoi dans $_countdown seconde${_countdown > 1 ? 's' : ''}. '
          'Utilisez ANNULER sur la notification Beacon.',
      NotificationDetails(android: androidDetails),
    );
  }

  Future<void> _dispatchSos() async {
    debugPrint('[BeaconBg] Compte à rebours terminé — envoi du SOS.');
    await _localNotif.cancel(_sosNotifId);
    _sendToMain({'type': 'sos_sending'});

    FlutterForegroundTask.updateService(
      notificationTitle: 'Beacon — envoi SOS…',
      notificationText: 'Envoi de l\'alerte en cours.',
      notificationIcon: _beaconNotifIcon,
      notificationButtons: const [],
    );

    final result = await SosService().sendSosSms();
    debugPrint('[BeaconBg] Résultat SOS : ${result.success} — ${result.message}');

    if (result.success && result.isTrackingActive) {
      TrackingService().startTracking();
    }

    _sosInProgress = false;
    _sendToMain({
      'type': 'sos_result',
      'success': result.success,
      'message': result.message,
      'tracking': result.isTrackingActive,
    });

    await _showSosResultNotification(
      success: result.success,
      message: result.message,
    );

    FlutterForegroundTask.updateService(
      notificationTitle: 'Beacon actif',
      notificationText: result.success
          ? 'SOS envoyé — surveillance active'
          : 'Échec SOS — surveillance active',
      notificationIcon: _beaconNotifIcon,
      notificationButtons: const [],
    );
  }

  void _cancelSos() {
    if (!_sosInProgress && (_sosTimer == null || !_sosTimer!.isActive)) {
      return;
    }

    debugPrint('[BeaconBg] SOS annulé');
    _sosTimer?.cancel();
    _sosTimer = null;
    _countdown = 0;
    _sosInProgress = false;
    _localNotif.cancel(_sosNotifId);

    FlutterForegroundTask.updateService(
      notificationTitle: 'Beacon actif',
      notificationText: 'Surveillance active — SOS annulé.',
      notificationIcon: _beaconNotifIcon,
      notificationButtons: const [],
    );

    _sendToMain({'type': 'sos_cancelled'});
  }

  Future<void> _showSosResultNotification({
    required bool success,
    required String message,
  }) async {
    final androidDetails = AndroidNotificationDetails(
      _sosChannelId,
      'Alertes SOS',
      channelDescription: 'Notifications urgentes pour le déclenchement SOS.',
      importance: Importance.high,
      priority: Priority.high,
      autoCancel: true,
      color: success ? const Color(0xFF14B86A) : const Color(0xFFF41424),
      icon: _notifSmallIcon,
      largeIcon: _notifLargeIcon,
    );
    await _localNotif.show(
      _sosNotifId + 1,
      success ? 'SOS envoyé' : 'Échec de l\'envoi SOS',
      message,
      NotificationDetails(android: androidDetails),
    );
  }

  @override
  void onNotificationButtonPressed(String id) {
    debugPrint('[BeaconBg] onNotificationButtonPressed: $id');
    if (id == 'cancel_sos') {
      _cancelSos();
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    if (_sosInProgress) return;

    final hm =
        '${timestamp.hour.toString().padLeft(2, '0')}:${timestamp.minute.toString().padLeft(2, '0')}';
    FlutterForegroundTask.updateService(
      notificationTitle: 'Beacon actif',
      notificationText: 'Surveillance active · $hm',
      notificationIcon: _beaconNotifIcon,
      notificationButtons: const [],
    );
  }

  @override
  Future<void> onDestroy(DateTime timestamp) async {
    debugPrint('[BeaconBg] Service arrêté');
    _sosTimer?.cancel();
    _powerButtonSub?.cancel();
    await _localNotif.cancel(_sosNotifId);
  }

  @override
  void onReceiveData(Object data) {
    debugPrint('[BeaconBg] Données reçues : $data');
    if (data == 'cancel_sos') {
      _cancelSos();
    }
  }
}

/// Utilitaire (main isolate) pour gérer le service de premier plan.
class BackgroundService {
  BackgroundService._();

  static bool _initialized = false;

  static void init() {
    if (_initialized) return;
    _initialized = true;

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'beacon_bg_channel',
        channelName: 'Beacon Surveillance',
        channelDescription:
            'Beacon maintient la surveillance de votre sécurité en arrière-plan.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(60000),
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: false,
      ),
    );
  }

  static Future<bool> start() async {
    init();

    final NotificationPermission notificationPermissionStatus =
        await FlutterForegroundTask.checkNotificationPermission();
    if (notificationPermissionStatus != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
      final after = await FlutterForegroundTask.checkNotificationPermission();
      if (after != NotificationPermission.granted) {
        debugPrint('[BackgroundService] Permission notification refusée');
        return false;
      }
    }

    try {
      ServiceRequestResult result;
      if (await FlutterForegroundTask.isRunningService) {
        result = await FlutterForegroundTask.restartService();
        if (result is ServiceRequestSuccess) {
          await FlutterForegroundTask.updateService(
            notificationTitle: 'Beacon actif',
            notificationText: 'Surveillance de votre sécurité en cours.',
            notificationIcon: _beaconNotifIcon,
          );
        }
      } else {
        result = await FlutterForegroundTask.startService(
          serviceId: 1001,
          notificationTitle: 'Beacon actif',
          notificationText: 'Surveillance de votre sécurité en cours.',
          notificationIcon: _beaconNotifIcon,
          callback: startBeaconTask,
        );
      }

      final ok = result is ServiceRequestSuccess;
      if (result is ServiceRequestFailure) {
        debugPrint('[BackgroundService] Démarrage : Échec (${result.error})');
      } else {
        debugPrint('[BackgroundService] Démarrage : OK');
      }
      return ok;
    } catch (e, st) {
      debugPrint('[BackgroundService] Démarrage : exception $e\n$st');
      return false;
    }
  }

  static Future<bool> stop() async {
    final result = await FlutterForegroundTask.stopService();
    final ok = result is ServiceRequestSuccess;
    debugPrint('[BackgroundService] Arrêt : ${ok ? 'OK' : 'Échec'}');
    return ok;
  }

  static Future<bool> get isRunning => FlutterForegroundTask.isRunningService;

  static Future<bool> get isBatteryUnrestricted =>
      FlutterForegroundTask.isIgnoringBatteryOptimizations;

  static Future<void> openBatteryOptimizationSettings() async {
    try {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (e) {
      debugPrint('[BackgroundService] requestIgnoreBatteryOptimization : $e');
    }

    if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      try {
        await FlutterForegroundTask.openIgnoreBatteryOptimizationSettings();
      } catch (e) {
        debugPrint(
          '[BackgroundService] openIgnoreBatteryOptimizationSettings : $e',
        );
      }
    }
  }

  /// Demande l'annulation du SOS en cours dans l'isolat background.
  static void cancelSosFromUi() {
    FlutterForegroundTask.sendDataToTask('cancel_sos');
  }
}
