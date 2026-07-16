import 'package:flutter/material.dart';

import '../models/emergency_contact.dart';
import '../services/user_preferences_service.dart';
import '../widgets/app_card.dart';
import '../widgets/section_header.dart';

class EmergencyDirectoryPage extends StatefulWidget {
  const EmergencyDirectoryPage({super.key});

  @override
  State<EmergencyDirectoryPage> createState() => _EmergencyDirectoryPageState();
}

class _EmergencyDirectoryPageState extends State<EmergencyDirectoryPage> {
  final _preferencesService = UserPreferencesService();
  final List<EmergencyContact> _contacts = [];

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  Future<void> _loadContacts() async {
    final contacts = await _preferencesService.getEmergencyContacts();
    if (!mounted) return;
    setState(() {
      _contacts
        ..clear()
        ..addAll(contacts);
    });
  }

  // ---------------------------------------------------------------------------
  // Ajout
  // ---------------------------------------------------------------------------

  Future<void> _showAddDialog() async {
    final result = await showDialog<(String, String)>(
      context: context,
      // Le StatefulWidget interne gère son propre GlobalKey + controllers.
      // Pas de clé partagée avec la closure → plus d'erreur _dependents.isEmpty.
      builder: (ctx) => const _ContactFormDialog(
        title: 'Ajouter un contact',
        confirmLabel: 'Enregistrer',
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _contacts.add(EmergencyContact(name: result.$1, phone: result.$2));
    });
    _preferencesService.saveEmergencyContacts(_contacts);
  }

  // ---------------------------------------------------------------------------
  // Modification
  // ---------------------------------------------------------------------------

  Future<void> _showEditDialog(int index) async {
    final contact = _contacts[index];
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => _ContactFormDialog(
        title: 'Modifier le contact',
        confirmLabel: 'Enregistrer',
        initialName: contact.name,
        initialPhone: contact.phone,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _contacts[index] = EmergencyContact(name: result.$1, phone: result.$2);
    });
    _preferencesService.saveEmergencyContacts(_contacts);
  }

  // ---------------------------------------------------------------------------
  // Suppression
  // ---------------------------------------------------------------------------

  Future<void> _removeContact(int index) async {
    final contact = _contacts[index];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Supprimer ce contact ?',
          style: TextStyle(
            fontWeight: FontWeight.w900,
            color: Color(0xFF10123D),
          ),
        ),
        content: Text(
          '${contact.name} (${contact.phone}) sera supprimé définitivement.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFF41424),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _contacts.removeAt(index));
    _preferencesService.saveEmergencyContacts(_contacts);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Répertoire d'urgence"),
        backgroundColor: const Color(0xFFFFFBFA),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddDialog,
        backgroundColor: const Color(0xFFF41424),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Ajouter'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
        children: [
          const SectionHeader(
            title: "Contacts d'urgence",
            subtitle:
                'Ces contacts recevront les SMS contenant votre position GPS.',
          ),
          const SizedBox(height: 18),
          if (_contacts.isEmpty)
            _EmptyState(onAdd: _showAddDialog)
          else
            for (var i = 0; i < _contacts.length; i++)
              _ContactTile(
                contact: _contacts[i],
                onEdit: () => _showEditDialog(i),
                onDelete: () => _removeContact(i),
              ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dialog formulaire — StatefulWidget autonome
//
// Extraire le formulaire dans son propre StatefulWidget est la seule façon
// fiable d'éviter _dependents.isEmpty : le GlobalKey<FormState> et les
// TextEditingController vivent dans le State du widget, pas dans la closure
// du builder de showDialog. Flutter peut rebuilder le dialog autant de fois
// qu'il veut (clavier, rotation…) sans jamais recycler la clé dans un
// mauvais contexte.
// ---------------------------------------------------------------------------

class _ContactFormDialog extends StatefulWidget {
  const _ContactFormDialog({
    required this.title,
    required this.confirmLabel,
    this.initialName = '',
    this.initialPhone = '',
  });

  final String title;
  final String confirmLabel;
  final String initialName;
  final String initialPhone;

  @override
  State<_ContactFormDialog> createState() => _ContactFormDialogState();
}

class _ContactFormDialogState extends State<_ContactFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _phoneCtrl = TextEditingController(text: widget.initialPhone);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      Navigator.of(context).pop(
        (_nameCtrl.text.trim(), _phoneCtrl.text.trim()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        widget.title,
        style: const TextStyle(
          color: Color(0xFF10123D),
          fontWeight: FontWeight.w900,
        ),
      ),
      // SingleChildScrollView évite le RenderFlex overflow quand le clavier
      // s'ouvre et réduit l'espace disponible.
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.next,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Nom du contact',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.person_outline),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Champ requis' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: 'Numéro de téléphone',
                  hintText: '+261 ...',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Champ requis' : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Tuile contact
// ---------------------------------------------------------------------------

class _ContactTile extends StatelessWidget {
  const _ContactTile({
    required this.contact,
    required this.onEdit,
    required this.onDelete,
  });

  final EmergencyContact contact;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const CircleAvatar(
          backgroundColor: Color(0xFFEAF3FF),
          child: Icon(Icons.person_outline, color: Color(0xFF287BFF)),
        ),
        title: Text(
          contact.name,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(contact.phone),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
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

// ---------------------------------------------------------------------------
// État vide
// ---------------------------------------------------------------------------

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(
          children: [
            const Icon(
              Icons.contacts_outlined,
              size: 52,
              color: Color(0xFFCDCBDA),
            ),
            const SizedBox(height: 12),
            const Text(
              'Aucun contact enregistré',
              style: TextStyle(
                color: Color(0xFF77748A),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Ajoutez au moins un contact pour recevoir\nles alertes SOS.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFFADABBF), fontSize: 12),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Ajouter un contact'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFF41424),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
