import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

/// Navigateur : XMLHttpRequest, le seul moyen d'avoir la vraie progression de l'envoi.
Future<http.Response> sendWithProgress(Uri uri, Map<String, String> headers, List<int> body, void Function(int sent, int total) onProgress) {
  final c = Completer<http.Response>();
  final xhr = web.XMLHttpRequest()
    ..open('POST', uri.toString())
    ..responseType = 'arraybuffer';
  headers.forEach((k, v) {
    if (k.toLowerCase() != 'content-length') xhr.setRequestHeader(k, v);
  });
  xhr.upload.onprogress = ((web.ProgressEvent e) {
    if (e.lengthComputable) onProgress(e.loaded, e.total);
  }).toJS;
  xhr.onload = ((web.Event _) {
    final buf = xhr.response;
    final bytes = buf == null ? Uint8List(0) : (buf as JSArrayBuffer).toDart.asUint8List();
    final h = <String, String>{};
    for (final line in xhr.getAllResponseHeaders().split('\r\n')) {
      final i = line.indexOf(':');
      if (i > 0) h[line.substring(0, i).trim().toLowerCase()] = line.substring(i + 1).trim();
    }
    c.complete(http.Response.bytes(bytes, xhr.status, headers: h));
  }).toJS;
  xhr.onerror = ((web.Event _) => c.completeError(http.ClientException('Connexion impossible', uri))).toJS;
  xhr.send((body is Uint8List ? body : Uint8List.fromList(body)).toJS);
  return c.future;
}
