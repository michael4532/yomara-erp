import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yomara_erp/ui/widgets/mouse_scroll.dart';

void main() {
  testWidgets('glissement et molette souris dans un onglet (comme le CRM)', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final c = ScrollController();
    await t.pumpWidget(MaterialApp(
      scrollBehavior: const YScrollBehavior(),
      home: DefaultTabController(
        length: 2,
        child: Scaffold(
          body: Scrollbar(
            child: TabBarView(children: [
              ListView(controller: c, scrollDirection: Axis.horizontal, children: [
                for (var i = 0; i < 20; i++)
                  DragTarget<int>(builder: (_, __, ___) => Container(width: 300, color: i.isEven ? Colors.red : Colors.blue, child: Column(children: [
                        Expanded(child: ListView(children: [for (var k = 0; k < 2; k++) Draggable<int>(data: k, feedback: const SizedBox(width: 50, height: 50), child: Container(height: 60, color: Colors.green))])),
                      ]))),
              ]),
              const SizedBox(),
            ]),
          ),
        ),
      ),
    ));
    final g = await t.startGesture(const Offset(400, 400), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(-30, 0));
      await t.pump();
    }
    await g.up();
    await t.pumpAndSettle();
    expect(c.offset, greaterThan(240));
    t.binding.handlePointerEvent(const PointerScrollEvent(position: Offset(400, 400), scrollDelta: Offset(0, 100), kind: PointerDeviceKind.mouse));
    await t.pumpAndSettle();
    expect(c.offset, greaterThan(330));
    // Une carte déplaçable garde la main : glisser dessus ne fait pas défiler le tableau
    final before = c.offset;
    final g2 = await t.startGesture(const Offset(150, 30), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 10; i++) {
      await g2.moveBy(const Offset(-30, 0));
      await t.pump();
    }
    await g2.up();
    await t.pumpAndSettle();
    expect(c.offset, closeTo(before, 1));
    debugDefaultTargetPlatformOverride = null;
  });
}
