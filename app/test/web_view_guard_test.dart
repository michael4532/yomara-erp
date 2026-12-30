@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;
import 'package:yomara_erp/ui/widgets/web_view_guard.dart';

void main() {
  testWidgets('Page intégrée : laisse passer les clics quand une fenêtre est ouverte par-dessus', (t) async {
    final nav = GlobalKey<NavigatorState>();
    final frame = web.HTMLIFrameElement();
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      home: Scaffold(body: Builder(builder: (c) {
        guardWebView(c, frame);
        return const SizedBox(width: 400, height: 300);
      })),
    ));
    expect(frame.style.pointerEvents, 'auto');
    showDialog(context: nav.currentContext!, builder: (d) => AlertDialog(actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Fermer'))]));
    await t.pumpAndSettle();
    expect(frame.style.pointerEvents, 'none');
    await t.tap(find.text('Fermer'));
    await t.pumpAndSettle();
    expect(frame.style.pointerEvents, 'auto');
  });
}
