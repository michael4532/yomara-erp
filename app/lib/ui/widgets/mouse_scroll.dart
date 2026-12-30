import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Défilement à la souris sur ordinateur et sur le web, pour les zones qui défilent de gauche à droite
/// (tableaux Kanban, rangées de cartes, carrousels, onglets…) :
/// - la molette d'une souris classique fait défiler de gauche à droite (sans avoir à tenir Maj) ;
/// - on peut attraper le fond avec la souris et le faire glisser, comme sur un pavé tactile ou un écran tactile.
///
/// Les cartes que l'on déplace (Kanban), les champs de texte et les boutons gardent la main : le glissement
/// du fond ne démarre qu'après un vrai mouvement horizontal.
class YScrollBehavior extends MaterialScrollBehavior {
  const YScrollBehavior({this.wrap = true});

  /// Faux pour la copie interne (le comportement réglé par un widget : barres masquées, etc.)
  final bool wrap;

  static bool get _desktopLike =>
      kIsWeb || defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.linux;

  /// Zone horizontale sur ordinateur : molette et glissement à la souris
  static Widget mouse(Widget child, ScrollableDetails details) {
    if (!_desktopLike || axisDirectionToAxis(details.direction) != Axis.horizontal || details.controller == null) return child;
    return _HorizontalMouse(controller: details.controller!, reversed: axisDirectionIsReversed(details.direction), child: child);
  }

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    final base = super.buildScrollbar(context, child, details);
    return wrap ? mouse(base, details) : base;
  }

  // Beaucoup de widgets (Scrollbar, onglets, PageView…) recopient le comportement en masquant barres ou
  // effets de bord : la copie garde le défilement à la souris.
  @override
  ScrollBehavior copyWith({
    bool? scrollbars,
    bool? overscroll,
    Set<PointerDeviceKind>? dragDevices,
    MultitouchDragStrategy? multitouchDragStrategy,
    Set<LogicalKeyboardKey>? pointerAxisModifiers,
    ScrollPhysics? physics,
    TargetPlatform? platform,
    ScrollViewKeyboardDismissBehavior? keyboardDismissBehavior,
  }) =>
      _YWrapped(const YScrollBehavior(wrap: false)._copy(
        scrollbars: scrollbars,
        overscroll: overscroll,
        dragDevices: dragDevices,
        multitouchDragStrategy: multitouchDragStrategy,
        pointerAxisModifiers: pointerAxisModifiers,
        physics: physics,
        platform: platform,
        keyboardDismissBehavior: keyboardDismissBehavior,
      ));

  ScrollBehavior _copy({
    bool? scrollbars,
    bool? overscroll,
    Set<PointerDeviceKind>? dragDevices,
    MultitouchDragStrategy? multitouchDragStrategy,
    Set<LogicalKeyboardKey>? pointerAxisModifiers,
    ScrollPhysics? physics,
    TargetPlatform? platform,
    ScrollViewKeyboardDismissBehavior? keyboardDismissBehavior,
  }) =>
      super.copyWith(
        scrollbars: scrollbars ?? true,
        overscroll: overscroll ?? true,
        dragDevices: dragDevices,
        multitouchDragStrategy: multitouchDragStrategy,
        pointerAxisModifiers: pointerAxisModifiers,
        physics: physics,
        platform: platform,
        keyboardDismissBehavior: keyboardDismissBehavior,
      );
}

/// Comportement recopié (barres masquées, etc.) qui garde le défilement à la souris des zones horizontales.
class _YWrapped implements ScrollBehavior {
  const _YWrapped(this.inner);

  final ScrollBehavior inner;

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => YScrollBehavior.mouse(inner.buildScrollbar(context, child, details), details);

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => inner.buildOverscrollIndicator(context, child, details);

  @override
  ScrollBehavior copyWith({
    bool? scrollbars,
    bool? overscroll,
    Set<PointerDeviceKind>? dragDevices,
    MultitouchDragStrategy? multitouchDragStrategy,
    Set<LogicalKeyboardKey>? pointerAxisModifiers,
    ScrollPhysics? physics,
    TargetPlatform? platform,
    ScrollViewKeyboardDismissBehavior? keyboardDismissBehavior,
  }) =>
      _YWrapped(inner.copyWith(
        scrollbars: scrollbars,
        overscroll: overscroll,
        dragDevices: dragDevices,
        multitouchDragStrategy: multitouchDragStrategy,
        pointerAxisModifiers: pointerAxisModifiers,
        physics: physics,
        platform: platform,
        keyboardDismissBehavior: keyboardDismissBehavior,
      ));

  @override
  Set<PointerDeviceKind> get dragDevices => inner.dragDevices;
  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers => inner.pointerAxisModifiers;
  @override
  MultitouchDragStrategy getMultitouchDragStrategy(BuildContext context) => inner.getMultitouchDragStrategy(context);
  @override
  TargetPlatform getPlatform(BuildContext context) => inner.getPlatform(context);
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => inner.getScrollPhysics(context);
  @override
  ScrollViewKeyboardDismissBehavior getKeyboardDismissBehavior(BuildContext context) => inner.getKeyboardDismissBehavior(context);
  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) => inner.velocityTrackerBuilder(context);
  @override
  bool shouldNotify(covariant ScrollBehavior oldDelegate) => oldDelegate is! _YWrapped || inner.shouldNotify(oldDelegate.inner);
}

class _HorizontalMouse extends StatefulWidget {
  const _HorizontalMouse({required this.controller, required this.reversed, required this.child});

  final ScrollController controller;
  final bool reversed;
  final Widget child;

  @override
  State<_HorizontalMouse> createState() => _HorizontalMouseState();
}

class _HorizontalMouseState extends State<_HorizontalMouse> {
  Drag? _drag;
  DateTime _lastPage = DateTime(2000);

  ScrollPosition? get _pos => widget.controller.positions.length == 1 ? widget.controller.position : null;

  /// Molette verticale d'une souris au-dessus d'une zone horizontale : on fait défiler la zone.
  void _wheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || e.kind != PointerDeviceKind.mouse) return;
    if (e.scrollDelta.dx != 0 || e.scrollDelta.dy == 0) return; // molette horizontale ou pavé : déjà géré
    if (HardwareKeyboard.instance.isShiftPressed) return; // Maj + molette : déjà géré par Flutter
    final pos = _pos;
    if (pos == null || !pos.hasContentDimensions || pos.maxScrollExtent <= pos.minScrollExtent) return;
    final delta = widget.reversed ? -e.scrollDelta.dy : e.scrollDelta.dy;
    final atEnd = delta > 0 ? pos.pixels >= pos.maxScrollExtent - .5 : pos.pixels <= pos.minScrollExtent + .5;
    if (atEnd) return; // au bout : la page continue de défiler normalement
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final c = widget.controller;
      if (c is PageController) {
        // Carrousel : une page par cran de molette (pas plus d'une toutes les 350 ms)
        if (DateTime.now().difference(_lastPage).inMilliseconds < 350) return;
        _lastPage = DateTime.now();
        delta > 0 ? c.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut) : c.previousPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
      } else {
        pos.pointerScroll(delta);
      }
    });
  }

  void _start(DragStartDetails d) {
    final pos = _pos;
    if (pos is ScrollPositionWithSingleContext) {
      _drag = pos.drag(d, () => _drag = null);
    }
  }

  void _update(DragUpdateDetails d) => _drag?.update(d);
  void _end(DragEndDetails d) => _drag?.end(d);
  void _cancel() => _drag?.cancel();

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _wheel,
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: {
          _MouseHorizontalDrag: GestureRecognizerFactoryWithHandlers<_MouseHorizontalDrag>(
            () => _MouseHorizontalDrag(),
            (r) => r
              ..onStart = _start
              ..onUpdate = _update
              ..onEnd = _end
              ..onCancel = _cancel,
          ),
        },
        child: widget.child,
      ),
    );
  }
}

/// Glissement horizontal à la souris (bouton gauche) : accepté seulement après 16 px de mouvement,
/// pour laisser la priorité aux cartes déplaçables, aux sélections de texte et aux clics.
class _MouseHorizontalDrag extends HorizontalDragGestureRecognizer {
  _MouseHorizontalDrag() : super(supportedDevices: const {PointerDeviceKind.mouse});

  Offset? _down;
  double _dx = 0;

  @override
  bool isPointerAllowed(PointerEvent event) => event.buttons == kPrimaryButton && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _down = event.position;
    _dx = 0;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && _down != null) _dx = (event.position - _down!).dx;
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) => _dx.abs() > 16;
}
