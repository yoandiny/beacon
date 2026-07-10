import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../models/sim_card.dart';
import '../services/background_service.dart';
import '../services/sos_service.dart';
import '../services/tracking_service.dart';
import '../services/user_preferences_service.dart';
import 'emergency_directory_page.dart';
import 'settings_page.dart';
import 'sim_settings_page.dart';

// ---------------------------------------------------------------------------
// Enum décrivant les trois états possibles du bouton SOS.
// ---------------------------------------------------------------------------
enum _SosState { idle, countdown, active }

// ---------------------------------------------------------------------------
// Page principale
// ---------------------------------------------------------------------------
class BeaconHomePage extends StatefulWidget {
  const BeaconHomePage({super.key});

  @override
  State<BeaconHomePage> createState() => _BeaconHomePageState();
}

class _BeaconHomePageState extends State<BeaconHomePage>
    with TickerProviderStateMixin {
  // Services
  final _preferencesService = UserPreferencesService();
  final _sosService = SosService();
  final _trackingService = TrackingService();

  // État de la page
  SimCard? _selectedSim;
  bool _isSending = false;

  // État SOS
  _SosState _sosState = _SosState.idle;
  int _countdownSeconds = UserPreferencesService.defaultCountdownSeconds;
  int _countdownTotal = UserPreferencesService.defaultCountdownSeconds;
  Timer? _countdownTimer;
  bool _vibrationEnabled = true;

  /// True si le compte à rebours / envoi est piloté par le service background
  /// (raccourci Volume) — l'UI se contente de refléter l'état.
  bool _externalSos = false;

  // Animations
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.12).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pulseController.repeat(reverse: true);
      _restoreBackgroundServiceIfNeeded();
    });

    _loadSelectedSim();
    FlutterForegroundTask.addTaskDataCallback(_onBackgroundSosEvent);
  }

  Future<void> _restoreBackgroundServiceIfNeeded() async {
    final enabled = await _preferencesService.getBackgroundEnabled();
    if (!enabled) return;
    final running = await BackgroundService.isRunning;
    if (!running) {
      await BackgroundService.start();
    }
  }

  @override
  void dispose() {
    FlutterForegroundTask.removeTaskDataCallback(_onBackgroundSosEvent);
    _countdownTimer?.cancel();
    _trackingService.stopTracking();
    _pulseController.dispose();
    super.dispose();
  }

  /// Synchronise l'UI avec le SOS déclenché hors app (Volume → background).
  void _onBackgroundSosEvent(Object data) {
    final map = _asStringMap(data);
    if (map == null || !mounted) return;

    final type = map['type'] as String?;
    switch (type) {
      case 'sos_countdown':
        final seconds = (map['seconds'] as num?)?.toInt() ?? _countdownTotal;
        final total = (map['total'] as num?)?.toInt() ?? _countdownTotal;
        _countdownTimer?.cancel();
        _countdownTimer = null;
        _externalSos = true;
        setState(() {
          _sosState = _SosState.countdown;
          _countdownTotal = total;
          _countdownSeconds = seconds;
          _isSending = false;
        });
        if (_vibrationEnabled) {
          HapticFeedback.heavyImpact();
        }
        break;

      case 'sos_sending':
        _countdownTimer?.cancel();
        _countdownTimer = null;
        _externalSos = true;
        setState(() {
          _sosState = _SosState.active;
          _isSending = true;
        });
        break;

      case 'sos_cancelled':
        _countdownTimer?.cancel();
        _countdownTimer = null;
        _externalSos = false;
        setState(() {
          _sosState = _SosState.idle;
          _countdownSeconds = _countdownTotal;
          _isSending = false;
        });
        break;

      case 'sos_result':
        final success = map['success'] == true;
        final message = (map['message'] as String?) ??
            (success ? 'SOS envoyé.' : 'Échec de l\'envoi SOS.');
        _externalSos = false;
        setState(() {
          _isSending = false;
          _sosState = success ? _SosState.active : _SosState.idle;
          if (!success) {
            _countdownSeconds = _countdownTotal;
          }
        });
        _showResultSnackbar(success: success, message: message);
        break;
    }
  }

  Map<String, dynamic>? _asStringMap(Object data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) {
      return data.map((key, value) => MapEntry(key.toString(), value));
    }
    return null;
  }

  Future<void> _loadSelectedSim() async {
    final selectedSim = await _preferencesService.getSelectedSimCard();
    final vibrationEnabled =
        await _preferencesService.getCountdownVibrationEnabled();
    final countdownTotal = await _preferencesService.getCountdownSeconds();
    if (!mounted) return;
    setState(() {
      _selectedSim = selectedSim;
      _vibrationEnabled = vibrationEnabled;
      _countdownTotal = countdownTotal;
      if (_sosState == _SosState.idle) {
        _countdownSeconds = countdownTotal;
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Logique SOS
  // ---------------------------------------------------------------------------

  /// Démarre le décompte de 5 secondes. Si non annulé, déclenche l'envoi.
  void _startSosCountdown() {
    // Si un SOS Volume est déjà en cours, ne pas en lancer un second.
    if (_externalSos && _sosState == _SosState.countdown) return;

    _externalSos = false;
    _countdownTimer?.cancel();
    setState(() {
      _sosState = _SosState.countdown;
      _countdownSeconds = _countdownTotal;
    });

    if (_vibrationEnabled) {
      HapticFeedback.heavyImpact();
    }

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _countdownSeconds--);

      if (_countdownSeconds > 0 && _vibrationEnabled) {
        HapticFeedback.heavyImpact();
      }

      if (_countdownSeconds <= 0) {
        timer.cancel();
        _dispatchSos();
      }
    });
  }

  /// Annule le décompte et revient à l'état idle.
  void _cancelSos() {
    _countdownTimer?.cancel();
    _countdownTimer = null;

    // Si le SOS vient du raccourci Volume, annuler aussi côté service.
    if (_externalSos) {
      BackgroundService.cancelSosFromUi();
      _externalSos = false;
    }

    setState(() {
      _sosState = _SosState.idle;
      _countdownSeconds = _countdownTotal;
      _isSending = false;
    });
  }

  /// Désactive le SOS actif (long press sur "Annuler").
  void _deactivateSos() {
    _trackingService.stopTracking();
    setState(() => _sosState = _SosState.idle);
  }

  /// Lance l'envoi SMS réel (SOS déclenché depuis le bouton in-app).
  Future<void> _dispatchSos() async {
    if (!mounted) return;
    setState(() {
      _sosState = _SosState.active;
      _isSending = true;
    });

    final result = await _sosService.sendSosSms();
    if (!mounted) return;

    setState(() => _isSending = false);
    _showResultSnackbar(success: result.success, message: result.message);

    if (!result.success) {
      setState(() => _sosState = _SosState.idle);
    } else if (result.isTrackingActive) {
      _trackingService.startTracking();
    }
  }

  void _showResultSnackbar({required bool success, required String message}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              success ? Icons.check_circle_rounded : Icons.error_rounded,
              color: Colors.white,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        backgroundColor:
            success ? const Color(0xFF14B86A) : const Color(0xFFC0392B),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Navigation
  // ---------------------------------------------------------------------------



  Future<void> _openSimSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SimSettingsPage()),
    );
    await _loadSelectedSim();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
    );
    await _loadSelectedSim();
  }

  void _openDirectory() => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const EmergencyDirectoryPage()),
      );

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            children: [
              _TopBar(onSettingsPressed: _openSettings),
              const SizedBox(height: 34),
              _HeroText(sosState: _sosState),
              const SizedBox(height: 28),
              Expanded(
                child: Center(
                  child: _SosPulseButton(
                    sosState: _sosState,
                    countdownSeconds: _countdownSeconds,
                    countdownTotal: _countdownTotal,
                    pulseAnimation: _pulseAnimation,
                    isSending: _isSending,
                    onPressed: _sosState == _SosState.idle
                        ? _startSosCountdown
                        : null,
                  ),
                ),
              ),
              _CancelButton(
                sosState: _sosState,
                onCancel: _cancelSos,
                onDeactivate: _deactivateSos,
              ),
              const SizedBox(height: 12),
              _HomeActions(
                selectedSim: _selectedSim?.displayName,
                onOpenDirectory: _openDirectory,
                onOpenSettings: _openSimSettings,
              ),
              const SizedBox(height: 12),
              Text(
                _selectedSim == null
                    ? 'Configurez une SIM pour les SMS hors connexion.'
                    : 'SIM SMS active : ${_selectedSim!.displayName}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: const Color(0xFF6D6A80),
                      fontSize: 11,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bouton SOS animé
// ---------------------------------------------------------------------------

class _SosPulseButton extends StatelessWidget {
  const _SosPulseButton({
    required this.sosState,
    required this.countdownSeconds,
    required this.countdownTotal,
    required this.pulseAnimation,
    required this.isSending,
    required this.onPressed,
  });

  final _SosState sosState;
  final int countdownSeconds;
  final int countdownTotal;
  final Animation<double> pulseAnimation;
  final bool isSending;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onPressed,
      child: AnimatedBuilder(
        animation: pulseAnimation,
        builder: (context, child) {
          final isAnimated =
              sosState == _SosState.countdown || sosState == _SosState.active;
          final scale = isAnimated ? pulseAnimation.value : 1.0;

          return Transform.scale(
            scale: scale,
            child: SizedBox(
              width: 230,
              height: 230,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Cercle extérieur (halo)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    width: 220,
                    height: 220,
                    decoration: BoxDecoration(
                      color: _outerColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  // Cercle intermédiaire
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    width: 186,
                    height: 186,
                    decoration: BoxDecoration(
                      color: _middleColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  // Cercle principal avec l'icône / compte à rebours
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    width: 150,
                    height: 150,
                    decoration: BoxDecoration(
                      color: _innerColor,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: _innerColor.withValues(alpha: 0.40),
                          blurRadius: isAnimated ? 44 : 24,
                          offset: const Offset(0, 16),
                        ),
                      ],
                    ),
                    child: _buildInnerContent(),
                  ),
                  // Arc de progression pour le countdown
                  if (sosState == _SosState.countdown)
                    SizedBox(
                      width: 168,
                      height: 168,
                      child: _CountdownArc(
                        seconds: countdownSeconds,
                        total: countdownTotal,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Color get _outerColor {
    switch (sosState) {
      case _SosState.countdown:
        return const Color(0xFFFFD5D5);
      case _SosState.active:
        return const Color(0xFFFFB3B3);
      case _SosState.idle:
        return const Color(0xFFFFE3E8);
    }
  }

  Color get _middleColor {
    switch (sosState) {
      case _SosState.countdown:
        return const Color(0xFFFFB0B0);
      case _SosState.active:
        return const Color(0xFFFF7070);
      case _SosState.idle:
        return const Color(0xFFFFC5CE);
    }
  }

  Color get _innerColor {
    switch (sosState) {
      case _SosState.countdown:
        return const Color(0xFFE03030);
      case _SosState.active:
        return const Color(0xFFCC1010);
      case _SosState.idle:
        return const Color(0xFFF41424);
    }
  }

  Widget _buildInnerContent() {
    if (isSending) {
      return const Center(
        child: SizedBox(
          width: 48,
          height: 48,
          child: CircularProgressIndicator(
            color: Colors.white,
            strokeWidth: 3,
          ),
        ),
      );
    }

    switch (sosState) {
      case _SosState.countdown:
        return Center(
          child: Text(
            '$countdownSeconds',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 64,
              fontWeight: FontWeight.w900,
              height: 1,
            ),
          ),
        );
      case _SosState.active:
        return const Center(
          child: Icon(
            Icons.verified_user_rounded,
            color: Colors.white,
            size: 70,
          ),
        );
      case _SosState.idle:
        return const Center(
          child: Icon(
            Icons.touch_app_rounded,
            color: Colors.white,
            size: 70,
          ),
        );
    }
  }
}

// ---------------------------------------------------------------------------
// Arc de progression du compte à rebours
// ---------------------------------------------------------------------------

class _CountdownArc extends StatelessWidget {
  const _CountdownArc({required this.seconds, required this.total});

  final int seconds;
  final int total;

  @override
  Widget build(BuildContext context) {
    final progress = seconds / total;
    return CustomPaint(
      painter: _ArcPainter(progress: progress),
    );
  }
}

class _ArcPainter extends CustomPainter {
  const _ArcPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 4;

    // Track (fond)
    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);

    // Arc de progression
    final arcPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;

    const startAngle = -math.pi / 2;
    final sweepAngle = 2 * math.pi * progress;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

// ---------------------------------------------------------------------------
// Bouton Annuler contextuel
// ---------------------------------------------------------------------------

class _CancelButton extends StatelessWidget {
  const _CancelButton({
    required this.sosState,
    required this.onCancel,
    required this.onDeactivate,
  });

  final _SosState sosState;
  final VoidCallback onCancel;
  final VoidCallback onDeactivate;

  @override
  Widget build(BuildContext context) {
    if (sosState == _SosState.idle) {
      return const SizedBox(height: 36);
    }

    if (sosState == _SosState.countdown) {
      return TextButton.icon(
        onPressed: onCancel,
        icon: const Icon(Icons.cancel_outlined, color: Color(0xFFF41424)),
        label: const Text(
          'ANNULER',
          style: TextStyle(
            color: Color(0xFFF41424),
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
          ),
        ),
      );
    }

    // État active → maintenir pour désactiver
    return GestureDetector(
      onLongPress: onDeactivate,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFFFE3E8),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outlined, color: Color(0xFFF41424), size: 16),
            SizedBox(width: 6),
            Text(
              'Maintenir pour désactiver',
              style: TextStyle(
                color: Color(0xFFF41424),
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Widgets de la page (inchangés ou légèrement ajustés)
// ---------------------------------------------------------------------------

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onSettingsPressed});

  final VoidCallback onSettingsPressed;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Text(
          'Beacon',
          style: TextStyle(
            color: Color(0xFFF41424),
            fontSize: 24,
            fontWeight: FontWeight.w900,
            letterSpacing: -1.1,
          ),
        ),
        const Spacer(),
        IconButton(
          onPressed: onSettingsPressed,
          icon: const Icon(Icons.settings_outlined),
          color: const Color(0xFF111033),
        ),
      ],
    );
  }
}


class _HeroText extends StatelessWidget {
  const _HeroText({required this.sosState});

  final _SosState sosState;

  @override
  Widget build(BuildContext context) {
    final String title;
    final String subtitle;

    switch (sosState) {
      case _SosState.idle:
        title = "Envoyer une alerte d'urgence";
        subtitle =
            'Appuyez pour déclencher le SOS.\nVous aurez 5 secondes pour annuler.';
      case _SosState.countdown:
        title = 'Activation dans…';
        subtitle =
            'Appuyez sur ANNULER pour interrompre.\nLe SMS sera envoyé automatiquement.';
      case _SosState.active:
        title = 'SOS activé';
        subtitle =
            "Les secours ont été alertés. Restez\nà votre position si possible.";
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: Column(
        key: ValueKey(sosState),
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF10123D),
              fontSize: 22,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF77748A),
              fontSize: 12,
              height: 1.35,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeActions extends StatelessWidget {
  const _HomeActions({
    required this.selectedSim,
    required this.onOpenDirectory,
    required this.onOpenSettings,
  });

  final String? selectedSim;
  final VoidCallback onOpenDirectory;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _HomeActionButton(
            icon: Icons.contacts_outlined,
            label: "Contacts d'urgence",
            onPressed: onOpenDirectory,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _HomeActionButton(
            icon: Icons.sim_card_outlined,
            label: selectedSim == null ? 'Configurer la SIM' : 'SIM configurée',
            onPressed: onOpenSettings,
          ),
        ),
      ],
    );
  }
}

class _HomeActionButton extends StatelessWidget {
  const _HomeActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(
        label,
        textAlign: TextAlign.center,
      ),
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      ),
    );
  }
}
