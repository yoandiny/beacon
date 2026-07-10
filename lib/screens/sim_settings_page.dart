import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/sim_card.dart';
import '../services/user_preferences_service.dart';
import '../widgets/app_card.dart';
import '../widgets/section_header.dart';

class SimSettingsPage extends StatefulWidget {
  const SimSettingsPage({super.key});

  @override
  State<SimSettingsPage> createState() => _SimSettingsPageState();
}

class _SimSettingsPageState extends State<SimSettingsPage> {
  final _preferencesService = UserPreferencesService();
  bool _loading = true;
  bool _detecting = false;
  String? _selectedId;
  final List<SimCard> _simCards = [];

  @override
  void initState() {
    super.initState();
    _loadSimCards();
  }

  Future<void> _loadSimCards() async {
    final simCards = await _preferencesService.getSimCards();
    final selectedId = await _preferencesService.getSelectedSimId();
    if (!mounted) {
      return;
    }
    setState(() {
      _simCards
        ..clear()
        ..addAll(simCards);
      _selectedId = selectedId;
      _loading = false;
    });
  }

  Future<void> _persist() async {
    await _preferencesService.saveSimCards(_simCards);
    await _preferencesService.saveSelectedSimId(_selectedId);
  }

  String _generateId() => DateTime.now().microsecondsSinceEpoch.toString();

  SimCard? get _selectedSim {
    for (final sim in _simCards) {
      if (sim.id == _selectedId) {
        return sim;
      }
    }
    return null;
  }

  Future<void> _selectSim(String id) async {
    setState(() {
      _selectedId = id;
    });
    await _persist();
  }

  Future<void> _detectSims() async {
    setState(() => _detecting = true);

    try {
      if (await Permission.phone.isDenied ||
          await Permission.phone.isRestricted) {
        final status = await Permission.phone.request();
        if (!status.isGranted && !status.isLimited) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Permission téléphone requise pour détecter les SIM.',
              ),
              backgroundColor: Color(0xFFE67E22),
            ),
          );
          setState(() => _detecting = false);
          return;
        }
      }

      if (await Permission.phone.isPermanentlyDenied) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Permission téléphone refusée. Activez-la dans les paramètres.',
            ),
            backgroundColor: Color(0xFFE67E22),
          ),
        );
        await openAppSettings();
        setState(() => _detecting = false);
        return;
      }

      // Canal natif (plugin) → SubscriptionManager Android.
      final channel = const MethodChannel('beacon/sim_info');
      List<dynamic>? rawSubs;
      try {
        rawSubs = await channel.invokeListMethod<dynamic>('getSubscriptions');
      } catch (e) {
        debugPrint('[SIM] Erreur getSubscriptions : $e');
        rawSubs = null;
      }

      if (!mounted) return;

      if (rawSubs == null || rawSubs.isEmpty) {
        // Afficher un message demandant une saisie manuelle.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Détection automatique non disponible. '
              'Ajoutez votre SIM manuellement avec le numéro exact.',
            ),
            backgroundColor: Color(0xFFE67E22),
            duration: Duration(seconds: 5),
          ),
        );
        setState(() => _detecting = false);
        return;
      }

      final detected = rawSubs.map((sub) {
        final map = sub as Map;
        return SimCard(
          id: 'detected-slot-${map['slotIndex'] ?? 0}',
          label: 'SIM ${(map['slotIndex'] as int? ?? 0) + 1}',
          operatorName: (map['carrierName'] as String?) ?? '',
          number: (map['number'] as String?) ?? '',
          detected: true,
          subscriptionId: map['subscriptionId'] as int?,
        );
      }).toList();

      setState(() {
        _simCards
          ..removeWhere((sim) => sim.detected)
          ..insertAll(0, detected);
        _detecting = false;
      });
      _selectedId ??= detected.first.id;
      await _persist();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${detected.length} puce(s) détectée(s) avec succès.'),
            backgroundColor: const Color(0xFF14B86A),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erreur de détection : $e'),
          backgroundColor: const Color(0xFFC0392B),
        ),
      );
      setState(() => _detecting = false);
    }
  }

  Future<void> _addOrEditSim([SimCard? existing]) async {
    final result = await showDialog<SimCard>(
      context: context,
      builder: (_) => _SimFormDialog(
        existing: existing,
        generateId: _generateId,
      ),
    );
    if (result == null) {
      return;
    }
    setState(() {
      final index = _simCards.indexWhere((sim) => sim.id == result.id);
      if (index >= 0) {
        _simCards[index] = result;
      } else {
        _simCards.add(result);
      }
      _selectedId ??= result.id;
    });
    await _persist();
  }

  Future<void> _deleteSim(SimCard sim) async {
    setState(() {
      _simCards.removeWhere((item) => item.id == sim.id);
      if (_selectedId == sim.id) {
        _selectedId = _simCards.isEmpty ? null : _simCards.first.id;
      }
    });
    await _persist();
  }

  @override
  Widget build(BuildContext context) {
    final selectedSim = _selectedSim;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Configuration SIM'),
        backgroundColor: const Color(0xFFFFFBFA),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addOrEditSim(),
        backgroundColor: const Color(0xFFF41424),
        icon: const Icon(Icons.add),
        label: const Text('Ajouter une puce'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
              children: [
                const SectionHeader(
                  title: 'Configuration des puces',
                  subtitle:
                      'Choisissez la puce qui enverra les SMS SOS hors connexion.',
                ),
                const SizedBox(height: 18),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.sim_card_outlined,
                              color: Color(0xFFF41424)),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Detection automatique',
                              style: TextStyle(
                                color: Color(0xFF10123D),
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          FilledButton(
                            onPressed: _detecting ? null : _detectSims,
                            child: Text(_detecting ? 'Scan...' : 'Detecter'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _simCards.isEmpty
                            ? 'Aucune puce enregistree. Lancez la detection ou ajoutez une puce manuellement.'
                            : '${_simCards.length} puce(s) disponible(s). Touchez une puce pour la selectionner.',
                        style: const TextStyle(
                          color: Color(0xFF77748A),
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                for (final sim in _simCards)
                  _SimTile(
                    sim: sim,
                    selected: sim.id == _selectedId,
                    onTap: () => _selectSim(sim.id),
                    onEdit: () => _addOrEditSim(sim),
                    onDelete: () => _deleteSim(sim),
                  ),
                if (selectedSim != null) ...[
                  const SizedBox(height: 8),
                  AppCard(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.check_circle,
                          color: Color(0xFF14B86A)),
                      title: const Text('SIM utilisee pour les SMS'),
                      subtitle: Text(selectedSim.displayName),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _SimTile extends StatelessWidget {
  const _SimTile({
    required this.sim,
    required this.selected,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final SimCard sim;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFFEEF0) : const Color(0xFFF8F9FC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? const Color(0xFFF41424) : const Color(0xFFE6E8EF),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle : Icons.circle_outlined,
              color:
                  selected ? const Color(0xFFF41424) : const Color(0xFF9AA0AD),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          sim.title,
                          style: const TextStyle(
                            color: Color(0xFF10123D),
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (sim.detected)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAF3FF),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            'Detectee',
                            style: TextStyle(
                              color: Color(0xFF287BFF),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    sim.subtitle,
                    style: const TextStyle(
                      color: Color(0xFF77748A),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
              color: const Color(0xFF287BFF),
              tooltip: 'Modifier',
            ),
            IconButton(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline),
              color: const Color(0xFFF41424),
              tooltip: 'Supprimer',
            ),
          ],
        ),
      ),
    );
  }
}

class _SimFormDialog extends StatefulWidget {
  const _SimFormDialog({
    required this.existing,
    required this.generateId,
  });

  final SimCard? existing;
  final String Function() generateId;

  @override
  State<_SimFormDialog> createState() => _SimFormDialogState();
}

class _SimFormDialogState extends State<_SimFormDialog> {
  late final TextEditingController _labelController;
  late final TextEditingController _operatorController;
  late final TextEditingController _numberController;
  String? _error;

  @override
  void initState() {
    super.initState();
    _labelController =
        TextEditingController(text: widget.existing?.label ?? '');
    _operatorController =
        TextEditingController(text: widget.existing?.operatorName ?? '');
    _numberController =
        TextEditingController(text: widget.existing?.number ?? '');
  }

  @override
  void dispose() {
    _labelController.dispose();
    _operatorController.dispose();
    _numberController.dispose();
    super.dispose();
  }

  void _submit() {
    final label = _labelController.text.trim();
    final operatorName = _operatorController.text.trim();
    final number = _numberController.text.trim();

    if (operatorName.isEmpty && number.isEmpty) {
      setState(() {
        _error = 'Renseignez au moins un operateur ou un numero.';
      });
      return;
    }

    final existing = widget.existing;
    final sim = existing == null
        ? SimCard(
            id: widget.generateId(),
            label: label,
            operatorName: operatorName,
            number: number,
          )
        : existing.copyWith(
            label: label,
            operatorName: operatorName,
            number: number,
          );
    Navigator.of(context).pop(sim);
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    return AlertDialog(
      title: Text(isEditing ? 'Modifier la puce' : 'Ajouter une puce'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _labelController,
              decoration: const InputDecoration(
                labelText: 'Nom de la puce (optionnel)',
                hintText: 'SIM perso, SIM pro...',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _operatorController,
              decoration: const InputDecoration(
                labelText: 'Operateur',
                hintText: 'Telma, Orange, Airtel...',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _numberController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Numero',
                hintText: '+261 ...',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(color: Color(0xFFF41424), fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(isEditing ? 'Enregistrer' : 'Ajouter'),
        ),
      ],
    );
  }
}
