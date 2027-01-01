import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/user.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/error_view.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/auth_repository.dart';

/// My account: name, password, blocked people, and the way out for good.
class AccountScreen extends ConsumerWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.accountTitle)),
      body: me.when(
        skipLoadingOnReload: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(meProvider)),
        data: (me) {
          final contact = <String>[if (me.phone != null) me.phone!, if (me.email != null) me.email!];
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: NafarSpacing.md),
            children: <Widget>[
              ListTile(
                key: const Key('account-name'),
                leading: const Icon(Icons.person_outline),
                title: Text(me.fullName),
                subtitle: Text(l10n.accountNameEdit),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () async {
                  final ok = await showDialog<bool>(context: context, builder: (_) => _NameDialog(me.fullName));
                  if (ok != true || !context.mounted) return;
                  ref.invalidate(meProvider);
                  _say(context, l10n.accountSaved);
                },
              ),
              if (contact.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.alternate_email),
                  title: Text(l10n.accountContact),
                  // Isolated so that "+221…" keeps its order inside an Arabic page.
                  subtitle: Text(contact.map((c) => '\u2066$c\u2069').join('\n')),
                ),
              if (me.hasPassword)
                ListTile(
                  key: const Key('account-password'),
                  leading: const Icon(Icons.lock_outline),
                  title: Text(l10n.accountPassword),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final ok = await showDialog<bool>(context: context, builder: (_) => const _PasswordDialog());
                    if (ok == true && context.mounted) _say(context, l10n.accountPasswordDone);
                  },
                ),
              ListTile(
                key: const Key('account-blocked'),
                leading: const Icon(Icons.block),
                title: Text(l10n.blockListTitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(Routes.blocked),
              ),
              const Divider(),
              ListTile(
                key: const Key('account-delete'),
                leading: const Icon(Icons.delete_forever_outlined, color: NafarColors.danger),
                title: Text(l10n.accountDelete, style: const TextStyle(color: NafarColors.danger)),
                onTap: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => _DeleteDialog(me),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static void _say(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

class _NameDialog extends ConsumerStatefulWidget {
  const _NameDialog(this.name);

  final String name;

  @override
  ConsumerState<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends ConsumerState<_NameDialog> {
  late final _name = TextEditingController(text: widget.name);
  Object? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.length < 2 || _busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).updateMe(fullName: name);
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.accountName),
      content: TextField(
        key: const Key('account-name-field'),
        controller: _name,
        autofocus: true,
        maxLength: 120,
        textCapitalization: TextCapitalization.words,
        autofillHints: const <String>[AutofillHints.name],
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          labelText: l10n.fullNameLabel,
          counterText: '',
          helperText: l10n.accountNameHint,
          helperMaxLines: 5,
          errorText: _error == null ? null : errorMessage(context, _error!),
          errorMaxLines: 3,
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          key: const Key('account-name-save'),
          onPressed: _busy ? null : _save,
          child: Text(l10n.regieSave),
        ),
      ],
    );
  }
}

class _PasswordDialog extends ConsumerStatefulWidget {
  const _PasswordDialog();

  @override
  ConsumerState<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends ConsumerState<_PasswordDialog> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  Object? _error;
  bool _busy = false, _obscure = true;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).changePassword(_current.text, _next.text);
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.accountPassword),
      content: Form(
        key: _form,
        child: AutofillGroup(
          child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            TextFormField(
              key: const Key('password-current'),
              controller: _current,
              obscureText: _obscure,
              autofillHints: const <String>[AutofillHints.password],
              decoration: InputDecoration(
                labelText: l10n.accountPasswordCurrent,
                suffixIcon: IconButton(
                  icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: (v) => (v ?? '').isEmpty ? l10n.fieldRequired : null,
            ),
            const SizedBox(height: NafarSpacing.md),
            TextFormField(
              key: const Key('password-new'),
              controller: _next,
              obscureText: _obscure,
              autofillHints: const <String>[AutofillHints.newPassword],
              onFieldSubmitted: (_) => _save(),
              decoration: InputDecoration(labelText: l10n.resetNewPassword),
              validator: (v) => (v ?? '').length < 8 ? l10n.passwordTooShort : null,
            ),
            const SizedBox(height: NafarSpacing.md),
            Text(l10n.accountPasswordHint, style: const TextStyle(color: NafarColors.textMuted, fontSize: 13)),
            if (_error != null) _ErrorLine(_error!),
          ]),
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          key: const Key('password-save'),
          onPressed: _busy ? null : _save,
          child: Text(l10n.regieSave),
        ),
      ],
    );
  }
}

class _DeleteDialog extends ConsumerStatefulWidget {
  const _DeleteDialog(this.me);

  final Me me;

  @override
  ConsumerState<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends ConsumerState<_DeleteDialog> {
  final _password = TextEditingController();
  Object? _error;
  bool _busy = false, _gone = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).deleteAccount(_password.text);
      await forgetAccountOnPhone(widget.me.id);
      if (mounted) setState(() => _gone = true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (_gone) {
      return PopScope(
        canPop: false,
        child: AlertDialog(
          content: Text(l10n.accountDeleted),
          actions: <Widget>[
            FilledButton(
              key: const Key('account-gone'),
              onPressed: () {
                final auth = ref.read(authControllerProvider.notifier);
                Navigator.pop(context);
                auth.logout();
              },
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.accountDeleteTitle),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text(l10n.accountDeleteBody, style: const TextStyle(height: 1.45)),
        if (widget.me.hasPassword) ...<Widget>[
          const SizedBox(height: NafarSpacing.lg),
          Text(l10n.accountDeleteAsk),
          TextField(
            key: const Key('delete-password'),
            controller: _password,
            obscureText: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: l10n.passwordLabel),
          ),
        ],
        if (_error != null) _ErrorLine(_error!),
      ]),
      actions: <Widget>[
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          key: const Key('delete-confirm'),
          style: FilledButton.styleFrom(backgroundColor: NafarColors.danger, foregroundColor: Colors.white),
          onPressed: _busy || (widget.me.hasPassword && _password.text.isEmpty) ? null : _delete,
          child: Text(l10n.accountDeleteGo),
        ),
      ],
    );
  }
}

/// What this phone kept for one account (reading, beads, coach, preferences): see `main.dart`.
Future<void> forgetAccountOnPhone(String userId) async {
  final prefs = await SharedPreferences.getInstance();
  final owner = base64Url.encode(utf8.encode(userId));
  for (final key in prefs.getKeys().where((k) => k.contains(owner)).toList()) {
    await prefs.remove(key);
  }
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.error);

  final Object error;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: NafarSpacing.md),
        child: Text(errorMessage(context, error),
            key: const Key('account-error'), style: const TextStyle(color: NafarColors.danger)),
      );
}

/// The people I blocked, with the way back.
class BlockedScreen extends ConsumerWidget {
  const BlockedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.blockListTitle)),
      body: ref.watch(blockedProvider).when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(blockedProvider)),
            data: (people) => people.isEmpty
                ? Center(child: Text(l10n.blockListEmpty, style: const TextStyle(color: NafarColors.textMuted)))
                : ListView(children: <Widget>[
                    for (final p in people)
                      ListTile(
                        leading: const Icon(Icons.person_off_outlined),
                        title: Text(p.name),
                        trailing: TextButton(
                          key: Key('unblock-${p.userId}'),
                          onPressed: () async {
                            try {
                              await ref.read(authRepositoryProvider).block(p.userId, on: false);
                              ref.invalidate(blockedProvider);
                            } on Object catch (e) {
                              if (context.mounted) showErrorSnack(context, e);
                            }
                          },
                          child: Text(l10n.blockUndo),
                        ),
                      ),
                  ]),
          ),
    );
  }
}
