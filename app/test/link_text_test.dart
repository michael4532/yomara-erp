import 'package:flutter_test/flutter_test.dart';
import 'package:yomara_erp/ui/widgets/link_text.dart';

void main() {
  test('détecte les liens, www et e-mails sans la ponctuation finale', () {
    final p = splitLinks('Voir https://erp.yomaratechnologies.com/app. Ou www.nsi.ci, écrire à info@nsi.ci !');
    final links = p.where((e) => e.$2 != null).map((e) => '${e.$1}|${e.$2}').toList();
    expect(links, ['https://erp.yomaratechnologies.com/app|https://erp.yomaratechnologies.com/app', 'www.nsi.ci|https://www.nsi.ci', 'info@nsi.ci|mailto:info@nsi.ci']);
    expect(p.map((e) => e.$1).join(), 'Voir https://erp.yomaratechnologies.com/app. Ou www.nsi.ci, écrire à info@nsi.ci !');
  });
  test('refuse les schémas dangereux', () {
    expect(splitLinks('javascript:alert(1) file:///etc').every((e) => e.$2 == null), isTrue);
  });
}
