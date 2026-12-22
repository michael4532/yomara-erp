import 'package:flutter/material.dart';

import '../../i18n/i18n.dart';

/// Panneau d'envoi en bas à droite, façon Google Drive : un fichier par ligne avec sa progression.
class UploadItem {
  UploadItem(this.name, this.size);
  final String name;
  final int size;
  double progress = 0; // 0..1
  String? error;
  bool done = false;
}

class UploadTray extends ChangeNotifier {
  UploadTray._();
  static final instance = UploadTray._();

  final items = <UploadItem>[];
  bool collapsed = false;
  OverlayEntry? _entry;

  bool get busy => items.any((i) => !i.done && i.error == null);

  /// Ajoute des fichiers au panneau (et l'affiche).
  List<UploadItem> add(BuildContext context, List<(String, int)> files) {
    if (!busy) items.clear();
    final added = [for (final (n, s) in files) UploadItem(n, s)];
    items.addAll(added);
    collapsed = false;
    if (_entry == null) {
      _entry = OverlayEntry(builder: (_) => const _TrayView());
      Overlay.of(context, rootOverlay: true).insert(_entry!);
    }
    notifyListeners();
    return added;
  }

  void update() => notifyListeners();

  void close() {
    _entry?.remove();
    _entry = null;
    items.clear();
  }

  void toggle() {
    collapsed = !collapsed;
    notifyListeners();
  }
}

String _size(num b) => b < 1024 * 1024 ? '${(b / 1024).toStringAsFixed(0)} Ko' : '${(b / 1024 / 1024).toStringAsFixed(1)} Mo';

IconData _icon(String name) {
  final e = name.split('.').last.toLowerCase();
  if (e == 'pdf') return Icons.picture_as_pdf;
  if (['doc', 'docx', 'odt', 'txt'].contains(e)) return Icons.description;
  if (['xls', 'xlsx', 'csv', 'ods'].contains(e)) return Icons.table_chart;
  if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'].contains(e)) return Icons.image;
  if (['mp4', 'mov', 'avi', 'mkv'].contains(e)) return Icons.movie;
  return Icons.insert_drive_file;
}

class _TrayView extends StatelessWidget {
  const _TrayView();

  @override
  Widget build(BuildContext context) {
    final t = UploadTray.instance;
    return ListenableBuilder(
      listenable: t,
      builder: (context, _) {
        if (t.items.isEmpty) return const SizedBox.shrink();
        final pending = t.items.where((i) => !i.done && i.error == null).length;
        final failed = t.items.where((i) => i.error != null).length;
        final title = pending > 0
            ? 'Envoi de $pending élément${pending > 1 ? 's' : ''}…'
            : failed > 0
                ? '${t.items.length - failed} envoyé(s), $failed en échec'
                : '${t.items.length} envoi${t.items.length > 1 ? 's' : ''} terminé${t.items.length > 1 ? 's' : ''}';
        final w = MediaQuery.sizeOf(context).width;
        return Positioned(
          right: 20,
          bottom: 20,
          width: w < 420 ? w - 40 : 360,
          child: Material(
            elevation: 12,
            shadowColor: Colors.black38,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            color: Theme.of(context).colorScheme.surface,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                color: const Color(0xFF081430),
                padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                child: Row(children: [
                  Expanded(child: Text(tr(title), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
                  IconButton(tooltip: tr(t.collapsed ? 'Agrandir' : 'Réduire'), onPressed: t.toggle, icon: Icon(t.collapsed ? Icons.expand_less : Icons.expand_more, color: Colors.white)),
                  if (pending == 0) IconButton(tooltip: tr('Fermer'), onPressed: t.close, icon: const Icon(Icons.close, color: Colors.white)),
                ]),
              ),
              if (!t.collapsed)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
                    for (final i in t.items)
                      ListTile(
                        dense: true,
                        leading: Icon(_icon(i.name), color: const Color(0xFF1D4ED8)),
                        title: Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: i.error != null
                            ? Text(i.error!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.red, fontSize: 12))
                            : i.done
                                ? Text(tr(_size(i.size)), style: const TextStyle(fontSize: 12))
                                : Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: i.progress == 0 ? null : i.progress, minHeight: 5)),
                                  ),
                        trailing: i.error != null
                            ? const Icon(Icons.error, color: Colors.red)
                            : i.done
                                ? const Icon(Icons.check_circle, color: Color(0xFF16A34A))
                                : SizedBox(width: 40, child: Text('${(i.progress * 100).round()} %', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                      ),
                  ]),
                ),
            ]),
          ),
        );
      },
    );
  }
}
