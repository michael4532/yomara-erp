import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yomara_erp/ui/screens/partners_screen.dart';

void main() {
  testWidgets('Visibilité : résumé puis fenêtre de choix', (t) async {
    final users = [for (var i = 1; i <= 30; i++) <String, dynamic>{'id': i, 'name': 'Personne $i', 'role': 'Commercial'}];
    Set<int> hidden = {};
    await t.binding.setSurfaceSize(const Size(500, 900));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(builder: (c, set) => Padding(padding: const EdgeInsets.all(16), child: HiddenUsersField(users: users, hidden: hidden, onChanged: (v) => set(() => hidden = v)))))));
    expect(find.text('Visible par toute l\'équipe'), findsOneWidget);
    await t.tap(find.byType(HiddenUsersField));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Personne 1');
    await t.pumpAndSettle();
    await t.tap(find.text('Personne 12'));
    await t.tap(find.descendant(of: find.byType(CheckboxListTile), matching: find.text('Personne 1')));
    await t.pumpAndSettle();
    await t.tap(find.text('Valider'));
    await t.pumpAndSettle();
    expect(hidden, {1, 12});
    expect(find.text('Masqué à 2 personnes'), findsOneWidget);
  });
}
