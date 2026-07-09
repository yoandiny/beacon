import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'app.dart';
import 'services/background_service.dart';
import 'services/permission_service.dart';
import 'services/user_preferences_service.dart';

// Point d'entrée principal de l'application.
// Si le service en arrière-plan était actif avant la fermeture de l'app,
// on le relance automatiquement ici.
@pragma('vm:entry-point')
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();

  // Initialiser les options du foreground service (une seule fois).
  BackgroundService.init();

  // Relancer le service si l'utilisateur l'avait activé précédemment.
  final prefs = UserPreferencesService();
  final backgroundEnabled = await prefs.getBackgroundEnabled();
  if (backgroundEnabled) {
    await BackgroundService.start();
  }

  // Demande les permissions au démarrage pour éviter les MissingPluginException
  // au moment critique du SOS.
  await PermissionService().requestAllPermissions();

  runApp(const BeaconApp());
}
