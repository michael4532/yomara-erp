import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yomara_erp/ui/widgets/password_field.dart';

void main() {
  testWidgets("l'œil affiche puis masque le mot de passe", (t) async {
    final c = TextEditingController(text: 'secret123');
    await t.pumpWidget(MaterialApp(home: Scaffold(body: PasswordTextField(controller: c, decoration: const InputDecoration(labelText: 'Mot de passe')))));
    EditableText ed() => t.widget<EditableText>(find.byType(EditableText));
    expect(ed().obscureText, isTrue);
    await t.tap(find.byIcon(Icons.visibility_outlined));
    await t.pump();
    expect(ed().obscureText, isFalse);
    await t.tap(find.byIcon(Icons.visibility_off_outlined));
    await t.pump();
    expect(ed().obscureText, isTrue);
  });

  testWidgets('champ non secret : pas d’œil', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: PasswordTextField(obscureText: false))));
    expect(find.byIcon(Icons.visibility_outlined), findsNothing);
  });
}
