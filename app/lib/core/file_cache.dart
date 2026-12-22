import 'dart:collection';
import 'dart:typed_data';

/// Fichiers déjà ouverts (PDF, Word, Excel…) gardés en mémoire pendant la session : les rouvrir est instantané,
/// sans retélécharger. La clé contient l'empreinte du fichier : une nouvelle version est toujours rechargée.
class FileCache {
  static const _maxBytes = 160 * 1024 * 1024;
  static const _maxItem = 40 * 1024 * 1024;
  static final _items = LinkedHashMap<String, Uint8List>();
  static int _size = 0;

  static Uint8List? get(String key) {
    final v = _items.remove(key);
    if (v != null) _items[key] = v; // le plus récent en dernier
    return v;
  }

  static void put(String key, List<int> bytes) {
    if (bytes.length > _maxItem) return;
    final b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final old = _items.remove(key);
    if (old != null) _size -= old.length;
    _items[key] = b;
    _size += b.length;
    while (_size > _maxBytes && _items.isNotEmpty) {
      final k = _items.keys.first;
      _size -= _items.remove(k)!.length;
    }
  }

  /// Renvoie le fichier en cache, sinon le télécharge et le garde.
  static Future<List<int>> fetch(String key, Future<List<int>> Function() load) async {
    final hit = get(key);
    if (hit != null) return hit;
    final b = await load();
    put(key, b);
    return b;
  }
}
