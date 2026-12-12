import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/json.dart';
import '../../../i18n/i18n.dart';
import '../../../state/session.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Déménagement d'une société de la plateforme vers le serveur du client.
/// Plateforme : export (lien de 24 h + code de transfert). Serveur du client : import qui remplace la société d'installation.

String _size(num b) => b >= 1048576 ? '${(b / 1048576).toStringAsFixed(1)} Mo' : '${(b / 1024).ceil()} Ko';

Future<void> exportCompanyForServer(BuildContext context, int companyId, String name) async {
  final ok = await confirm(
    context,
    tr('Transférer « $name » vers son serveur ?'),
    tr('Un paquet contenant toutes ses données et ses fichiers est préparé. Vous obtenez un lien (valable 24 h) et un code de transfert à saisir sur le serveur du client, dans Configuration du serveur › Importer une société. La société reste active ici : gelez-la seulement après avoir vérifié l\'import.'),
    ok: tr('Préparer le paquet'),
  );
  if (!ok || !context.mounted) return;
  final session = context.read<Session>();
  showDialog(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
  Map<String, dynamic> r;
  try {
    r = asMap(await session.api.post('admin/companies/$companyId/export'));
  } catch (e) {
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      toast(context, errorText(e), error: true);
    }
    return;
  }
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();
  Widget copyRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
              SelectableText(value, style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          ),
          IconButton(
            tooltip: tr('Copier'),
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: value));
              toast(context, tr('$label copié'));
            },
          ),
        ]),
      );
  await showDialog(
    context: context,
    builder: (_) => YAlertDialog(
      title: Text(tr('Paquet de transfert prêt')),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('${toDouble(r['rows']).toInt()} enregistrements, ${toDouble(r['files']).toInt()} fichiers, ${_size(toDouble(r['size']))}.')),
          const SizedBox(height: 12),
          copyRow(tr('Lien de transfert'), '${r['url']}'),
          copyRow(tr('Code de transfert'), '${r['key']}'),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: YColors.yellow.withValues(alpha: .15), borderRadius: BorderRadius.circular(10)),
            child: Text(tr('Le lien et le code donnent accès à toutes les données de la société : transmettez-les séparément et seulement à la personne qui fait l\'import. Le lien expire dans 24 heures.'),
                style: const TextStyle(fontSize: 12.5)),
          ),
        ]),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Fermer')))],
    ),
  );
}

/// Serveur du client (installation unique) : récupérer la société depuis la plateforme Yomara.
class CompanyImportCard extends StatelessWidget {
  const CompanyImportCard({super.key});

  @override
  Widget build(BuildContext context) => SectionCard(
        title: tr('Importer une société depuis la plateforme Yomara'),
        trailing: FilledButton.icon(
          onPressed: () => showDialog(context: context, builder: (_) => const _ImportDialog()),
          icon: const Icon(Icons.move_down, size: 18),
          label: Text(tr('Importer')),
        ),
        child: Text(
          tr('Pour une entreprise qui utilisait Yomara ERP en ligne : ses données, fichiers et comptes employés (avec leurs mots de passe) remplacent la société créée à l\'installation. Préparez d\'abord le paquet sur la plateforme (Sociétés › la société › Transférer vers son serveur).'),
          style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5),
        ),
      );
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog();

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final _url = TextEditingController();
  final _key = TextEditingController();
  final _confirm = TextEditingController();
  Map<String, dynamic>? _manifest;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _body => {'url': _url.text.trim(), 'key': _key.text.trim(), 'confirm': 'REMPLACER'};

  Future<void> _check() async {
    setState(() => (_busy = true, _error = null));
    try {
      final r = asMap(await context.read<Session>().api.post('admin/company-import', {..._body, 'dry_run': true}));
      if (mounted) setState(() => (_manifest = asMap(r['manifest']), _busy = false));
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _error = errorText(e)));
    }
  }

  Future<void> _import() async {
    setState(() => (_busy = true, _error = null));
    try {
      final r = asMap(await context.read<Session>().api.post('admin/company-import', _body));
      if (!mounted) return;
      Navigator.pop(context);
      await showDialog(
        context: context,
        builder: (_) => YAlertDialog(
          title: Text(tr('Société importée')),
          content: Text(tr(
              '« ${r['company']} » est maintenant sur ce serveur (${toDouble(r['files']).toInt()} fichiers). Le compte ${r['super_admin']} en est le super administrateur. Déconnectez-vous puis reconnectez-vous : les employés se connectent ici avec leurs identifiants habituels.')),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Compris')))],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _error = errorText(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _manifest;
    final counts = asMap(m?['counts']);
    final rows = counts.values.fold<int>(0, (a, v) => a + toDouble(v).toInt());
    return YAlertDialog(
      title: Text(tr('Importer une société')),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _url, enabled: !_busy && m == null, decoration: InputDecoration(labelText: tr('Lien de transfert'), hintText: 'https://…/transfer/…')),
          const SizedBox(height: 10),
          TextField(controller: _key, enabled: !_busy && m == null, decoration: InputDecoration(labelText: tr('Code de transfert'))),
          if (m != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: YColors.blue.withValues(alpha: .08), borderRadius: BorderRadius.circular(10)),
              child: Text(tr('« ${m['company_name']} » : $rows enregistrements, ${toDouble(m['files']).toInt()} fichiers (version ${m['version']}, exporté le ${'${m['exported_at']}'.split('T').first}).'),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 10),
            Text(tr('Toutes les données actuelles de ce serveur (la société créée à l\'installation et ce qui y a été saisi) seront remplacées. Tapez REMPLACER pour confirmer.'),
                style: const TextStyle(color: YColors.danger, fontSize: 12.5)),
            const SizedBox(height: 6),
            TextField(controller: _confirm, enabled: !_busy, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'REMPLACER')),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: YColors.danger)),
          ],
          if (_busy) ...[
            const SizedBox(height: 14),
            const LinearProgressIndicator(),
            const SizedBox(height: 6),
            Text(tr(m == null ? 'Téléchargement et vérification du paquet…' : 'Import en cours : ne fermez pas cette page…'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr('Annuler'))),
        if (m == null)
          FilledButton(onPressed: _busy ? null : _check, child: Text(tr('Vérifier le paquet')))
        else
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: YColors.danger),
            onPressed: _busy || _confirm.text.trim() != 'REMPLACER' ? null : _import,
            child: Text(tr('Importer et remplacer')),
          ),
      ],
    );
  }
}
