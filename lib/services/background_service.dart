import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'sos_service.dart';
import 'user_preferences_service.dart';

const _powerButtonChannel = EventChannel('power_button_plugin/events');
const _sosNotifId = 9001;
const _sosChannelId = 'beacon_sos_alert';

final FlutterLocalNotificationsPlugin _localNotif =
    FlutterLocalNotificationsPlugin();

/// Callback exécuté dans l'isolat background quand l'utilisateur appuie
/// sur une action de notification (ex: bouton ANNULER du SOS).
@pragma('vm:entry-point')
void _onNotificationAction(NotificationResponse response) {
  if (response.actionId == 'cancel_sos') {
    debugPrint('[BeaconBg] Notification action: annulation SOS');
    // Annuler via les mécanismes du TaskHandler n'est pas possible ici (isolat différent).
    // On utilise FlutterForegroundTask.sendDataToTask pour déclencher l'annulation.
    FlutterForegroundTask.sendDataToTask('cancel_sos');
    _localNotif.cancel(_sosNotifId);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Point d'entrée du TaskHandler (doit être au niveau top-level).
// ─────────────────────────────────────────────────────────────────────────────
@pragma('vm:entry-point')
void startBeaconTask() {
  FlutterForegroundTask.setTaskHandler(BeaconTaskHandler());
}

// ─────────────────────────────────────────────────────────────────────────────
// Handler exécuté dans l'isolate du service en arrière-plan.
// ─────────────────────────────────────────────────────────────────────────────
class BeaconTaskHandler extends TaskHandler {
  StreamSubscription<dynamic>? _powerButtonSub;
  Timer? _sosTimer;
  int _countdown = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    debugPrint('[BeaconBg] Service démarré (${starter.name})');

    // Initialiser flutter_local_notifications dans l'isolat background.
    await _localNotif.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
      onDidReceiveNotificationResponse: _onNotificationAction,
      onDidReceiveBackgroundNotificationResponse: _onNotificationAction,
    );

    // S'abonner aux événements des boutons Volume via le plugin.
    final prefs = UserPreferencesService();
    final enabled = await prefs.getPowerButtonSosEnabled();
    if (enabled) {
      _powerButtonSub =
          _powerButtonChannel.receiveBroadcastStream().listen((event) {
        if (event == 'sos_trigger') {
          debugPrint('[BeaconBg] SOS déclenché via boutons Volume !');
          _startSosCountdown();
        }
      });
    }
  }

  /// Lance un compte à rebours de 5 secondes avant d'envoyer le SOS.
  void _startSosCountdown() {
    // Ne pas relancer si un timer est déjà en cours
    if (_sosTimer != null && _sosTimer!.isActive) return;

    _countdown = 5;
    _showSosHeadsUpNotification();

    _sosTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      _countdown--;

      if (_countdown <= 0) {
        timer.cancel();
        _sosTimer = null;
        debugPrint('[BeaconBg] Compte à rebours terminé — envoi du SOS.');
        // Masquer la notif SOS et envoyer le SMS
        await _localNotif.cancel(_sosNotifId);
        await SosService().sendSosSms();
        // Restaurer la notification du service
        FlutterForegroundTask.updateService(
          notificationTitle: 'Beacon actif',
          notificationText: 'Surveillance active',
          notificationButtons: [],
        );
      } else {
        _showSosHeadsUpNotification();
      }
    });
  }

  /// Affiche (ou met à jour) la notification heads-up haute priorité.
  void _showSosHeadsUpNotification() {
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
      icon: '@mipmap/ic_launcher',
      ticker: '🚨 SOS en cours',
      actions: [
        const AndroidNotificationAction(
          'cancel_sos',
          'ANNULER',
          cancelNotification: true,
          showsUserInterface: false,
        ),
      ],
    );

    _localNotif.show(
      _sosNotifId,
      '🚨 SOS en cours…',
      'Envoi dans $_countdown seconde${_countdown > 1 ? 's' : ''}. Appuyez sur ANNULER pour interrompre.',
      NotificationDetails(android: androidDetails),
    );
  }

  /// Appelé lorsque l'utilisateur appuie sur un bouton de la notification.
  @override
  void onNotificationButtonPressed(String id) {
    if (id == 'cancel_sos') {
      debugPrint('[BeaconBg] SOS annulé par l\'utilisateur.');
      _sosTimer?.cancel();
      _sosTimer = null;
      _countdown = 0;
      _localNotif.cancel(_sosNotifId);
      FlutterForegroundTask.updateService(
        notificationTitle: 'Beacon actif',
        notificationText: 'Surveillance active — SOS annulé.',
        notificationButtons: [],
      );
    }
  }

  /// Appelé périodiquement (intervalle configuré dans BackgroundService.init).
  @override
  void onRepeatEvent(DateTime timestamp) {
    // Ne pas écraser la notification si un SOS est en cours
    if (_sosTimer != null && _sosTimer!.isActive) return;

    final hm =
        '${timestamp.hour.toString().padLeft(2, '0')}:${timestamp.minute.toString().padLeft(2, '0')}';
    FlutterForegroundTask.updateService(
      notificationTitle: 'Beacon actif',
      notificationText: 'Surveillance active · $hm',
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
    // Annulation SOS déclenchée depuis le bouton de la notification locale.
    if (data == 'cancel_sos') {
      debugPrint('[BeaconBg] SOS annulé depuis la notification heads-up.');
      _sosTimer?.cancel();
      _sosTimer = null;
      _countdown = 0;
      _localNotif.cancel(_sosNotifId);
      FlutterForegroundTask.updateService(
        notificationTitle: 'Beacon actif',
        notificationText: 'Surveillance active — SOS annulé.',
        notificationButtons: [],
      );
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Classe utilitaire (main isolate) pour gérer le service de premier plan.
// ─────────────────────────────────────────────────────────────────────────────
class BackgroundService {
  BackgroundService._();

  static bool _initialized = false;

  /// Initialise les options du service. À appeler une fois au démarrage de l'app.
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
        eventAction: ForegroundTaskEventAction.repeat(60000), // ping toutes les 60s
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: false,
      ),
    );
  }

  /// Démarre le foreground service.
  static Future<bool> start() async {
    init();

    // Demander la permission de notification (nécessaire pour Android 13+)
    final NotificationPermission notificationPermissionStatus =
        await FlutterForegroundTask.checkNotificationPermission();
    if (notificationPermissionStatus != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }

    // Retiré : la demande d'optimisation batterie ouvre une activité système,
    // ce qui met l'application Flutter en arrière-plan. Sur Android 12+, 
    // démarrer un Foreground Service alors que l'app vient de passer en 
    // arrière-plan est interdit et provoque un ServiceTimeoutException.

    ServiceRequestResult result;
    if (await FlutterForegroundTask.isRunningService) {
      result = await FlutterForegroundTask.restartService();
    } else {
      result = await FlutterForegroundTask.startService(
        serviceId: 1001,
        notificationTitle: 'Beacon actif',
        notificationText: 'Surveillance de votre sécurité en cours.',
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
  }

  /// Arrête le foreground service.
  static Future<bool> stop() async {
    final result = await FlutterForegroundTask.stopService();
    final ok = result is ServiceRequestSuccess;
    debugPrint('[BackgroundService] Arrêt : ${ok ? 'OK' : 'Échec'}');
    return ok;
  }

  static Future<bool> get isRunning => FlutterForegroundTask.isRunningService;
}
