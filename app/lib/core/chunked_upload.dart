import 'dart:typed_data';

import 'api_client.dart';
import 'json.dart';

/// Au-delà de 20 Mo : envoi par morceaux de 4 Mo, repris automatiquement après une coupure (jusqu'à 2 Go).
const chunkThreshold = 20 * 1024 * 1024;

/// Envoi par morceaux : [init] ouvre l'envoi, chaque morceau part vers `$base/{id}`, puis `$base/{id}/complete`.
/// Renvoie la réponse de la fin d'envoi (document ou message créé).
Future<Map<String, dynamic>> chunkedUpload(ApiClient api, {required String init, required Map<String, dynamic> fields, required String base, required int size,
    required Future<Uint8List> Function(int start, int end) read, void Function(double progress)? onProgress}) async {
  final r0 = asMap(await api.post(init, {...fields, 'size': size}..removeWhere((_, v) => v == null)));
  final id = '${r0['id']}';
  final chunk = (r0['chunk'] as num?)?.toInt() ?? 4 * 1024 * 1024;
  var offset = 0, fails = 0;
  while (offset < size) {
    final end = offset + chunk > size ? size : offset + chunk;
    try {
      final bytes = await read(offset, end);
      final from = offset;
      final r = asMap(await api.uploadFormProgress('$base/$id', {'offset': offset}, 'chunk', bytes, 'chunk', (sent, total) {
        onProgress?.call(((from + (total == 0 ? 0 : sent / total * (end - from))) / size).clamp(0, .99));
      }));
      offset = (r['received'] as num?)?.toInt() ?? end;
      fails = 0;
    } on ApiException catch (e) {
      // Morceau manquant ou déjà reçu : on reprend à la position connue du serveur
      final got = e.status == 409 ? (asMap(e.body)['received'] as num?)?.toInt() : null;
      if (got != null) {
        offset = got;
        continue;
      }
      if (e.status != null && e.status! < 500 && e.status != 408 && e.status != 429) rethrow;
      if (++fails > 8) rethrow;
      await Future.delayed(Duration(seconds: 2 * fails)); // réseau coupé : nouvel essai, sans repartir de zéro
    }
  }
  onProgress?.call(.995);
  return asMap(await api.post('$base/$id/complete', {}));
}
