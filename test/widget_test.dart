// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:beacon/app.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Beacon SOS home renders', (WidgetTester tester) async {
    await tester.pumpWidget(const BeaconApp());

    expect(find.text('SOS'), findsOneWidget);
    expect(find.text('Send Emergency Alert'), findsOneWidget);
    expect(find.text('Location sharing active'), findsOneWidget);
    expect(find.text("Contacts d'urgence"), findsOneWidget);
    expect(find.text('Configurer la SIM'), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    expect(find.text('Alert will be sent to :'), findsNothing);
  });

  testWidgets('SIM settings page detects sims', (WidgetTester tester) async {
    await tester.pumpWidget(const BeaconApp());

    await tester.tap(find.text('Configurer la SIM'));
    await tester.pumpAndSettle();

    expect(find.text('Configuration SIM'), findsOneWidget);
    expect(find.text('Configuration des puces'), findsOneWidget);
    expect(find.text('Detection automatique'), findsOneWidget);

    await tester.tap(find.text('Detecter'));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();

    expect(find.text('SIM 1'), findsOneWidget);
    expect(find.text('SIM 2'), findsOneWidget);
    expect(find.text('Telma • +261 34 45 678 90'), findsWidgets);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('SIM utilisee pour les SMS'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('SIM configuree'), findsOneWidget);
    expect(find.text('SIM SMS active : Telma • +261 34 45 678 90'), findsOneWidget);
  });

  testWidgets('SIM can be added manually and deleted', (WidgetTester tester) async {
    await tester.pumpWidget(const BeaconApp());

    await tester.tap(find.text('Configurer la SIM'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ajouter une puce'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'SIM pro');
    await tester.enterText(find.byType(TextField).at(1), 'Airtel');
    await tester.enterText(find.byType(TextField).at(2), '+261 33 11 222 33');
    await tester.tap(find.text('Ajouter'));
    await tester.pumpAndSettle();

    expect(find.text('SIM pro'), findsOneWidget);
    expect(find.text('Airtel • +261 33 11 222 33'), findsWidgets);

    await tester.tap(find.byTooltip('Supprimer').first);
    await tester.pumpAndSettle();

    expect(find.text('SIM pro'), findsNothing);
  });

  testWidgets('General settings show SOS mode when fallback is disabled', (WidgetTester tester) async {
    await tester.pumpWidget(const BeaconApp());

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();

    expect(find.text('Parametres SOS'), findsOneWidget);
    expect(find.text('Autoriser le fallback automatique'), findsOneWidget);
    expect(find.text('Mode automatique actif'), findsOneWidget);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(find.text('Methode SOS par defaut'), findsOneWidget);
    expect(find.text('SMS avec position GPS'), findsOneWidget);
    expect(find.text('Lien Beacon de localisation en direct'), findsOneWidget);
  });

  testWidgets('Emergency directory opens from home action', (WidgetTester tester) async {
    await tester.pumpWidget(const BeaconApp());

    await tester.tap(find.text("Contacts d'urgence"));
    await tester.pumpAndSettle();

    expect(find.text("Repertoire d'urgence"), findsOneWidget);
    expect(find.text('Ajouter un contact'), findsOneWidget);
  });

  testWidgets('Emergency contact can be added', (WidgetTester tester) async {
    await tester.pumpWidget(const BeaconApp());

    await tester.tap(find.text("Contacts d'urgence"));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'Maman');
    await tester.enterText(find.byType(TextField).at(1), '+261 34 12 345 67');
    await tester.enterText(find.byType(TextField).at(2), 'Famille');
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer le contact'));
    await tester.pumpAndSettle();

    expect(find.text('Maman'), findsOneWidget);
    expect(find.text('Famille • +261 34 12 345 67'), findsOneWidget);
  });
}
