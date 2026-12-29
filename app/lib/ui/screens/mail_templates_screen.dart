import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/json.dart';
import '../../state/session.dart';
import '../../i18n/i18n.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mail_html.dart';
import '../navigation.dart' show UiPrefs;

/// Modèles d'e-mails : texte des envois de documents (factures, devis…) et de la bienvenue des employés.
/// [admin] : modèles par défaut de toutes les sociétés (super admin) ; sinon, ceux de la société.
class MailTemplatesScreen extends StatefulWidget {
  const MailTemplatesScreen({super.key, this.admin = false});

  final bool admin;

  @override
  State<MailTemplatesScreen> createState() => _MailTemplatesScreenState();
}

class _MailTemplatesScreenState extends State<MailTemplatesScreen> {
  List<Map<String, dynamic>>? _rows;
  Object? _error;
  bool _grid = UiPrefs.flag('mailtpl_grid', fallback: true);

  Future<void> _open(Map<String, dynamic> r) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _TemplateEditor(row: r, base: _base)));
    if (changed == true) _load();
  }

  String get _base => widget.admin ? 'admin/mail-templates' : 'mail-templates';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get(_base);
      if (mounted) setState(() => (_rows = (r['data'] as List).map(asMap).toList(), _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final body = _error != null
        ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(errorText(_error!))))
        : rows == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
                PageHeader(
                  title: tr('Modèles d\'e-mails'),
                  subtitle: widget.admin
                      ? 'Texte par défaut de toutes les sociétés. Chaque société peut ensuite adapter le sien (Paramètres › Modèles d\'e-mails).'
                      : 'Le texte proposé quand vous envoyez une facture, un devis… et l\'e-mail reçu par chaque nouvel employé. Mise en page avec votre logo.',
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(visualDensity: VisualDensity.compact),
                    segments: [
                      ButtonSegment(value: false, icon: Tooltip(message: tr('Liste'), child: const Icon(Icons.view_list_rounded, size: 20))),
                      ButtonSegment(value: true, icon: Tooltip(message: tr('Grille avec aperçus'), child: const Icon(Icons.grid_view_rounded, size: 19))),
                    ],
                    selected: {_grid},
                    onSelectionChanged: (v) {
                      setState(() => _grid = v.first);
                      UiPrefs.setFlag('mailtpl_grid', _grid);
                    },
                  ),
                ),
                for (final g in rows.map((r) => '${r['group']}').toSet()) ...[
                  Padding(padding: const EdgeInsets.fromLTRB(4, 14, 4, 8), child: Text(tr(g), style: const TextStyle(fontWeight: FontWeight.w700, color: YColors.muted))),
                  if (_grid)
                    LayoutBuilder(builder: (context, c) {
                      final cols = (c.maxWidth / 330).floor().clamp(1, 5);
                      const gap = 14.0;
                      final w = (c.maxWidth - gap * (cols - 1)) / cols;
                      return Wrap(spacing: gap, runSpacing: gap, children: [
                        for (final r in rows.where((r) => r['group'] == g)) SizedBox(width: w, child: _TemplateCard(row: r, onTap: () => _open(r))),
                      ]);
                    })
                  else
                    for (final r in rows.where((r) => r['group'] == g))
                      Card(
                        child: ListTile(
                          leading: Icon(_iconFor(r), color: YColors.blue),
                          title: Text(tr('${r['label']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(verbatim('${r['subject']}'), maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (r['customized'] == true) StatusChip(tr('Personnalisé'), color: YColors.success),
                            const Icon(Icons.chevron_right),
                          ]),
                          onTap: () => _open(r),
                        ),
                      ),
                ],
              ]);
    return Scaffold(appBar: AppBar(title: Text(tr('Modèles d\'e-mails'))), body: body);
  }
}

IconData _iconFor(Map r) => r['key'] == 'employee_welcome' ? Icons.waving_hand_outlined : r['key'] == 'payment_received' ? Icons.verified_outlined : Icons.description_outlined;

/// Aperçu d'un modèle en miniature : un e-mail avec l'en-tête de la société, l'objet et le début du message
/// (les variables {…} surlignées), sans charger de page HTML pour chaque modèle.
class _TemplateCard extends StatelessWidget {
  const _TemplateCard({required this.row, required this.onTap});

  final Map<String, dynamic> row;
  final VoidCallback onTap;

  List<InlineSpan> _spans(String text, TextStyle base, Color accent) {
    final out = <InlineSpan>[];
    final re = RegExp(r'\{([a-z_]+)\}');
    var i = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > i) out.add(TextSpan(text: text.substring(i, m.start), style: base));
      out.add(TextSpan(text: m.group(1)!.replaceAll('_', ' '), style: base.copyWith(color: accent, fontWeight: FontWeight.w700, backgroundColor: accent.withValues(alpha: .10))));
      i = m.end;
    }
    if (i < text.length) out.add(TextSpan(text: text.substring(i), style: base));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    final company = '${s.bootstrap?['company']?['name'] ?? 'Votre société'}';
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hint = Theme.of(context).hintColor;
    const accent = YColors.blue;
    final body = '${row['body'] ?? ''}'.trim();
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .6))),
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Miniature de l'e-mail
          Container(
            height: 210,
            color: dark ? const Color(0xFF1B2333) : const Color(0xFFEEF2F8),
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
              child: Container(
                color: dark ? const Color(0xFF111827) : Colors.white,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    color: accent,
                    child: Row(children: [
                      Container(
                        width: 20,
                        height: 20,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(5)),
                        child: Text(company.isEmpty ? 'Y' : company.characters.first.toUpperCase(), style: const TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 11)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(verbatim(company), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11.5))),
                    ]),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text.rich(TextSpan(children: _spans('${row['subject'] ?? ''}', TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: dark ? Colors.white : const Color(0xFF0F172A)), accent)),
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 6),
                        Expanded(
                          child: ShaderMask(
                            shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black, Colors.black, Colors.transparent], stops: [0, .7, 1]).createShader(r),
                            blendMode: BlendMode.dstIn,
                            child: Text.rich(TextSpan(children: _spans(body, TextStyle(fontSize: 11, height: 1.4, color: dark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)), accent)), overflow: TextOverflow.clip),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(children: [
              Icon(_iconFor(row), color: accent, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(tr('${row['label']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
              if (row['customized'] == true) StatusChip(tr('Personnalisé'), color: YColors.success) else Text(tr('Par défaut'), style: TextStyle(fontSize: 12, color: hint)),
              const Icon(Icons.chevron_right, size: 18),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _TemplateEditor extends StatefulWidget {
  const _TemplateEditor({required this.row, required this.base});

  final Map<String, dynamic> row;
  final String base;

  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor> {
  late final _subject = TextEditingController(text: '${widget.row['subject']}');
  late final _body = TextEditingController(text: '${widget.row['body']}');
  String? _html;
  bool _busy = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _preview();
    _subject.addListener(_schedule);
    _body.addListener(_schedule);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _subject.dispose();
    _body.dispose();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _preview);
  }

  Future<void> _preview() async {
    try {
      final r = await context.read<Session>().api.post('${widget.base}/preview', {'key': widget.row['key'], 'subject': _subject.text, 'body': _body.text});
      if (mounted) setState(() => _html = '${asMap(r['data'])['html']}');
    } catch (_) {}
  }

  void _insert(String v) {
    final t = _body.text;
    final sel = _body.selection;
    final at = sel.isValid ? sel.start : t.length;
    final end = sel.isValid ? sel.end : t.length;
    _body.value = TextEditingValue(text: t.replaceRange(at, end, '{$v}'), selection: TextSelection.collapsed(offset: at + v.length + 2));
  }

  Future<void> _save({bool reset = false}) async {
    setState(() => _busy = true);
    try {
      await context.read<Session>().api.put(widget.base, {
        'templates': {
          widget.row['key']: reset ? {'reset': true} : {'subject': _subject.text.trim(), 'body': _body.text.trim()},
        },
      });
      if (mounted) {
        toast(context, tr(reset ? 'Modèle par défaut rétabli.' : 'Modèle enregistré.'));
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vars = (widget.row['vars'] as List? ?? const []).map((e) => '$e').toList();
    final form = ListView(padding: const EdgeInsets.all(16), children: [
      Field(label: tr('Objet'), child: TextField(controller: _subject)),
      Field(label: tr('Message'), child: TextField(controller: _body, maxLines: null, minLines: 10, keyboardType: TextInputType.multiline)),
      Text(tr('Variables : touchez pour insérer à l\'endroit du curseur'), style: const TextStyle(color: YColors.muted, fontSize: 12.5)),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: [for (final v in vars) ActionChip(label: Text('{$v}'), onPressed: () => _insert(v))]),
      const SizedBox(height: 18),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(onPressed: _busy ? null : _save, icon: const Icon(Icons.save_outlined), label: Text(tr('Enregistrer'))),
        if (widget.row['customized'] == true)
          OutlinedButton.icon(onPressed: _busy ? null : () => _save(reset: true), icon: const Icon(Icons.restart_alt), label: Text(tr('Rétablir le modèle par défaut'))),
      ]),
    ]);
    final preview = Container(
      color: const Color(0xFFEEF2F8),
      child: _html == null ? const Center(child: CircularProgressIndicator()) : MailHtml(key: ValueKey(_html.hashCode), html: _html!),
    );
    return Scaffold(
      appBar: AppBar(title: Text(tr('${widget.row['label']}'))),
      body: LayoutBuilder(builder: (c, k) {
        if (k.maxWidth >= 900) return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: form), Expanded(child: preview)]);
        return DefaultTabController(
          length: 2,
          child: Column(children: [
            TabBar(tabs: [Tab(text: tr('Modifier')), Tab(text: tr('Aperçu'))]),
            Expanded(child: TabBarView(children: [form, preview])),
          ]),
        );
      }),
    );
  }
}
