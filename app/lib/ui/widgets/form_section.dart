import 'package:flutter/material.dart';

import '../../i18n/i18n.dart';
import '../theme.dart';

/// Bloc d'un formulaire : une icône teintée, un titre, une ligne d'aide, puis les champs.
/// Les formulaires longs (contact, événement…) se lisent par blocs au lieu d'une longue colonne.
class FormSection extends StatelessWidget {
  const FormSection({super.key, required this.icon, required this.title, required this.children, this.subtitle, this.trailing, this.color = YColors.blue});

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Color color;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final dark = t.brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      decoration: BoxDecoration(
        color: dark ? Colors.white.withValues(alpha: .03) : const Color(0xFFF8FAFD),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: dark ? Colors.white10 : const Color(0xFFE8EDF5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr(title), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(tr(subtitle!), style: TextStyle(color: t.hintColor, fontSize: 12.5))),
            ]),
          ),
          ?trailing,
        ]),
        const SizedBox(height: 14),
        ...children,
      ]),
    );
  }
}

/// Choix en pastilles avec icône (type de contact, type d'offre…), plus lisible qu'une liste déroulante courte.
class ChoicePills<T> extends StatelessWidget {
  const ChoicePills({super.key, required this.value, required this.options, required this.onChanged});

  final T value;
  final List<(T, String, IconData)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final (v, label, icon) in options)
        Material(
          color: v == value ? cs.primary : t.cardColor,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => onChanged(v),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: v == value ? cs.primary : t.dividerColor)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 17, color: v == value ? cs.onPrimary : cs.primary),
                const SizedBox(width: 7),
                Text(tr(label), style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: v == value ? cs.onPrimary : null)),
              ]),
            ),
          ),
        ),
    ]);
  }
}

/// Barre d'actions collée en bas d'un formulaire (Supprimer à gauche, Enregistrer à droite).
class FormActionBar extends StatelessWidget {
  const FormActionBar({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).dialogTheme.backgroundColor ?? Theme.of(context).colorScheme.surface,
        border: Border(top: BorderSide(color: dark ? Colors.white10 : const Color(0xFFEDF1F7))),
      ),
      child: Padding(padding: const EdgeInsets.fromLTRB(24, 12, 24, 14), child: Row(children: children)),
    );
  }
}
