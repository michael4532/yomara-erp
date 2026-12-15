import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yomara_erp/ui/screens/activite_docs.dart';

final doc = <String, dynamic>{
  'id': 1, 'title': 'RAPPORT HEBDOMADAIRE', 'subtitle': 'SELAB — Semaine du 19 au 22 octobre 2026', 'status': 'draft', 'can': {'delete': true},
  'blocks': [
    {'type': 'heading', 'text': 'TÂCHES DE LA SEMAINE', 'level': 1},
    {'type': 'bullets', 'items': ['Création du formulaire **Hackathon**', 'Résolution des connexions Outlook']},
    {'type': 'heading', 'text': 'CAMPAGNES DE COMMUNICATION', 'level': 1},
    {'type': 'table', 'columns': ['Canal', 'Personnes touchées', 'Détail'], 'rows': [['Campagne mailing', '+1 500', 'Plus de 1 500 personnes touchées'], ['Campagne WhatsApp', '+1 000', 'Plus de 1 000 personnes']], 'bold_first': true},
    {'type': 'paragraph', 'text': 'Bonne semaine à tous.'},
    {'type': 'divider'},
  ],
};

Future<void> shot(WidgetTester t, String name) async {
  final ro = t.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('cap')));
  final img = await ro.toImage(pixelRatio: 1);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  File('/tmp/claude-0/-home-claude/1961536b-a0a5-52be-885c-5773993d5b61/scratchpad/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('lecture et rédaction sans erreur de mise en page', (t) async {
    t.view.physicalSize = const Size(1200, 1000);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(MaterialApp(home: RepaintBoundary(key: const ValueKey('cap'), child: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(24), child: DocBody(doc: doc))))));
    expect(find.text('Campagne mailing'), findsOneWidget);
    await t.runAsync(() => shot(t, 'lecture'));
    await t.pumpWidget(MaterialApp(home: RepaintBoundary(key: const ValueKey('cap'), child: DocEditor(doc: doc))));
    await t.pump();
    expect(find.text('Tableau'), findsOneWidget);
    await t.runAsync(() => shot(t, 'redaction'));
    await t.tap(find.text('Tableau'));
    await t.pump();
    expect(t.takeException(), isNull);
  });
}
