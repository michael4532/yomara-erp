import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:flutter_quill_delta_from_html/flutter_quill_delta_from_html.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('message transféré inséré dans la zone de saisie', () {
    final doc = Document()..insert(0, 'Bonjour Armel,\n');
    const quote = '<br><br><div style="color:#5B6B85">---------- Message transféré ----------<br><b>De :</b> TikTok &lt;no-reply@tiktok.com&gt;</div><br><table><tr><td><p>Hassan a publié</p></td></tr></table><img src="https://x/a.png">';
    final delta = HtmlToDelta().convert(quote);
    doc.compose((Delta()..retain(doc.length - 1)).concat(delta), ChangeSource.local);
    final text = doc.toPlainText();
    expect(text, contains('Bonjour Armel'));
    expect(text, contains('Message transféré'));
    expect(text, contains('Hassan a publié'));
  });
}
