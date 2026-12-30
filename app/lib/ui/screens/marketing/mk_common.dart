import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/local_db.dart';
import '../../../state/session.dart';
import '../../widgets/common.dart';

import '../../theme.dart';
import '../messaging_settings_screen.dart' show channelLabels, channelIcons;

export '../messaging_settings_screen.dart' show channelLabels, channelIcons;
import '../../../i18n/i18n.dart';

Map<String, dynamic> mkMap(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> mkList(dynamic v) => v is List ? v.map(mkMap).toList() : <Map<String, dynamic>>[];

const mkChannelLabels = channelLabels;

const mkStatusColors = {
  'draft': YColors.muted,
  'scheduled': YColors.warning,
  'sending': YColors.blue,
  'sent': YColors.success,
  'cancelled': YColors.danger,
  'active': YColors.success,
  'paused': YColors.warning,
};

const mkProviderNames = {
  'smtp': 'votre serveur',
  'platform': 'serveur de l\'ERP',
  'orange': 'Orange',
  'twilio': 'Twilio',
  'infobip': 'Infobip',
  'africastalking': 'Africa\'s Talking',
  'vonage': 'Vonage',
  'http': 'passerelle HTTP',
  'meta': 'API Meta',
  'ultramsg': 'UltraMsg',
  'greenapi': 'Green API',
};

const sampleVars = {
  'prenom': 'Awa',
  'nom': 'Koné',
  'nom_complet': 'Awa Koné',
  'societe': 'Société exemple',
  'email': 'awa@exemple.ci',
  'telephone': '+225 07 00 00 00 00',
  'ville': 'Abidjan',
  'lien_desinscription': '#',
};

Color hexColor(String? s, Color fallback) {
  final h = (s ?? '').replaceAll('#', '').trim();
  if (h.length != 6) return fallback;
  final v = int.tryParse(h, radix: 16);
  return v == null ? fallback : Color(0xFF000000 | v);
}

String fillVars(String s, String company) =>
    s.replaceAllMapped(RegExp(r'\{\{\s*([a-z_]+)\s*\}\}'), (m) => m[1] == 'entreprise' ? company : (sampleVars[m[1]] ?? m[0]!));

/// Puces d'insertion de variables de personnalisation.
class VarsBar extends StatelessWidget {
  const VarsBar({super.key, required this.onInsert, this.vars = const ['prenom', 'nom_complet', 'societe', 'entreprise']});

  final void Function(String) onInsert;
  final List<String> vars;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(tr('Insérer :'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
        for (final v in vars) ActionChip(visualDensity: VisualDensity.compact, label: Text(tr('{{$v}}'), style: const TextStyle(fontSize: 12)), onPressed: () => onInsert(v)),
      ]);
}

void insertVar(TextEditingController c, String v) {
  final sel = c.selection;
  final at = sel.isValid ? sel.start : c.text.length;
  c.text = c.text.replaceRange(at, sel.isValid ? sel.end : at, '{{$v}}');
  c.selection = TextSelection.collapsed(offset: at + v.length + 4);
}

/// Petite carte indicateur.
class MkKpi extends StatelessWidget {
  const MkKpi(this.label, this.value, this.icon, {super.key, this.color = YColors.blue, this.width = 200});

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Icon(icon, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr(value), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  Text(tr(label), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// Couleur de chaque canal (pastilles, avatars, compteurs).
const mkChannelColors = {'email': Color(0xFF3B82F6), 'sms': Color(0xFFF59E0B), 'whatsapp': Color(0xFF25D366)};

/// Pastille ronde colorée du canal.
class MkChannelAvatar extends StatelessWidget {
  const MkChannelAvatar(this.channel, {super.key, this.size = 42});

  final String? channel;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = mkChannelColors[channel] ?? YColors.blue;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.withValues(alpha: .14), borderRadius: BorderRadius.circular(size * .32)),
      child: Icon(channelIcons[channel] ?? Icons.campaign_outlined, color: c, size: size * .52),
    );
  }
}

/// Puce de filtre façon YoChat (arrondie, compteur).
class MkPill extends StatelessWidget {
  const MkPill({super.key, required this.label, required this.selected, required this.onTap, this.count, this.icon, this.color});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final accent = color ?? YColors.blue;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: selected ? accent : (dark ? Colors.white.withValues(alpha: .06) : Colors.white),
      shape: StadiumBorder(side: BorderSide(color: selected ? accent : Theme.of(context).dividerColor.withValues(alpha: .7))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 16, color: selected ? Colors.white : accent), const SizedBox(width: 6)],
            Text(tr(label), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: selected ? Colors.white : null)),
            if (count != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(color: selected ? Colors.white.withValues(alpha: .25) : accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(99)),
                child: Text('$count', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: selected ? Colors.white : accent)),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Destinataires d'un envoi d'essai : saisie avec suggestions (collègues et contacts qui correspondent),
/// plusieurs destinataires à la fois (20 au plus) et « Ajouter des collègues » en un clic.
/// Renvoie les destinataires choisis, séparés par des virgules (null si annulé).
Future<String?> pickTestRecipients(BuildContext context, {required String channel, String? subtitle}) async {
  final api = context.read<Session>().api;
  final email = channel == 'email';
  final key = email ? 'mk_test_email' : 'mk_test_phone';
  final me = context.read<Session>().user;
  final last = '${LocalDb.state().get(key) ?? (email ? me['email'] : me['phone']) ?? ''}';
  final picked = <String>[for (final x in last.split(',')) if (x.trim().isNotEmpty) x.trim()];
  final input = TextEditingController();
  var suggestions = <Map<String, dynamic>>[];
  var colleagues = <Map<String, dynamic>>[];
  Timer? debounce;
  try {
    colleagues = [for (final x in (mkMap(await api.get('marketing/test-suggestions', query: {'channel': channel}))['data'] as List? ?? const [])) mkMap(x)];
  } catch (_) {}
  if (!context.mounted) return null;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(builder: (d, set) {
      void add(String v) {
        for (final p in v.split(RegExp(r'[,;\s]+'))) {
          final t = p.trim();
          if (t.isNotEmpty && !picked.contains(t) && picked.length < 20) picked.add(t);
        }
        input.clear();
        set(() => suggestions = []);
      }

      void search(String q) {
        debounce?.cancel();
        if (q.trim().length < 2) return set(() => suggestions = []);
        debounce = Timer(const Duration(milliseconds: 250), () async {
          try {
            final r = mkMap(await api.get('marketing/test-suggestions', query: {'channel': channel, 'q': q.trim()}));
            set(() => suggestions = [for (final x in (r['data'] as List? ?? const [])) if (!picked.contains(mkMap(x)['to'])) mkMap(x)]);
          } catch (_) {}
        });
      }

      final hint = Theme.of(d).hintColor;
      return YAlertDialog(
        icon: const Icon(Icons.send_rounded),
        title: Text(tr('Envoyer un essai')),
        subtitle: subtitle ?? tr(email ? 'Objet précédé de [TEST], variables remplies avec un exemple (Awa Koné).' : 'Variables remplies avec un exemple (Awa Koné).'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (picked.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final p in picked) InputChip(label: Text(p), onDeleted: () => set(() => picked.remove(p)), visualDensity: VisualDensity.compact),
                ]),
              ),
            TextField(
              controller: input,
              autofocus: true,
              keyboardType: email ? TextInputType.emailAddress : TextInputType.phone,
              decoration: InputDecoration(
                labelText: tr(email ? 'Ajouter une adresse e-mail' : 'Ajouter un numéro'),
                hintText: tr('Tapez les premières lettres : nom, e-mail…'),
                prefixIcon: Icon(email ? Icons.alternate_email : Icons.phone_outlined),
                suffixIcon: IconButton(tooltip: tr('Ajouter'), onPressed: () => add(input.text), icon: const Icon(Icons.add_circle_outline)),
              ),
              onChanged: search,
              onSubmitted: (v) => v.trim().isEmpty ? Navigator.pop(d, picked.isNotEmpty) : add(v),
            ),
            if (suggestions.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 6),
                constraints: const BoxConstraints(maxHeight: 220),
                decoration: BoxDecoration(border: Border.all(color: Theme.of(d).dividerColor), borderRadius: BorderRadius.circular(12)),
                child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
                  for (final s in suggestions)
                    ListTile(
                      dense: true,
                      leading: Icon(s['colleague'] == true ? Icons.badge_outlined : Icons.person_outline, size: 20),
                      title: Text('${s['name'] ?? ''}'.isEmpty ? '${s['to']}' : '${s['name']}'),
                      subtitle: Text('${s['to']}${s['colleague'] == true ? ' · ${tr('collègue')}' : ''}'),
                      onTap: () => add('${s['to']}'),
                    ),
                ]),
              ),
            if (colleagues.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(children: [
                Text(tr('Collègues'), style: const TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton(
                  onPressed: () => set(() {
                    for (final c in colleagues) {
                      if (!picked.contains(c['to']) && picked.length < 20) picked.add('${c['to']}');
                    }
                  }),
                  child: Text(tr('Tous (${colleagues.length > 20 ? 20 : colleagues.length})')),
                ),
              ]),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final c in colleagues.take(24))
                  FilterChip(
                    visualDensity: VisualDensity.compact,
                    avatar: CircleAvatar(child: Text('${c['name']}'.isEmpty ? '?' : '${c['name']}'[0].toUpperCase(), style: const TextStyle(fontSize: 11))),
                    label: Text('${c['name']}'),
                    tooltip: '${c['to']}',
                    selected: picked.contains(c['to']),
                    onSelected: (v) => set(() => v ? (picked.length < 20 ? picked.add('${c['to']}') : null) : picked.remove(c['to'])),
                  ),
              ]),
            ],
            const SizedBox(height: 6),
            Text(tr('${picked.length} destinataire${picked.length > 1 ? 's' : ''} · 20 au plus'), style: TextStyle(fontSize: 12, color: hint)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
          FilledButton.icon(
            onPressed: () {
              if (input.text.trim().isNotEmpty) add(input.text);
              if (picked.isNotEmpty) Navigator.pop(d, true);
            },
            icon: const Icon(Icons.send_rounded, size: 18),
            label: Text(tr(picked.length > 1 ? 'Envoyer à ${picked.length}' : 'Envoyer l\'essai')),
          ),
        ],
      );
    }),
  );
  debounce?.cancel();
  if (ok != true || picked.isEmpty) return null;
  LocalDb.state().put(key, picked.join(','));
  return picked.join(',');
}

/// Message après un essai : envoyé à N, et les éventuels échecs.
String testSentMessage(Map<String, dynamic> r, String to) {
  final n = (r['sent'] as num?)?.toInt() ?? to.split(',').length;
  final failed = (r['failed'] as List?) ?? const [];
  return tr('Essai envoyé à $n destinataire${n > 1 ? 's' : ''}.${failed.isNotEmpty ? ' Échec : ${failed.join(' · ')}' : ''}');
}
