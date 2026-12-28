import 'package:flutter/material.dart';

import '../../i18n/i18n.dart';

/// Liste déroulante de l'application : identique à DropdownButtonFormField pour les listes courtes ;
/// au-delà de [searchAbove] choix, elle ouvre une fenêtre avec une barre de recherche.
class YDropdown<T> extends StatefulWidget {
  const YDropdown({
    super.key,
    required this.items,
    required this.onChanged,
    this.initialValue,
    this.value,
    this.isExpanded = false,
    this.isDense = true,
    this.decoration,
    this.hint,
    this.searchAbove = 8,
  });

  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final T? initialValue;
  final T? value;
  final bool isExpanded, isDense;
  final InputDecoration? decoration;
  final Widget? hint;
  final int searchAbove;

  @override
  State<YDropdown<T>> createState() => _YDropdownState<T>();
}

/// Texte d'un choix, pour la recherche : lu dans les Text du widget.
String dropdownItemText(Widget? w) {
  if (w == null) return '';
  if (w is Text) return w.data ?? w.textSpan?.toPlainText() ?? '';
  if (w is RichText) return w.text.toPlainText();
  if (w is Flex) return w.children.map(dropdownItemText).where((t) => t.isNotEmpty).join(' ');
  if (w is Wrap) return w.children.map(dropdownItemText).where((t) => t.isNotEmpty).join(' ');
  if (w is Stack) return w.children.map(dropdownItemText).where((t) => t.isNotEmpty).join(' ');
  if (w is SingleChildRenderObjectWidget) return dropdownItemText(w.child);
  if (w is ProxyWidget) return dropdownItemText(w.child);
  if (w is ListTile) return [dropdownItemText(w.title), dropdownItemText(w.subtitle)].where((t) => t.isNotEmpty).join(' ');
  if (w is Container) return dropdownItemText(w.child);
  if (w is Tooltip) return dropdownItemText(w.child);
  return '';
}

String _fold(String s) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString();
}

class _YDropdownState<T> extends State<YDropdown<T>> {
  late T? _value = widget.value ?? widget.initialValue;

  @override
  void didUpdateWidget(covariant YDropdown<T> old) {
    super.didUpdateWidget(old);
    if (widget.value != null || (old.value != null && widget.value == null)) _value = widget.value;
  }

  List<DropdownMenuItem<T>> get _items => widget.items ?? const [];

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items.length <= widget.searchAbove) {
      return DropdownButtonFormField<T>(
        key: ValueKey(_value),
        initialValue: items.any((i) => i.value == _value) ? _value : null,
        items: widget.items,
        isExpanded: widget.isExpanded,
        isDense: widget.isDense,
        decoration: widget.decoration ?? const InputDecoration(),
        hint: widget.hint,
        onChanged: widget.onChanged == null
            ? null
            : (v) {
                setState(() => _value = v);
                widget.onChanged!(v);
              },
      );
    }
    final enabled = widget.onChanged != null;
    final selected = items.where((i) => i.value == _value).firstOrNull;
    final deco = (widget.decoration ?? const InputDecoration()).copyWith(
      isDense: widget.isDense,
      suffixIcon: const Icon(Icons.arrow_drop_down),
      enabled: enabled,
    );
    final shown = selected == null
        ? DefaultTextStyle.merge(style: TextStyle(color: Theme.of(context).hintColor), child: widget.hint ?? const Text(''))
        : DefaultTextStyle.merge(maxLines: 1, overflow: TextOverflow.ellipsis, child: selected.child);
    return InkWell(
      onTap: enabled ? _open : null,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: deco,
        isEmpty: selected == null && widget.hint == null,
        child: Align(alignment: AlignmentDirectional.centerStart, child: shown),
      ),
    );
  }

  Future<void> _open() async {
    final picked = await showDialog<_Pick<T>>(
      context: context,
      builder: (_) => _SearchDialog<T>(items: _items, selected: _value, title: widget.decoration?.labelText),
    );
    if (picked == null || !mounted) return;
    setState(() => _value = picked.value);
    widget.onChanged?.call(picked.value);
  }
}

class _Pick<T> {
  const _Pick(this.value);
  final T? value;
}

class _SearchDialog<T> extends StatefulWidget {
  const _SearchDialog({required this.items, required this.selected, this.title});
  final List<DropdownMenuItem<T>> items;
  final T? selected;
  final String? title;

  @override
  State<_SearchDialog<T>> createState() => _SearchDialogState<T>();
}

class _SearchDialogState<T> extends State<_SearchDialog<T>> {
  final _q = TextEditingController();
  late final _texts = [for (final i in widget.items) _fold(dropdownItemText(i.child))];
  int _active = 0;

  List<int> get _matches {
    final words = _fold(_q.text.trim()).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    return [
      for (var i = 0; i < widget.items.length; i++)
        if (words.every((w) => _texts[i].contains(w))) i,
    ];
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _choose(DropdownMenuItem<T> it) {
    if (!it.enabled) return;
    it.onTap?.call();
    Navigator.pop(context, _Pick<T>(it.value));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final m = _matches;
    if (_active >= m.length) _active = 0;
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      alignment: Alignment.topCenter, // reste en place pendant que la liste se filtre
      insetPadding: EdgeInsets.fromLTRB(size.width < 600 ? 12 : 40, size.height < 700 ? 24 : 90, size.width < 600 ? 12 : 40, 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 520, maxHeight: size.height * 0.75),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: _q,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                hintText: tr(widget.title == null || widget.title!.isEmpty ? 'Rechercher…' : 'Rechercher : ${widget.title}'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _q.text.isEmpty ? null : IconButton(tooltip: tr('Effacer'), icon: const Icon(Icons.close), onPressed: () => setState(_q.clear)),
              ),
              onChanged: (_) => setState(() => _active = 0),
              onSubmitted: (_) {
                if (m.isNotEmpty) _choose(widget.items[m[_active]]);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Text(tr('${m.length} résultat(s)'), style: TextStyle(color: t.hintColor, fontSize: 12)),
          ),
          Flexible(
            child: m.isEmpty
                ? Padding(padding: const EdgeInsets.all(24), child: Text(tr('Aucun résultat pour « ${_q.text} ».'), textAlign: TextAlign.center, style: TextStyle(color: t.hintColor)))
                : ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 8),
                    itemCount: m.length,
                    itemBuilder: (_, k) {
                      final it = widget.items[m[k]];
                      final sel = it.value == widget.selected;
                      return InkWell(
                        onTap: it.enabled ? () => _choose(it) : null,
                        child: Container(
                          color: sel ? t.colorScheme.primary.withValues(alpha: 0.08) : (k == _active && _q.text.isNotEmpty ? t.hoverColor : null),
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          child: Row(children: [
                            Expanded(child: Opacity(opacity: it.enabled ? 1 : 0.45, child: it.child)),
                            if (sel) Icon(Icons.check, size: 18, color: t.colorScheme.primary),
                          ]),
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
