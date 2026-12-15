import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yomara_erp/core/api_client.dart';

void main() {
  test('503 de l\'hébergeur : retenté seul puis réussi', () async {
    var n = 0;
    final c = MockClient((r) async => ++n < 3 ? http.Response('<html>503</html>', 503, headers: {'content-type': 'text/html'}) : http.Response('{"ok":true}', 200, headers: {'content-type': 'application/json'}));
    final r = await http.runWithClient(() => ApiClient(baseUrl: 'https://x.test').get('a'), () => c);
    expect(r['ok'], true);
    expect(n, 3);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('502 sur un POST : pas rejoué, message clair', () async {
    var n = 0;
    final c = MockClient((r) async { n++; return http.Response('<html>502</html>', 502, headers: {'content-type': 'text/html'}); });
    await expectLater(http.runWithClient(() => ApiClient(baseUrl: 'https://x.test').post('a'), () => c),
        throwsA(isA<ApiException>().having((e) => e.message, 'm', contains('surchargé'))));
    expect(n, 1);
  });

  test('503 de Laravel avec message : message affiché', () async {
    final c = MockClient((r) async => http.Response('{"message":"Plateforme pas prête"}', 503, headers: {'content-type': 'application/json'}));
    await expectLater(http.runWithClient(() => ApiClient(baseUrl: 'https://x.test').get('a'), () => c),
        throwsA(isA<ApiException>().having((e) => e.message, 'm', 'Plateforme pas prête')));
  });
}
