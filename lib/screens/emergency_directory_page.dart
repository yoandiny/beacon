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
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _relationController = TextEditingController();
  final List<EmergencyContact> _contacts = [];

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  Future<void> _loadContacts() async {
    final contacts = await _preferencesService.getEmergencyContacts();
    if (!mounted) {
      return;
    }
    setState(() {
      _contacts
        ..clear()
        ..addAll(contacts);
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _relationController.dispose();
    super.dispose();
  }

  void _addContact() {
    final name = _nameController.text.trim();
    final phone = _phoneController.text.trim();
    final relation = _relationController.text.trim();

    if (name.isEmpty || phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nom et numero obligatoires')),
      );
      return;
    }

    setState(() {
      _contacts.add(
        EmergencyContact(
          name: name,
          phone: phone,
          relation: relation.isEmpty ? 'Contact personnel' : relation,
        ),
      );
      _nameController.clear();
      _phoneController.clear();
      _relationController.clear();
    });
    _preferencesService.saveEmergencyContacts(_contacts);
  }

  void _removeContact(EmergencyContact contact) {
    setState(() {
      _contacts.remove(contact);
    });
    _preferencesService.saveEmergencyContacts(_contacts);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Repertoire d'urgence"),
        backgroundColor: const Color(0xFFFFFBFA),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const SectionHeader(
            title: "Contacts d'urgence",
            subtitle: 'Ces contacts recevront les SMS contenant votre position GPS.',
          ),
          const SizedBox(height: 18),
          for (final contact in _contacts)
            _ContactTile(
              contact: contact,
              onDelete: () => _removeContact(contact),
            ),
          const SizedBox(height: 18),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Ajouter un contact',
                  style: TextStyle(
                    color: Color(0xFF10123D),
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameController,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Nom du contact',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Numero de telephone',
                    hintText: '+261 ...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _relationController,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Relation ou type',
                    hintText: 'Famille, voisin, medecin...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _addContact,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Enregistrer le contact'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ContactTile extends StatelessWidget {
  const _ContactTile({
    required this.contact,
    required this.onDelete,
  });

  final EmergencyContact contact;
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
        title: Text(contact.name),
        subtitle: Text('${contact.relation} • ${contact.phone}'),
        trailing: IconButton(
          onPressed: onDelete,
          icon: const Icon(Icons.delete_outline),
          color: const Color(0xFFF41424),
        ),
      ),
    );
  }
}
