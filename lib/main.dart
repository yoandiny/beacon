import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'app.dart';
import 'services/background_service.dart';

// Point d'entrée principal de l'application.
@pragma('vm:entry-point')
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();

  // Initialiser les options du foreground service (une seule fois).
  BackgroundService.init();

  // Les permissions et le relancement du service se font après l'UI
  // (évite ServiceTimeoutException au démarrage).
  runApp(const BeaconApp());
}
