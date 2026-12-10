import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const editorScopeLabels = {
  'sections': 'Sections',
  'videos': 'Videos',
  'quizzes': 'Quizzes',
  'announcements': 'Announcements',
  'playlists': 'Playlists',
};

class EditorAccessDialog extends StatefulWidget {
  const EditorAccessDialog({super.key, required this.db});

  final SupabaseClient db;

  @override
  State<EditorAccessDialog> createState() => _EditorAccessDialogState();
}

class _EditorAccessDialogState extends State<EditorAccessDialog> {
  final email = TextEditingController();
  final managementPassword = TextEditingController();
  final newPassword = TextEditingController();
  List<Map<String, dynamic>> editors = [];
  Set<String> scopes = {};
  String role = 'editor';
  String? editingId;
  String? error;
  bool busy = false;
  bool passwordReady = false;
  bool changingPassword = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    email.dispose();
    managementPassword.dispose();
    newPassword.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() => busy = true);
    try {
      final ready = await widget.db.rpc('owner_editor_password_ready') == true;
      final rows = List<Map<String, dynamic>>.from(
        await widget.db.rpc('owner_list_editors'),
      );
      if (mounted) {
        setState(() {
          passwordReady = ready;
          editors = rows;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = _message(e, 'Could not load editors.'));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _message(Object e, String fallback) =>
      e is PostgrestException ? e.message : '$fallback Try again.';

  void resetForm() {
    setState(() {
      editingId = null;
      email.clear();
      managementPassword.clear();
      role = 'editor';
      scopes = {};
      error = null;
    });
  }

  Future<void> setPassword() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.db.rpc(
        'owner_set_editor_password',
        params: {
          'new_password': newPassword.text,
          'current_password': passwordReady ? managementPassword.text : null,
        },
      );
      if (mounted) {
        setState(() {
          passwordReady = true;
          changingPassword = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = _message(e, 'Could not set management password.'),
        );
      }
    } finally {
      newPassword.clear();
      managementPassword.clear();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    if (busy) return;
    if (email.text.trim().isEmpty ||
        scopes.isEmpty ||
        managementPassword.text.isEmpty) {
      setState(
        () => error =
            'Enter an email, choose content types and enter the management password.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.db.rpc(
        'owner_save_editor',
        params: {
          'target_email': email.text.trim(),
          'management_password': managementPassword.text,
          'assigned_role': role,
          'assigned_scopes': scopes.toList(),
        },
      );
      resetForm();
      await load();
    } catch (e) {
      if (mounted) {
        setState(() => error = _message(e, 'Could not save editor.'));
      }
    } finally {
      managementPassword.clear();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(Map<String, dynamic> editor) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove editor?'),
        content: Text('${editor['email']} will lose Studio access.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.db.rpc(
        'owner_remove_editor',
        params: {'target': editor['id']},
      );
      if (editingId == editor['id']) resetForm();
      await load();
    } catch (e) {
      if (mounted) {
        setState(() => error = _message(e, 'Could not remove editor.'));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Manage editors'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Ask each person to sign in with Google once. Choose what they can edit; only Publishers can make content public. You alone control channels, YouTube settings and editor access.',
            ),
            const SizedBox(height: 16),
            if (!passwordReady || changingPassword) ...[
              Text(
                'Set a private management password${passwordReady ? ' (enter the current password too)' : ''}. Use at least 12 characters.',
              ),
              if (passwordReady)
                TextField(
                  controller: managementPassword,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Current management password',
                  ),
                ),
              TextField(
                controller: newPassword,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'New management password',
                ),
              ),
              FilledButton(
                onPressed: busy ? null : setPassword,
                child: const Text('Set management password'),
              ),
            ] else ...[
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() => changingPassword = true),
                  child: const Text('Change management password'),
                ),
              ),
              if (editingId != null)
                TextButton(
                  onPressed: busy ? null : resetForm,
                  child: const Text('Add a different editor'),
                ),
              TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                readOnly: editingId != null,
                decoration: const InputDecoration(
                  labelText: 'Editor email',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey(role),
                initialValue: role,
                decoration: const InputDecoration(
                  labelText: 'Role',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'editor',
                    child: Text('Draft editor'),
                  ),
                  DropdownMenuItem(
                    value: 'publisher',
                    child: Text('Publisher'),
                  ),
                ],
                onChanged: busy
                    ? null
                    : (value) => setState(() => role = value!),
              ),
              const SizedBox(height: 12),
              const Text('Can edit'),
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in editorScopeLabels.entries)
                    FilterChip(
                      label: Text(entry.value),
                      selected: scopes.contains(entry.key),
                      onSelected: busy
                          ? null
                          : (selected) => setState(() {
                              if (selected) {
                                scopes.add(entry.key);
                              } else {
                                scopes.remove(entry.key);
                              }
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: managementPassword,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Management password',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: busy ? null : save,
                icon: const Icon(Icons.person_add_outlined),
                label: Text(
                  editingId == null ? 'Add editor' : 'Save permissions',
                ),
              ),
            ],
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            for (final editor in editors)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${editor['email']}'),
                subtitle: Text(
                  '${editor['role']} · ${(editor['scopes'] as List).map((scope) => editorScopeLabels[scope] ?? scope).join(', ')}',
                ),
                onTap: busy
                    ? null
                    : () => setState(() {
                        editingId = '${editor['id']}';
                        email.text = '${editor['email']}';
                        role = '${editor['role']}';
                        scopes = Set<String>.from(editor['scopes'] as List);
                        managementPassword.clear();
                      }),
                trailing: IconButton(
                  onPressed: busy ? null : () => remove(editor),
                  icon: const Icon(Icons.person_remove_outlined),
                  tooltip: 'Remove ${editor['email']}',
                ),
              ),
            if (!busy && editors.isEmpty) const Text('No editors yet.'),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
