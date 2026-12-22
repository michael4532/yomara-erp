import 'dart:async';

import 'package:http/http.dart' as http;

/// Windows, macOS, Linux, mobile : le corps part par morceaux de 64 Ko, on compte ce qui est écrit.
Future<http.Response> sendWithProgress(Uri uri, Map<String, String> headers, List<int> body, void Function(int sent, int total) onProgress) async {
  final req = http.StreamedRequest('POST', uri)
    ..headers.addAll(headers)
    ..contentLength = body.length;
  final client = http.Client();
  try {
    final done = client.send(req);
    const chunk = 64 * 1024;
    for (var i = 0; i < body.length; i += chunk) {
      final end = i + chunk > body.length ? body.length : i + chunk;
      req.sink.add(body.sublist(i, end));
      onProgress(end, body.length);
      await Future<void>.delayed(Duration.zero);
    }
    await req.sink.close();
    return await http.Response.fromStream(await done);
  } finally {
    client.close();
  }
}
