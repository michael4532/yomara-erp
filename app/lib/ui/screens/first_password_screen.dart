import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Première connexion avec un mot de passe donné par un administrateur : l'employé choisit le sien,
/// connu de lui seul, avant d'accéder à l'ERP.
class FirstPasswordScreen extends StatefulWidget {
  const FirstPasswordScreen({super.key});

  @override
  State<FirstPasswordScreen> createState() => _FirstPasswordScreenState();
}

class _FirstPasswordScreenState extends State<FirstPasswordScreen> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false, _show = false;
  String? _error;

  List<(String, bool)> get _rules {
    final p = _new.text;
    return [
      ('8 caractères au moins', p.length >= 8),
      ('Une lettre et un chiffre', RegExp(r'[A-Za-zÀ-ÿ]').hasMatch(p) && RegExp(r'\d').hasMatch(p)),
      ('Différent du mot de passe reçu', p.isNotEmpty && p != _current.text),
      ('Les deux saisies sont identiques', p.isNotEmpty && p == _confirm.text),
    ];
  }

  Future<void> _save() async {
    if (_current.text.isEmpty) return setState(() => _error = tr('Saisissez le mot de passe qui vous a été donné.'));
    if (_rules.any((r) => !r.$2)) return setState(() => _error = tr('Le nouveau mot de passe ne respecte pas encore toutes les règles.'));
    setState(() => (_busy = true, _error = null));
    final session = context.read<Session>();
    try {
      await session.api.post('auth/password', {'current_password': _current.text, 'password': _new.text, 'password_confirmation': _confirm.text});
      if (mounted) toast(context, tr('Mot de passe enregistré. Bienvenue !'));
      await session.passwordChangeDone();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.read<Session>();
    final hint = Theme.of(context).hintColor;
    final name = '${session.bootstrap?['user']?['name'] ?? ''}'.split(' ').first;
    InputDecoration deco(String l) => InputDecoration(
          labelText: tr(l),
          suffixIcon: IconButton(onPressed: () => setState(() => _show = !_show), icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined)),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Votre mot de passe')),
        automaticallyImplyLeading: false,
        actions: [
          TextButton.icon(onPressed: () => session.logout(remote: true), icon: const Icon(Icons.logout, size: 18), label: Text(tr('Se déconnecter'))),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(padding: const EdgeInsets.all(20), children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: YColors.blue.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.key_outlined, color: YColors.blue),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr('${name.isEmpty ? 'Bienvenue' : 'Bienvenue $name'} ! Le mot de passe que vous avez reçu a été choisi par votre administrateur. '
                        'Choisissez-en un nouveau, que vous seul connaîtrez, pour accéder à l\'ERP.'),
                    style: const TextStyle(height: 1.4),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 18),
            TextField(controller: _current, obscureText: !_show, autofillHints: const [AutofillHints.password], decoration: deco('Mot de passe reçu'), onChanged: (_) => setState(() {})),
            const SizedBox(height: 12),
            TextField(controller: _new, obscureText: !_show, autofillHints: const [AutofillHints.newPassword], decoration: deco('Nouveau mot de passe'), onChanged: (_) => setState(() {})),
            const SizedBox(height: 12),
            TextField(
              controller: _confirm,
              obscureText: !_show,
              autofillHints: const [AutofillHints.newPassword],
              decoration: deco('Confirmer le nouveau mot de passe'),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            for (final r in _rules)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Icon(r.$2 ? Icons.check_circle : Icons.radio_button_unchecked, size: 18, color: r.$2 ? YColors.success : hint),
                  const SizedBox(width: 8),
                  Text(tr(r.$1), style: TextStyle(color: r.$2 ? null : hint)),
                ]),
              ),
            if (_error != null)
              Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: YColors.danger))),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : Text(tr('Enregistrer et continuer')),
            ),
          ]),
        ),
      ),
    );
  }
}
