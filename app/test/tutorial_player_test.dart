import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yomara_erp/core/tutorials.dart';
import 'package:yomara_erp/ui/screens/admin/admin_tutorials_screen.dart';
import 'package:yomara_erp/ui/screens/screen_guide.dart';
import 'package:yomara_erp/ui/widgets/tutorial_player.dart';

void main() {
  test('lien YouTube collé : identifiant reconnu', () {
    for (final l in [
      'https://www.youtube.com/watch?v=yRVLmIn9IS8&list=PLx',
      'https://youtu.be/yRVLmIn9IS8?si=abc',
      'youtube.com/shorts/yRVLmIn9IS8',
      'https://www.youtube.com/embed/yRVLmIn9IS8',
      'https://studio.youtube.com/video/yRVLmIn9IS8/edit',
      ' yRVLmIn9IS8 ',
    ]) {
      expect(youtubeIdFrom(l), 'yRVLmIn9IS8', reason: l);
    }
    expect(youtubeIdFrom(''), '');
    expect(youtubeIdFrom('https://vimeo.com/123'), isNull);
    expect(youtubeIdFrom('https://www.youtube.com/@yomaratechnologies'), isNull);
  });

  test('chaque écran a au plus un tuto, numéros 1 à 94 dans l\'ordre', () {
    expect(tutorials.length, 94);
    for (final (i, t) in tutorials.indexed) {
      expect(t.n, i + 1);
    }
    final seen = <String>{};
    for (final t in tutorials) {
      for (final s in t.screens) {
        expect(seen.add(s), isTrue, reason: s);
      }
    }
    expect(tutorialForScreen('stock')?.n, 26);
    expect(tutorialForScreen('kitchen')?.n, 20);
  });

  for (final size in const [Size(1400, 900), Size(800, 1000)]) {
    testWidgets('lecteur et playlist de l\'espace sans débordement (${size.width.toInt()} px)', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      TutorialVideos.videos.value = {21: 'AAAAAAAAAAA', 24: 'BBBBBBBBBBB', 26: 'CCCCCCCCCCC', 27: 'DDDDDDDDDDD'};
      expect(hasTutorialVideo('stock'), isTrue);
      expect(hasTutorialVideo('lots'), isTrue);
      expect(hasTutorialVideo('tarifs'), isFalse);
      expect(TutorialVideos.playlist(['achats', 'products', 'stock', 'lots', 'tarifs']).map((t) => t.n), [21, 24, 26, 27]);
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) => Scaffold(body: Center(child: TextButton(onPressed: () => showTutorialPlayer(c, screen: 'stock'), child: const Text('go')))))));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Stock'), findsWidgets);
      expect(find.text('Lots & séries'), findsOneWidget);
      expect(find.text('Regarder sur YouTube'), findsOneWidget); // Linux : navigateur
      await tester.tap(find.text('Lots & séries'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
      tester.view.reset();
    });
  }
}
