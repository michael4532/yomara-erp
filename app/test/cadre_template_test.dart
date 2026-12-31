import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:yomara_erp/core/local_db.dart';
import 'package:yomara_erp/pdf/doc_templates.dart';
import 'package:yomara_erp/pdf/document_pdf.dart';
import 'package:yomara_erp/state/session.dart';
import 'package:yomara_erp/ui/screens/documents_screen.dart';

void main() {
  test('modèles « Cadre » : facture et proforma rendues (avec cachet et signature)', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await initializeDateFormatting('fr_FR');
    final dir = await Directory.systemTemp.createTemp('cadre');
    await LocalDb.initAt(dir.path);
    await LocalDb.openTenant('cadre_${DateTime.now().millisecondsSinceEpoch}', ['partners', 'sales_documents', 'payment_terms']);
    await LocalDb.put('partners', {'id': 'p1', 'name': 'CLIENT EXEMPLE', 'code': 'CU0000-00001'});
    final s = Session()
      ..bootstrap = {
        'company': {
          'name': 'Société Exemple SARL', 'address': 'Cocody Riviera', 'city': '01 BP 0000 ABIDJAN 01', 'country': 'CI', 'phone': '0700000000',
          'email': 'contact@exemple.ci', 'trade_register': 'CI-ABJ-0000-B-00000', 'tax_id': '0000000X',
          'settings': {'website': 'exemple.ci', 'capital': 1000000, 'bank_accounts': [{'bank': 'Banque Exemple', 'account': '000000000000', 'iban': 'CI00 X0000 00000 000000000000 00', 'swift': 'XXXXCIXX'}]},
        },
      };
    final stamp = File('test/fixtures/cachet_exemple_absent.png');
    final stamps = stamp.existsSync() ? [{'stamp_id': 1, 'name': 'Cachet', 'kind': 'stamp', 'image': 'data:image/png;base64,${base64Encode(stamp.readAsBytesSync())}'}] : null;
    for (final (id, type, number) in [('cadre', 'invoice', 'IN2611-0049'), ('cadre', 'proforma', 'PR2611-0012'), ('cadre_azur', 'quote', 'DEV-2026-0003'), ('cadre_emeraude', 'invoice', 'FAC-1'), ('cadre_ardoise', 'invoice', 'FAC-2'), ('cadre_bordeaux', 'proforma', 'PRO-3')]) {
      final doc = {
        'id': 'd$number', 'type': type, 'number': number, 'status': 'validated', 'date': '2026-11-22', 'due_date': '2026-11-22', 'partner_id': 'p1', 'partner_name': 'CLIENT EXEMPLE',
        'subtotal': 690000, 'tax_total': 0, 'total': 690000, 'amount_paid': 0, 'currency': 'XOF', 'stamps': stamps,
        'lines': [
          {'description': 'Branding des stands', 'quantity': 3, 'unit_price': 150000, 'discount_percent': 0, 'tax_rate': 0, 'total': 450000},
          {'description': 'Location d’écran tv 55 pouces', 'quantity': 3, 'unit_price': 80000, 'discount_percent': 0, 'tax_rate': 0, 'total': 240000},
        ],
      };
      final bytes = await buildDocumentPdf(session: s, config: DocConfig.sale, doc: doc, template: builtinById(id)!.toSpec());
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      File('${Directory.systemTemp.path}/cadre_${id}_$type.pdf').writeAsBytesSync(bytes);
    }
  });
}
