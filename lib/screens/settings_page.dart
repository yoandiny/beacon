import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

import '../services/background_service.dart';
import '../services/permission_service.dart';
import '../services/user_preferences_service.dart';
import '../widgets/app_card.dart';
import '../widgets/section_header.dart';

enum SosDeliveryMode { smsGps, liveTracking }

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with WidgetsBindingObserver {
  final _preferencesService = UserPreferencesService();
  final _permissionService = PermissionService();

  bool _fallbackEnabled = true;
  bool _vibrationEnabled = true;
  bool _backgroundEnabled = false;
  bool _powerButtonSosEnabled = false;
  SosDeliveryMode _deliveryMode = SosDeliveryMode.smsGps;

  // Permissions status
  BeaconPermissionsStatus? _permissions;
  bool _loadingPermissions = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPreferences();
    _refreshPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Recharge les permissions quand l'app revient au premier plan
  /// (ex. après que l'utilisateur ait activé une permission dans les settings).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissions();
    }
  }

  Future<void> _loadPreferences() async {
    final fallbackEnabled = await _preferencesService.getFallbackEnabled();
    final vibrationEnabled = await _preferencesService.getCountdownVibrationEnabled();
    final deliveryMode = await _preferencesService.getSosDeliveryMode();
    final backgroundEnabled = await _preferencesService.getBackgroundEnabled();
    final powerButtonSosEnabled = await _preferencesService.getPowerButtonSosEnabled();
    if (!mounted) return;
    setState(() {
      _fallbackEnabled = fallbackEnabled;
      _vibrationEnabled = vibrationEnabled;
      _backgroundEnabled = backgroundEnabled;
      _powerButtonSosEnabled = powerButtonSosEnabled;
      _deliveryMode = deliveryMode == SosDeliveryMode.liveTracking.name
          ? SosDeliveryMode.liveTracking
          : SosDeliveryMode.smsGps;
    });
  }

  Future<void> _refreshPermissions() async {
    if (!mounted) return;
    setState(() => _loadingPermissions = true);
    final status = await _permissionService.checkPermissions();
    if (!mounted) return;
    setState(() {
      _permissions = status;
      _loadingPermissions = false;
    });
  }

  Future<void> _requestPermission(ph.Permission permission) async {
    final status = await permission.status;
    if (status.isPermanentlyDenied) {
      // Ouvrir les paramètres système
      await ph.openAppSettings();
    } else {
      await permission.request();
    }
    await _refreshPermissions();
  }

  Future<void> _setFallback(bool value) async {
    setState(() => _fallbackEnabled = value);
    await _preferencesService.saveFallbackEnabled(value);
  }

  Future<void> _setVibration(bool value) async {
    setState(() => _vibrationEnabled = value);
    await _preferencesService.saveCountdownVibrationEnabled(value);
  }

  Future<void> _setDeliveryMode(SosDeliveryMode mode) async {
    setState(() => _deliveryMode = mode);
    await _preferencesService.saveSosDeliveryMode(mode.name);
  }

  Future<void> _setBackground(bool value) async {
    setState(() => _backgroundEnabled = value);
    await _preferencesService.saveBackgroundEnabled(value);
    if (value) {
      final started = await BackgroundService.start();
      if (!started && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Impossible de démarrer le service en arrière-plan.')),
        );
        setState(() => _backgroundEnabled = false);
        await _preferencesService.saveBackgroundEnabled(false);
      }
    } else {
      // Désactiver aussi le SOS Power si on éteint l'arrière-plan.
      if (_powerButtonSosEnabled) {
        setState(() => _powerButtonSosEnabled = false);
        await _preferencesService.savePowerButtonSosEnabled(false);
      }
      await BackgroundService.stop();
    }
  }

  Future<void> _setPowerButtonSos(bool value) async {
    setState(() => _powerButtonSosEnabled = value);
    await _preferencesService.savePowerButtonSosEnabled(value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Parametres'),
        backgroundColor: const Color(0xFFFFFBFA),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // ── Section Permissions ──────────────────────────────────────────
          const SectionHeader(
            title: 'Permissions requises',
            subtitle: "Ces permissions sont indispensables au bon fonctionnement de l'alerte SOS.",
          ),
          const SizedBox(height: 18),
          _buildPermissionsCard(),
          const SizedBox(height: 24),

          // ── Section SOS ──────────────────────────────────────────────────
          const SectionHeader(
            title: 'Parametres SOS',
            subtitle: "Configurez le comportement de l'alerte selon la disponibilite du reseau.",
          ),
          const SizedBox(height: 18),
          AppCard(
            child: Column(
              children: [
                SwitchListTile(
                  value: _fallbackEnabled,
                  onChanged: _setFallback,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Autoriser le fallback automatique'),
                  subtitle: const Text(
                    'Si internet est indisponible, Beacon bascule automatiquement vers le SMS GPS.',
                  ),
                ),
                const Divider(),
                SwitchListTile(
                  value: _vibrationEnabled,
                  onChanged: _setVibration,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Vibration lors du compte à rebours'),
                  subtitle: const Text(
                    'Fait vibrer le téléphone à chaque seconde pour confirmer que l\'alerte est imminente.',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (!_fallbackEnabled) ...[
            const SectionHeader(
              title: 'Methode SOS par defaut',
              subtitle:
                  "Choisissez comment l'alerte sera envoyee quand le fallback automatique est desactive.",
            ),
            const SizedBox(height: 18),
            _DeliveryModeTile(
              selected: _deliveryMode == SosDeliveryMode.smsGps,
              icon: Icons.sms_outlined,
              title: 'SMS avec position GPS',
              subtitle: "Envoie votre position GPS par SMS aux contacts d'urgence.",
              onTap: () => _setDeliveryMode(SosDeliveryMode.smsGps),
            ),
            _DeliveryModeTile(
              selected: _deliveryMode == SosDeliveryMode.liveTracking,
              icon: Icons.public_outlined,
              title: 'Lien Beacon de localisation en direct',
              subtitle:
                  "Envoie aux contacts un lien vers le site Beacon pour suivre la localisation en direct.",
              onTap: () => _setDeliveryMode(SosDeliveryMode.liveTracking),
            ),
          ] else
            AppCard(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.sync_alt_outlined, color: Color(0xFFF41424)),
                title: const Text('Mode automatique actif'),
                subtitle: const Text(
                  'Beacon choisira internet ou SMS GPS selon la connexion disponible.',
                ),
              ),
            ),
          const SizedBox(height: 24),

          // ── Section Arrière-plan ──────────────────────────────────────────
          const SectionHeader(
            title: 'Fonctionnement en arrière-plan',
            subtitle:
                "Maintient Beacon actif même lorsque l'application est fermée.",
          ),
          const SizedBox(height: 18),
          AppCard(
            child: Column(
              children: [
                SwitchListTile(
                  value: _backgroundEnabled,
                  onChanged: _setBackground,
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(
                    Icons.shield_outlined,
                    color: Color(0xFFF41424),
                  ),
                  title: const Text('Maintenir Beacon actif en arrière-plan'),
                  subtitle: const Text(
                    "Affiche une notification persistante et maintient la surveillance active même si vous fermez l'application.",
                  ),
                ),
                if (_backgroundEnabled) ...[
                  const Divider(),
                  SwitchListTile(
                    value: _powerButtonSosEnabled,
                    onChanged: _setPowerButtonSos,
                    secondary: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.volume_up_outlined,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    title: const Text('SOS via boutons Volume (Haut + Bas)'),
                    subtitle: const Text(
                      'Appuyez simultanément sur Volume Haut et Volume Bas pour déclencher une alerte SOS silencieuse.',
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildPermissionsCard() {
    if (_loadingPermissions && _permissions == null) {
      return const AppCard(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final perms = _permissions;
    final allOk = perms?.allGranted ?? false;

    return AppCard(
      child: Column(
        children: [
          // Résumé global
          Row(
            children: [
              Icon(
                allOk ? Icons.verified_user_rounded : Icons.warning_amber_rounded,
                color: allOk ? const Color(0xFF14B86A) : const Color(0xFFFF8C00),
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  allOk
                      ? 'Toutes les permissions sont accordées'
                      : 'Certaines permissions manquent',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: allOk ? const Color(0xFF14B86A) : const Color(0xFF10123D),
                  ),
                ),
              ),
              if (_loadingPermissions)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const Divider(height: 24),
          // Ligne SMS
          _PermissionRow(
            icon: Icons.sms_outlined,
            label: 'Envoi de SMS',
            status: perms?.sms,
            onRequest: () => _requestPermission(ph.Permission.sms),
          ),
          const SizedBox(height: 10),
          // Ligne Localisation
          _PermissionRow(
            icon: Icons.location_on_outlined,
            label: 'Localisation GPS',
            status: perms?.location,
            onRequest: () => _requestPermission(ph.Permission.location),
          ),
          const SizedBox(height: 10),
          // Ligne Téléphone
          _PermissionRow(
            icon: Icons.phone_outlined,
            label: 'État du téléphone (SIM)',
            status: perms?.phone,
            onRequest: () => _requestPermission(ph.Permission.phone),
          ),
          if (!allOk) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () async {
                  final hasPermaDenied = (perms?.sms.isPermanentlyDenied ?? false) ||
                      (perms?.location.isPermanentlyDenied ?? false) ||
                      (perms?.phone.isPermanentlyDenied ?? false);
                  if (hasPermaDenied) {
                    await ph.openAppSettings();
                  } else {
                    await _permissionService.requestMissingPermissions();
                  }
                  await _refreshPermissions();
                },
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Accorder les permissions manquantes'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFF41424),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widget interne : ligne de statut permission
// ─────────────────────────────────────────────────────────────────────────────

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.label,
    required this.status,
    required this.onRequest,
  });

  final IconData icon;
  final String label;
  final ph.PermissionStatus? status;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final granted = status?.isGranted ?? false;
    final permanentlyDenied = status?.isPermanentlyDenied ?? false;

    Color statusColor;
    String statusLabel;
    IconData statusIcon;

    if (granted) {
      statusColor = const Color(0xFF14B86A);
      statusLabel = 'Accordée';
      statusIcon = Icons.check_circle_rounded;
    } else if (permanentlyDenied) {
      statusColor = const Color(0xFFF41424);
      statusLabel = 'Refusée définitivement';
      statusIcon = Icons.block_rounded;
    } else {
      statusColor = const Color(0xFFFF8C00);
      statusLabel = 'Non accordée';
      statusIcon = Icons.warning_amber_rounded;
    }

    return Row(
      children: [
        Icon(icon, color: const Color(0xFF77748A), size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF10123D),
            ),
          ),
        ),
        if (!granted)
          GestureDetector(
            onTap: onRequest,
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                permanentlyDenied ? 'Ouvrir réglages' : 'Autoriser',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFF41424),
                ),
              ),
            ),
          ),
        Icon(statusIcon, color: statusColor, size: 18),
        const SizedBox(width: 4),
        Text(
          statusLabel,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: statusColor,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widget interne : tuile mode SOS
// ─────────────────────────────────────────────────────────────────────────────

class _DeliveryModeTile extends StatelessWidget {
  const _DeliveryModeTile({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Row(
          children: [
            Icon(icon, color: const Color(0xFFF41424)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Color(0xFF10123D),
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: Color(0xFF77748A),
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              selected ? Icons.check_circle : Icons.circle_outlined,
              color: selected ? const Color(0xFF14B86A) : const Color(0xFF9AA0AD),
            ),
          ],
        ),
      ),
    );
  }
}
