import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/evenements.dart';
import '../../core/json.dart';
import '../../core/local_db.dart';
import '../../core/safe_launch.dart';
import '../../core/sync_engine.dart';
import '../../files/save_file.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'event_team.dart' show EvTip, evShareLink;
import 'evenements_screen.dart' show generateRow;
import '../widgets/y_dropdown.dart';

/// Plans de masse : plusieurs espaces par événement (le plan principal + des halls), plan réel en fond,
/// stands et éléments en mètres, déplacés, redimensionnés et pivotés à la souris ou au doigt.

class PlanHall {
  const PlanHall({required this.id, required this.name, required this.width, required this.height, required this.grid, this.bgUrl});
  final String? id; // null : plan principal (porté par l'événement)
  final String name;
  final double width, height, grid;
  final String? bgUrl;
}

double _d(dynamic v) => toDouble(v);

List<PlanHall> evHalls(Map<String, dynamic> event) {
  final halls = LocalDb.hasEntity('ev_halls') ? LocalDb.all('ev_halls').where((h) => h['event_id'] == event['id']).toList() : <Map<String, dynamic>>[];
  halls.sort((a, b) => _d(a['sort']) != _d(b['sort']) ? _d(a['sort']).compareTo(_d(b['sort'])) : '${a['name']}'.compareTo('${b['name']}'));
  return [
    PlanHall(id: null, name: '${event['plan_name'] ?? ''}'.isEmpty ? 'Plan principal' : '${event['plan_name']}', width: _d(event['plan_cols'] ?? 24), height: _d(event['plan_rows'] ?? 14),
        grid: _d(event['plan_grid'] ?? 1) <= 0 ? 1 : _d(event['plan_grid'] ?? 1), bgUrl: event['plan_bg_url'] as String?),
    for (final h in halls) PlanHall(id: '${h['id']}', name: '${h['name']}', width: _d(h['width']), height: _d(h['height']), grid: _d(h['grid']) <= 0 ? 1 : _d(h['grid']), bgUrl: h['bg_url'] as String?),
  ];
}

List<Map<String, dynamic>> evHallSpaces(Map<String, dynamic> event, String? hallId) => evSpaces('${event['id']}').where((s) => (s['hall_id'] as String?) == hallId).toList();

List<Map<String, dynamic>> evHallItems(Map<String, dynamic> event, String? hallId) =>
    (LocalDb.hasEntity('ev_plan_items') ? LocalDb.all('ev_plan_items').where((i) => i['event_id'] == event['id'] && (i['hall_id'] as String?) == hallId).toList() : <Map<String, dynamic>>[])
      ..sort((a, b) => _d(a['sort']).compareTo(_d(b['sort'])));

const evPlanKinds = {
  'entree': 'Entrée', 'sortie': 'Sortie de secours', 'scene': 'Scène', 'toilettes': 'Toilettes', 'restauration': 'Restauration', 'accueil': 'Accueil',
  'parking': 'Parking', 'allee': 'Allée', 'mur': 'Mur', 'pilier': 'Pilier', 'secours': 'Poste de secours', 'salle': 'Salle', 'texte': 'Texte', 'zone': 'Zone',
};

const _kindColors = {
  'entree': Color(0xFF12A150), 'sortie': Color(0xFFD93025), 'scene': Color(0xFF0B1B3A), 'toilettes': Color(0xFF0FA3B1), 'restauration': Color(0xFFFF7A00), 'accueil': Color(0xFF1F6FEB),
  'parking': Color(0xFF5B6B85), 'allee': Color(0xFFE3E8F1), 'mur': Color(0xFF2B2B2B), 'pilier': Color(0xFF5B6B85), 'secours': Color(0xFFD93025), 'salle': Color(0xFF8E44AD), 'texte': Color(0xFF0B1B3A), 'zone': Color(0xFFFFC531),
};

const _kindIcons = {
  'entree': Icons.login, 'sortie': Icons.emergency_share, 'scene': Icons.mic_external_on, 'toilettes': Icons.wc, 'restauration': Icons.restaurant, 'accueil': Icons.info_outline,
  'parking': Icons.local_parking, 'secours': Icons.medical_services_outlined, 'salle': Icons.meeting_room_outlined,
};

const _kindSizes = {'entree': (6.0, 2.0), 'sortie': (2.0, 1.0), 'scene': (12.0, 6.0), 'toilettes': (4.0, 3.0), 'restauration': (8.0, 6.0), 'accueil': (4.0, 2.0), 'parking': (20.0, 10.0),
  'allee': (20.0, 3.0), 'mur': (10.0, 0.3), 'pilier': (0.6, 0.6), 'secours': (3.0, 3.0), 'salle': (10.0, 8.0), 'texte': (10.0, 2.0), 'zone': (12.0, 8.0)};

const evPlanPalette = ['#1F6FEB', '#12A150', '#8E44AD', '#FFC531', '#FF7A00', '#D93025', '#0FA3B1', '#0B1B3A', '#5B6B85', '#E3E8F1', '#B3261E', '#2E7D32'];

Color _hex(dynamic v, Color fallback) {
  final h = '${v ?? ''}'.replaceAll('#', '');
  final n = h.length == 6 ? int.tryParse(h, radix: 16) : null;
  return n == null ? fallback : Color(0xFF000000 | n);
}

String _m(double v) => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll('.', ',');

// ======================================================================= Images de fond (cache)

final Map<String, ui.Image> _bgCache = {};
final Map<String, Future<ui.Image?>> _bgLoading = {};

Future<ui.Image?> _loadBg(String url) {
  if (_bgCache[url] != null) return Future.value(_bgCache[url]);
  return _bgLoading[url] ??= () async {
    final c = Completer<ui.Image?>();
    final stream = NetworkImage(url).resolve(ImageConfiguration.empty);
    late ImageStreamListener l;
    l = ImageStreamListener((info, _) {
      _bgCache[url] = info.image;
      if (!c.isCompleted) c.complete(info.image);
      stream.removeListener(l);
    }, onError: (_, _) {
      if (!c.isCompleted) c.complete(null);
      stream.removeListener(l);
    });
    stream.addListener(l);
    final img = await c.future;
    _bgLoading.remove(url);
    return img;
  }();
}

// ======================================================================= Dessin

class _Shape {
  _Shape(this.kind, this.m, {required this.isSpace});
  final String kind; // 'space' ou genre d'élément
  final Map<String, dynamic> m;
  final bool isSpace;
  double get x => _d(m['x']);
  double get y => _d(m['y']);
  double get w => math.max(0.1, _d(m['w']));
  double get h => math.max(0.1, _d(m['h']));
  double get rot => _d(m['rotation']) * math.pi / 180;
  Offset get center => Offset(x + w / 2, y + h / 2);
  String get id => '${m['id']}';

  /// Point (m) dans le repère du rectangle, centré et sans rotation.
  Offset local(Offset p) {
    final d = p - center;
    final c = math.cos(-rot), s = math.sin(-rot);
    return Offset(d.dx * c - d.dy * s, d.dx * s + d.dy * c);
  }

  bool contains(Offset p, [double pad = 0]) {
    final l = local(p);
    return l.dx.abs() <= w / 2 + pad && l.dy.abs() <= h / 2 + pad;
  }

  Offset world(Offset l) {
    final c = math.cos(rot), s = math.sin(rot);
    return center + Offset(l.dx * c - l.dy * s, l.dx * s + l.dy * c);
  }
}

class _FloorPainter extends CustomPainter {
  _FloorPainter({
    required this.hall,
    required this.shapes,
    required this.zoom,
    required this.offset,
    required this.bg,
    required this.spaceColor,
    required this.spaceLabel,
    required this.editing,
    this.selected,
    this.highlight = const {},
    this.showGrid = false,
  });

  final PlanHall hall;
  final List<_Shape> shapes;
  final double zoom;
  final Offset offset;
  final ui.Image? bg;
  final (Color, Color) Function(Map<String, dynamic>) spaceColor; // fond, texte
  final String? Function(Map<String, dynamic>) spaceLabel;
  final bool editing;
  final String? selected;
  final Set<String> highlight;
  final bool showGrid;

  Offset _p(Offset m) => offset + m * zoom;

  void _text(Canvas canvas, String t, double maxW, double size, Color color, {FontWeight weight = FontWeight.w700, double dy = 0, int lines = 1, String? family}) {
    if (t.isEmpty || size < 4) return;
    final tp = TextPainter(
      text: TextSpan(text: t, style: TextStyle(color: color, fontSize: size, fontWeight: weight, height: 1.05, fontFamily: family)),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: lines,
      ellipsis: family == null ? '…' : null,
    )..layout(maxWidth: math.max(1, maxW));
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2 + dy));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final W = hall.width * zoom, H = hall.height * zoom;
    final o = offset;
    canvas.drawRect(o & Size(W, H), Paint()..color = const Color(0xFFF7F9FC));
    if (bg != null) {
      paintImage(canvas: canvas, rect: o & Size(W, H), image: bg!, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
    }
    if (showGrid && hall.grid * zoom >= 7) {
      final p = Paint()
        ..color = const Color(0x22000000)
        ..strokeWidth = .5;
      final step = hall.grid * zoom;
      for (var x = step; x < W; x += step) {
        canvas.drawLine(Offset(o.dx + x, o.dy), Offset(o.dx + x, o.dy + H), p);
      }
      for (var y = step; y < H; y += step) {
        canvas.drawLine(Offset(o.dx, o.dy + y), Offset(o.dx + W, o.dy + y), p);
      }
    }
    canvas.drawRect(o & Size(W, H), Paint()
      ..style = PaintingStyle.stroke
      ..color = YColors.line
      ..strokeWidth = 1);

    final searching = highlight.isNotEmpty;
    for (final s in shapes) {
      final w = s.w * zoom, h = s.h * zoom;
      canvas.save();
      final c = _p(s.center);
      canvas.translate(c.dx, c.dy);
      canvas.rotate(s.rot);
      final r = Rect.fromCenter(center: Offset.zero, width: w, height: h);
      if (s.isSpace) {
        final (bgc, fg) = spaceColor(s.m);
        final dim = searching && !highlight.contains(s.id);
        canvas.drawRRect(RRect.fromRectAndRadius(r.deflate(math.min(1.5, w / 6)), Radius.circular(math.min(4, w / 6))), Paint()..color = bgc.withValues(alpha: dim ? .2 : 1));
        if (highlight.contains(s.id)) {
          canvas.drawRect(r.inflate(2), Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = YColors.night);
        }
        final fs = (math.min(w, h) * .3).clamp(0.0, 16.0);
        final name = spaceLabel(s.m);
        final big = h > 34 && w > 40 && name != null && name.isNotEmpty;
        _text(canvas, '${s.m['code'] ?? ''}', w - 2, fs, fg.withValues(alpha: dim ? .3 : 1), weight: FontWeight.w800, dy: big ? -fs * .45 : 0);
        if (big) _text(canvas, name, w - 4, (fs * .62).clamp(0.0, 11.0), fg.withValues(alpha: dim ? .3 : 1), weight: FontWeight.w500, dy: fs * .55, lines: 2);
      } else {
        final k = s.kind;
        final col = _hex(s.m['color'], _kindColors[k] ?? YColors.yellow);
        if (k == 'texte') {
          _text(canvas, '${s.m['label'] ?? ''}', w + 40, (h * .7).clamp(0.0, 40.0), col, weight: FontWeight.w800);
          if (editing) {
            canvas.drawRect(r, Paint()
              ..style = PaintingStyle.stroke
              ..color = const Color(0x33000000));
          }
        } else {
          final alpha = k == 'zone' || k == 'salle' || k == 'allee' ? .5 : .95;
          canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(k == 'mur' || k == 'pilier' ? 0 : math.min(4, w / 6))), Paint()..color = col.withValues(alpha: alpha * (searching ? .5 : 1)));
          final fg = col.computeLuminance() > .55 ? YColors.night : Colors.white;
          if (!{'mur', 'pilier', 'allee'}.contains(k)) {
            final fs = (math.min(w, h) * .28).clamp(0.0, 16.0);
            final icon = _kindIcons[k];
            final label = '${s.m['label'] ?? ''}'.isEmpty ? evPlanKinds[k] ?? '' : '${s.m['label']}';
            if (icon != null && h > 26) {
              _text(canvas, String.fromCharCode(icon.codePoint), w, fs * 1.2, fg, family: icon.fontFamily, dy: -fs * .55);
              _text(canvas, label, w - 4, fs * .8, fg, dy: fs * .7);
            } else {
              _text(canvas, label, w - 4, fs, fg);
            }
          }
        }
      }
      if (editing && s.id == selected) {
        final sel = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = YColors.blue;
        canvas.drawRect(r.inflate(3), sel);
        final hp = Paint()..color = Colors.white;
        final hs = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = YColors.blue;
        // Poignée de taille (coin bas-droit) et de rotation (au-dessus)
        canvas.drawRect(Rect.fromCenter(center: Offset(w / 2 + 3, h / 2 + 3), width: 12, height: 12), hp);
        canvas.drawRect(Rect.fromCenter(center: Offset(w / 2 + 3, h / 2 + 3), width: 12, height: 12), hs);
        canvas.drawLine(Offset(0, -h / 2 - 3), Offset(0, -h / 2 - 22), hs);
        canvas.drawCircle(Offset(0, -h / 2 - 26), 7, hp);
        canvas.drawCircle(Offset(0, -h / 2 - 26), 7, hs);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_FloorPainter o) => true;
}

// ======================================================================= Plan interactif (consultation et édition)

typedef ShapeChange = void Function(Map<String, dynamic> shape, bool isSpace, {bool done});

class FloorCanvas extends StatefulWidget {
  const FloorCanvas({
    super.key,
    required this.event,
    required this.hall,
    this.editing = false,
    this.selected,
    this.onSelect,
    this.onTapSpace,
    this.onChange,
    this.highlight = const {},
    this.snap = true,
    this.height,
    this.controller,
  });

  final Map<String, dynamic> event;
  final PlanHall hall;
  final bool editing;
  final String? selected;
  final void Function(String? id, bool isSpace)? onSelect;
  final void Function(Map<String, dynamic> space)? onTapSpace;
  final ShapeChange? onChange;
  final Set<String> highlight;
  final bool snap;
  final double? height;
  final FloorController? controller;

  @override
  State<FloorCanvas> createState() => _FloorCanvasState();
}

/// Commandes du plan depuis la barre d'outils : zoom, recadrage, centre de la vue.
class FloorController {
  _FloorCanvasState? _s;
  void fit() => _s?._fit();
  void zoomBy(double f) => _s?._zoomAt(f, null);
  Offset? get viewCenter => _s?._viewCenter();
}

class _FloorCanvasState extends State<FloorCanvas> {
  double _zoom = 10;
  Offset _offset = Offset.zero;
  Size _view = Size.zero;
  bool _fitted = false;
  ui.Image? _bg;
  String? _bgUrl;

  // Geste en cours
  String _mode = 'none'; // pan, move, resize, rotate, pinch
  _Shape? _active;
  Offset _startScene = Offset.zero;
  Map<String, dynamic> _startData = {};
  double _startZoom = 10;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;
  Offset? _down; // point exact de l'appui (le geste ne démarre qu'après quelques pixels)

  @override
  void initState() {
    super.initState();
    widget.controller?._s = this;
    _syncBg();
  }

  @override
  void didUpdateWidget(FloorCanvas old) {
    super.didUpdateWidget(old);
    widget.controller?._s = this;
    if (old.hall.id != widget.hall.id || old.hall.width != widget.hall.width || old.hall.height != widget.hall.height) _fitted = false;
    _syncBg();
  }

  void _syncBg() {
    final url = widget.hall.bgUrl;
    if (url == _bgUrl) return;
    _bgUrl = url;
    _bg = url == null ? null : _bgCache[url];
    if (url != null && _bg == null) {
      _loadBg(url).then((img) {
        if (mounted && _bgUrl == url) setState(() => _bg = img);
      });
    }
  }

  List<_Shape> _shapes() => [
        for (final i in evHallItems(widget.event, widget.hall.id)) _Shape('${i['kind'] ?? 'zone'}', i, isSpace: false),
        for (final s in evHallSpaces(widget.event, widget.hall.id)) _Shape('space', s, isSpace: true),
      ];

  void _fit() {
    if (_view.isEmpty) return;
    final z = math.min(_view.width / widget.hall.width, _view.height / widget.hall.height) * .96;
    setState(() {
      _zoom = z;
      _offset = Offset((_view.width - widget.hall.width * z) / 2, (_view.height - widget.hall.height * z) / 2);
      _fitted = true;
    });
  }

  Offset _viewCenter() => _scene(Offset(_view.width / 2, _view.height / 2));

  Offset _scene(Offset local) => (local - _offset) / _zoom;

  void _zoomAt(double factor, Offset? focal) {
    final f = focal ?? Offset(_view.width / 2, _view.height / 2);
    final before = _scene(f);
    final minZ = math.min(_view.width / widget.hall.width, _view.height / widget.hall.height) * .3;
    setState(() {
      _zoom = (_zoom * factor).clamp(minZ, 400.0);
      _offset = f - before * _zoom;
    });
  }

  double _snap(double v) {
    if (!widget.snap) return (v * 100).roundToDouble() / 100;
    final g = widget.hall.grid;
    return (v / g).roundToDouble() * g;
  }

  /// Élément sous le point (dessus d'abord), et la poignée touchée s'il est sélectionné.
  (_Shape?, String) _hit(Offset scene) {
    final shapes = _shapes();
    final tol = 10 / _zoom;
    if (widget.editing && widget.selected != null) {
      final s = shapes.where((x) => x.id == widget.selected).firstOrNull;
      if (s != null) {
        final l = s.local(scene);
        if ((l - Offset(s.w / 2 + 3 / _zoom, s.h / 2 + 3 / _zoom)).distance <= tol * 1.4) return (s, 'resize');
        if ((l - Offset(0, -s.h / 2 - 26 / _zoom)).distance <= tol * 1.4) return (s, 'rotate');
      }
    }
    for (final s in shapes.reversed) {
      if (s.contains(scene, s.w * _zoom < 14 || s.h * _zoom < 14 ? tol / 2 : 0)) return (s, 'move');
    }
    return (null, 'pan');
  }

  void _onScaleStart(ScaleStartDetails d) {
    _startFocal = d.localFocalPoint;
    _startZoom = _zoom;
    _startOffset = _offset;
    if (d.pointerCount > 1) {
      _mode = 'pinch';
      return;
    }
    final scene = _scene(_down ?? d.localFocalPoint);
    final (s, mode) = widget.editing ? _hit(scene) : (null, 'pan');
    if (s != null) {
      if (s.id != widget.selected) widget.onSelect?.call(s.id, s.isSpace);
      _active = s;
      _mode = mode;
      _startScene = scene;
      _startData = Map<String, dynamic>.from(s.m);
    } else {
      _mode = 'pan';
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount > 1 || _mode == 'pinch') {
      _mode = 'pinch';
      final before = (_startFocal - _startOffset) / _startZoom;
      setState(() {
        _zoom = (_startZoom * d.scale).clamp(math.min(_view.width / widget.hall.width, _view.height / widget.hall.height) * .3, 400.0);
        _offset = d.localFocalPoint - before * _zoom;
      });
      return;
    }
    if (_mode == 'pan') {
      setState(() => _offset = _startOffset + (d.localFocalPoint - _startFocal));
      return;
    }
    final s = _active;
    if (s == null) return;
    final scene = _scene(d.localFocalPoint);
    final W = widget.hall.width, H = widget.hall.height;
    final m = Map<String, dynamic>.from(_startData);
    final w0 = _d(_startData['w']), h0 = _d(_startData['h']);
    if (_mode == 'move') {
      final dv = scene - _startScene;
      m['x'] = _snap((_d(_startData['x']) + dv.dx).clamp(0, math.max(0, W - w0)).toDouble());
      m['y'] = _snap((_d(_startData['y']) + dv.dy).clamp(0, math.max(0, H - h0)).toDouble());
    } else if (_mode == 'resize') {
      final orig = _Shape(s.kind, _startData, isSpace: s.isSpace);
      final tl = orig.world(Offset(-w0 / 2, -h0 / 2));
      final l = orig.local(scene) + Offset(w0 / 2, h0 / 2); // depuis le coin haut-gauche
      final nw = math.max(s.isSpace ? .5 : .2, _snap(l.dx)), nh = math.max(s.isSpace ? .5 : .1, _snap(l.dy));
      final c = math.cos(orig.rot), sn = math.sin(orig.rot);
      final center = tl + Offset(nw / 2 * c - nh / 2 * sn, nw / 2 * sn + nh / 2 * c);
      m['w'] = nw;
      m['h'] = nh;
      m['x'] = ((center.dx - nw / 2) * 100).roundToDouble() / 100;
      m['y'] = ((center.dy - nh / 2) * 100).roundToDouble() / 100;
      if (_d(m['x']) < 0 || _d(m['y']) < 0 || _d(m['x']) + nw > W + .01 || _d(m['y']) + nh > H + .01) return;
    } else if (_mode == 'rotate') {
      final c = Offset(_d(_startData['x']) + w0 / 2, _d(_startData['y']) + h0 / 2);
      final a = math.atan2(scene.dy - c.dy, scene.dx - c.dx) * 180 / math.pi + 90;
      m['rotation'] = ((a / 5).round() * 5 % 360 + 360) % 360;
    }
    widget.onChange?.call(m, s.isSpace, done: false);
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final s = _active;
    if (s != null && _mode != 'pan' && _mode != 'pinch') {
      final now = _shapes().where((x) => x.id == s.id).firstOrNull;
      if (now != null) widget.onChange?.call(Map<String, dynamic>.from(now.m), s.isSpace, done: true);
    }
    _active = null;
    _mode = 'none';
  }

  void _onTapUp(TapUpDetails d) {
    final scene = _scene(d.localPosition);
    final (s, _) = _hit(scene);
    if (widget.editing) {
      widget.onSelect?.call(s?.id, s?.isSpace ?? false);
    } else if (s != null && s.isSpace) {
      widget.onTapSpace?.call(s.m);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = {for (final c in (widget.event['categories'] as List? ?? const [])) '${(c as Map)['name']}': _hex(c['color'], YColors.blue)};
    final occ = evOccupancy('${widget.event['id']}');
    (Color, Color) colorOf(Map<String, dynamic> s) {
      final cat = cats['${s['category']}'] ?? YColors.blue;
      if (widget.editing) {
        return s['blocked'] == true ? (const Color(0xFFC3CAD6), YColors.night) : (cat, cat.computeLuminance() > .55 ? YColors.night : Colors.white);
      }
      return switch (evPlanState(s, occ)) {
        'paid' => (YColors.success, Colors.white),
        'partial' => (const Color(0xFF0FA3B1), Colors.white),
        'confirmed' => (YColors.blue, Colors.white),
        'option' => (YColors.warning, Colors.white),
        'blocked' => (const Color(0xFFC3CAD6), YColors.night),
        _ => (Color.lerp(Colors.white, cat, .22)!, YColors.night),
      };
    }

    String? labelOf(Map<String, dynamic> s) {
      final b = occ['${s['id']}'];
      return b == null ? null : '${b['exhibitor_name'] ?? b['partner_name'] ?? ''}';
    }

    return LayoutBuilder(builder: (context, box) {
      final size = Size(box.maxWidth, widget.height ?? box.maxHeight);
      if (size != _view) {
        _view = size;
        _fitted = false;
      }
      if (!_fitted && !_view.isEmpty) {
        final z = math.min(_view.width / widget.hall.width, _view.height / widget.hall.height) * .96;
        _zoom = z;
        _offset = Offset((_view.width - widget.hall.width * z) / 2, (_view.height - widget.hall.height * z) / 2);
        _fitted = true;
      }
      return SizedBox(
        width: size.width,
        height: size.height,
        child: ClipRect(
          child: Listener(
            onPointerDown: (e) => _down = e.localPosition,
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver.register(e, (ev) => _zoomAt(math.pow(1.0015, -(ev as PointerScrollEvent).scrollDelta.dy).toDouble(), ev.localPosition));
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: _onScaleStart,
              onScaleUpdate: _onScaleUpdate,
              onScaleEnd: _onScaleEnd,
              onTapUp: _onTapUp,
              child: MouseRegion(
                cursor: widget.editing ? SystemMouseCursors.precise : SystemMouseCursors.click,
                child: CustomPaint(
                  size: size,
                  painter: _FloorPainter(
                    hall: widget.hall,
                    shapes: _shapes(),
                    zoom: _zoom,
                    offset: _offset,
                    bg: _bg,
                    spaceColor: colorOf,
                    spaceLabel: labelOf,
                    editing: widget.editing,
                    selected: widget.selected,
                    highlight: widget.highlight,
                    showGrid: widget.editing,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _ZoomButtons extends StatelessWidget {
  const _ZoomButtons(this.c);
  final FloorController c;

  @override
  Widget build(BuildContext context) => Card(
        elevation: 2,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          IconButton(tooltip: tr('Zoomer'), onPressed: () => c.zoomBy(1.3), icon: const Icon(Icons.add)),
          IconButton(tooltip: tr('Dézoomer'), onPressed: () => c.zoomBy(1 / 1.3), icon: const Icon(Icons.remove)),
          IconButton(tooltip: tr('Tout le plan'), onPressed: c.fit, icon: const Icon(Icons.fit_screen_outlined)),
        ]),
      );
}

// ======================================================================= Onglet « Plan » (consultation)

class EventPlanTab extends StatefulWidget {
  const EventPlanTab({super.key, required this.event, required this.onTapSpace, required this.legend});

  final Map<String, dynamic> event;
  final void Function(Map<String, dynamic> space) onTapSpace;
  final Widget legend;

  @override
  State<EventPlanTab> createState() => _EventPlanTabState();
}

class _EventPlanTabState extends State<EventPlanTab> {
  int _hall = 0;
  String _q = '';
  final _c = FloorController();

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final manage = session.can('evenements.manage') || widget.event['is_lead'] == true;
    final narrow = MediaQuery.of(context).size.width < 700;
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('ev_halls'),
      builder: (context, _, _) => ValueListenableBuilder(
        valueListenable: LocalDb.listen('ev_plan_items'),
        builder: (context, _, _) {
          final halls = evHalls(widget.event);
          final i = _hall.clamp(0, halls.length - 1);
          final hall = halls[i];
          final occ = evOccupancy('${widget.event['id']}');
          final q = _q.trim().toLowerCase();
          final hits = q.isEmpty
              ? <String>{}
              : {
                  for (final s in evSpaces('${widget.event['id']}'))
                    if ('${s['code']}'.toLowerCase().startsWith(q) || '${occ['${s['id']}']?['exhibitor_name'] ?? occ['${s['id']}']?['partner_name'] ?? ''}'.toLowerCase().contains(q)) '${s['id']}',
                };
          if (q.isNotEmpty && hits.isNotEmpty && !evHallSpaces(widget.event, hall.id).any((s) => hits.contains('${s['id']}'))) {
            final j = halls.indexWhere((h) => evHallSpaces(widget.event, h.id).any((s) => hits.contains('${s['id']}')));
            if (j >= 0 && j != i) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() => _hall = j) : null);
          }
          return Padding(
            padding: EdgeInsets.all(narrow ? 12 : 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              widget.legend,
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (halls.length > 1)
                  for (var k = 0; k < halls.length; k++) ChoiceChip(label: Text(tr(halls[k].name)), selected: k == i, onSelected: (_) => setState(() => _hall = k)),
                SizedBox(
                  width: 240,
                  child: TextField(
                    decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 18), hintText: tr('Exposant ou n° de stand')),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                ),
                if (manage) FilledButton.icon(onPressed: () => openPlanEditor(context, widget.event, hall: i), icon: const Icon(Icons.edit_location_alt_outlined), label: Text(tr('Modifier le plan'))),
                OutlinedButton.icon(onPressed: () => exportPlanPdf(context, widget.event, hall.id), icon: const Icon(Icons.picture_as_pdf_outlined), label: Text(tr('PDF à imprimer'))),
                if (widget.event['plan_url'] != null && widget.event['status'] != 'draft')
                  OutlinedButton.icon(
                      onPressed: () => evShareLink(context, 'Plan pour les visiteurs', '${widget.event['plan_url']}', message: 'Plan interactif : les visiteurs cherchent un exposant et voient son stand. Seuls les exposants qui ont publié leur fiche sont nommés.'),
                      icon: const Icon(Icons.public),
                      label: Text(tr('Plan public'))),
              ]),
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: YColors.line)),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(children: [
                    Positioned.fill(child: FloorCanvas(event: widget.event, hall: hall, onTapSpace: widget.onTapSpace, highlight: hits, controller: _c)),
                    Positioned(right: 8, top: 8, child: _ZoomButtons(_c)),
                  ]),
                ),
              ),
              const SizedBox(height: 6),
              Text(tr('Touchez un stand pour le réserver ou voir l\'exposant · glissez pour vous déplacer, pincez ou utilisez la molette pour zoomer.'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
            ]),
          );
        },
      ),
    );
  }
}

Future<void> exportPlanPdf(BuildContext context, Map<String, dynamic> event, String? hallId) async {
  final format = await showDialog<String>(
    context: context,
    builder: (c) => SimpleDialog(
      title: Text(tr('Plan à imprimer')),
      children: [
        for (final f in const {'A4': 'A4 (aperçu)', 'A3': 'A3', 'A2': 'A2 (affiche)', 'A1': 'A1 (grand format)', 'A0': 'A0 (signalétique)'}.entries)
          SimpleDialogOption(onPressed: () => Navigator.pop(c, f.key), child: Text(tr(f.value))),
      ],
    ),
  );
  if (format == null || !context.mounted) return;
  try {
    final bytes = await context.read<Session>().api.download('evenements/events/${event['id']}/plan.pdf', query: {'format': format});
    final where = await saveFile('Plan ${'${event['name']}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')} $format.pdf', bytes, mime: 'application/pdf');
    if (context.mounted) toast(context, tr('Plan enregistré : $where'));
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}

// ======================================================================= Éditeur

Future<void> openPlanEditor(BuildContext context, Map<String, dynamic> event, {int hall = 0}) =>
    Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => PlanEditorScreen(eventId: '${event['id']}', initialHall: hall)));

class PlanEditorScreen extends StatefulWidget {
  const PlanEditorScreen({super.key, required this.eventId, this.initialHall = 0});

  final String eventId;
  final int initialHall;

  @override
  State<PlanEditorScreen> createState() => _PlanEditorScreenState();
}

class _PlanEditorScreenState extends State<PlanEditorScreen> {
  late int _hall = widget.initialHall;
  String? _sel;
  bool _selSpace = false;
  bool _snap = true;
  bool _busy = false;
  final _c = FloorController();
  final _focus = FocusNode();

  Map<String, dynamic> get event => LocalDb.get('ev_events', widget.eventId) ?? const {};

  Map<String, dynamic>? get _selected => _sel == null ? null : LocalDb.get(_selSpace ? 'ev_spaces' : 'ev_plan_items', _sel);

  Future<void> _save(Map<String, dynamic> m, bool isSpace) async {
    final data = {
      'id': m['id'],
      for (final k in ['x', 'y', 'w', 'h', 'rotation']) k: m[k],
      if (isSpace) ...{'width_m': m['w'], 'depth_m': m['h']},
    };
    await context.read<SyncEngine>().save(isSpace ? 'ev_spaces' : 'ev_plan_items', data);
  }

  bool _overlaps(Map<String, dynamic> m, PlanHall hall) {
    if (_d(m['rotation']) % 180 != 0) return false;
    final x = _d(m['x']), y = _d(m['y']), w = _d(m['w']), h = _d(m['h']);
    for (final o in evHallSpaces(event, hall.id)) {
      if (o['id'] == m['id'] || _d(o['rotation']) % 180 != 0) continue;
      if (x < _d(o['x']) + _d(o['w']) - .01 && _d(o['x']) < x + w - .01 && y < _d(o['y']) + _d(o['h']) - .01 && _d(o['y']) < y + h - .01) return true;
    }
    return false;
  }

  Map<String, dynamic>? _before;

  void _onChange(Map<String, dynamic> m, bool isSpace, {bool done = false}) {
    final entity = isSpace ? 'ev_spaces' : 'ev_plan_items';
    _before ??= LocalDb.get(entity, '${m['id']}');
    final hall = evHalls(event)[_hall.clamp(0, evHalls(event).length - 1)];
    if (!done) {
      LocalDb.put(entity, {...?LocalDb.get(entity, '${m['id']}'), ...m});
      return;
    }
    final before = _before;
    _before = null;
    if (isSpace && _overlaps(m, hall)) {
      if (before != null) LocalDb.put(entity, before);
      toast(context, tr('Ce stand chevaucherait un autre stand : il reprend sa place.'), error: true);
      return;
    }
    if (before != null && ['x', 'y', 'w', 'h', 'rotation'].every((k) => _d(before[k]) == _d(m[k]))) return;
    _save(m, isSpace);
  }

  String _nextCode(PlanHall hall) {
    final codes = evSpaces('${event['id']}').map((s) => '${s['code']}').toSet();
    final cur = _selSpace ? _selected : null;
    final base = cur?['code'] ?? (evHallSpaces(event, hall.id).map((s) => '${s['code']}').toList()..sort()).lastOrNull;
    final m = RegExp(r'^(.*?)(\d+)$').firstMatch('${base ?? ''}');
    var prefix = m?.group(1) ?? 'S';
    var n = int.tryParse(m?.group(2) ?? '0') ?? 0;
    final pad = m?.group(2)?.length ?? 2;
    String code;
    do {
      n++;
      code = '$prefix${'$n'.padLeft(pad, '0')}';
    } while (codes.contains(code));
    if (prefix.isEmpty) prefix = 'S';
    return code;
  }

  (double, double) _freeSpot(PlanHall hall, double w, double h, {bool isSpace = true}) {
    final c = _c.viewCenter ?? Offset(hall.width / 2, hall.height / 2);
    double sn(double v) => (v / hall.grid).roundToDouble() * hall.grid;
    var x = sn((c.dx - w / 2).clamp(0, math.max(0, hall.width - w)).toDouble());
    var y = sn((c.dy - h / 2).clamp(0, math.max(0, hall.height - h)).toDouble());
    if (!isSpace) return (x, y);
    for (var k = 0; k < 400 && _overlaps({'x': x, 'y': y, 'w': w, 'h': h, 'rotation': 0}, hall); k++) {
      x += w;
      if (x + w > hall.width) {
        x = 0;
        y += h;
        if (y + h > hall.height) y = 0;
      }
    }
    return (x, y);
  }

  Future<void> _addSpace(PlanHall hall, {Map<String, dynamic>? copy}) async {
    final cats = [for (final c in (event['categories'] as List? ?? const [])) asMap(c)];
    final cur = _selSpace ? _selected : null;
    final cat = copy?['category'] ?? cur?['category'] ?? cats.firstOrNull?['name'];
    final catArea = _d(cats.where((c) => c['name'] == cat).firstOrNull?['area']);
    final w = copy != null ? _d(copy['w']) : (catArea > 0 ? (math.sqrt(catArea) * 2).roundToDouble() / 2 : 3.0);
    final h = copy != null ? _d(copy['h']) : (catArea > 0 ? (catArea / w * 2).roundToDouble() / 2 : 3.0);
    final (x, y) = copy != null ? _freeSpotNear(hall, copy) : _freeSpot(hall, w, h);
    final id = newId();
    await context.read<SyncEngine>().save('ev_spaces', {
      'id': id, 'event_id': event['id'], 'hall_id': hall.id, 'code': _nextCode(hall), 'category': cat,
      'x': x, 'y': y, 'w': w, 'h': h, 'width_m': w, 'depth_m': h, 'rotation': copy?['rotation'] ?? 0,
      if (copy != null) ...{'price': copy['price'], 'zone': copy['zone']},
    });
    setState(() => (_sel = id, _selSpace = true));
  }

  (double, double) _freeSpotNear(PlanHall hall, Map<String, dynamic> m) {
    final w = _d(m['w']), h = _d(m['h']);
    for (final (dx, dy) in [(w, 0.0), (0.0, h), (-w, 0.0), (0.0, -h)]) {
      final x = _d(m['x']) + dx, y = _d(m['y']) + dy;
      if (x >= 0 && y >= 0 && x + w <= hall.width && y + h <= hall.height && !_overlaps({'x': x, 'y': y, 'w': w, 'h': h, 'rotation': 0}, hall)) return (x, y);
    }
    return _freeSpot(hall, w, h);
  }

  Future<void> _addItem(PlanHall hall, String kind, {Map<String, dynamic>? copy}) async {
    final (w0, h0) = _kindSizes[kind] ?? (6.0, 4.0);
    final w = copy != null ? _d(copy['w']) : math.min(w0, hall.width), h = copy != null ? _d(copy['h']) : math.min(h0, hall.height);
    final (x, y) = copy != null
        ? ((_d(copy['x']) + 1).clamp(0, hall.width - w).toDouble(), (_d(copy['y']) + 1).clamp(0, hall.height - h).toDouble())
        : _freeSpot(hall, w, h, isSpace: false);
    final id = newId();
    await context.read<SyncEngine>().save('ev_plan_items', {
      'id': id, 'event_id': event['id'], 'hall_id': hall.id, 'kind': kind, 'label': copy?['label'] ?? (kind == 'texte' ? 'Texte' : null),
      'x': x, 'y': y, 'w': w, 'h': h, 'rotation': copy?['rotation'] ?? 0, 'color': copy?['color'],
      'sort': (evHallItems(event, hall.id).map((i) => _d(i['sort'])).fold<double>(0, math.max) + 1).toInt(),
    });
    setState(() => (_sel = id, _selSpace = false));
  }

  Future<void> _delete() async {
    final m = _selected;
    if (m == null) return;
    if (_selSpace && evOccupancy('${event['id']}').containsKey('${m['id']}')) {
      return toast(context, tr('Ce stand figure dans une réservation : annulez-la ou changez son emplacement d\'abord.'), error: true);
    }
    if (!await confirm(context, tr('Supprimer ${_selSpace ? 'le stand ${m['code']}' : 'cet élément'} ?'), tr('Il disparaît du plan.'), ok: tr('Supprimer'), danger: true)) return;
    if (!mounted) return;
    await context.read<SyncEngine>().remove(_selSpace ? 'ev_spaces' : 'ev_plan_items', '${m['id']}');
    setState(() => _sel = null);
  }

  void _nudge(double dx, double dy, PlanHall hall) {
    final m = _selected;
    if (m == null) return;
    final n = {...m, 'x': (_d(m['x']) + dx).clamp(0, hall.width - _d(m['w'])).toDouble(), 'y': (_d(m['y']) + dy).clamp(0, hall.height - _d(m['h'])).toDouble()};
    _onChange(n, _selSpace);
    _onChange(n, _selSpace, done: true);
  }

  void _rotate(double by) {
    final m = _selected;
    if (m == null) return;
    final n = {...m, 'rotation': ((_d(m['rotation']) + by) % 360 + 360) % 360};
    _onChange(n, _selSpace);
    _onChange(n, _selSpace, done: true);
  }

  Future<void> _hallSettings(PlanHall? hall) async {
    final r = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _HallDialog(hall: hall));
    if (r == null || !mounted) return;
    final sync = context.read<SyncEngine>();
    if (r['delete'] == true && hall?.id != null) {
      if (evHallSpaces(event, hall!.id).isNotEmpty) return toast(context, tr('Cet espace contient des stands : supprimez-les ou déplacez-les d\'abord.'), error: true);
      await sync.remove('ev_halls', hall.id!);
      setState(() => _hall = 0);
      return;
    }
    final maxX = [for (final s in [...evHallSpaces(event, hall?.id), ...evHallItems(event, hall?.id)]) _d(s['x']) + _d(s['w'])].fold<double>(0, math.max);
    final maxY = [for (final s in [...evHallSpaces(event, hall?.id), ...evHallItems(event, hall?.id)]) _d(s['y']) + _d(s['h'])].fold<double>(0, math.max);
    if (hall != null && (r['width'] < maxX - .01 || r['height'] < maxY - .01)) {
      return toast(context, tr('Des éléments dépassent de ${_m(maxX)} × ${_m(maxY)} m : agrandissez le plan ou déplacez-les d\'abord.'), error: true);
    }
    if (hall != null && hall.id == null) {
      await sync.save('ev_events', {'id': event['id'], 'plan_name': r['name'], 'plan_cols': r['width'], 'plan_rows': r['height'], 'plan_grid': r['grid']});
    } else if (hall != null) {
      await sync.save('ev_halls', {'id': hall.id, 'name': r['name'], 'width': r['width'], 'height': r['height'], 'grid': r['grid']});
    } else {
      await sync.save('ev_halls', {'id': newId(), 'event_id': event['id'], 'name': r['name'], 'width': r['width'], 'height': r['height'], 'grid': r['grid'], 'sort': evHalls(event).length});
      setState(() => _hall = evHalls(event).length - 1);
    }
  }

  /// Plan réel en fond : image, ou première page d'un PDF convertie en image.
  Future<void> _background(PlanHall hall, {bool remove = false}) async {
    final session = context.read<Session>();
    final sync = context.read<SyncEngine>();
    try {
      dynamic r;
      if (remove) {
        if (!await confirm(context, tr('Retirer le plan en fond ?'), tr('Les stands et éléments restent en place.'), ok: tr('Retirer'))) return;
        await sync.sync();
        r = await session.api.post('evenements/events/${event['id']}/plan-bg', {'hall_id': ?hall.id});
      } else {
        final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'pdf']);
        if (picked.isEmpty) return;
        setState(() => _busy = true);
        var bytes = await picked.single.readAsBytes();
        var name = picked.single.name;
        int? iw, ih;
        if (name.toLowerCase().endsWith('.pdf')) {
          await for (final p in Printing.raster(Uint8List.fromList(bytes), pages: const [0], dpi: 150).timeout(const Duration(seconds: 60))) {
            bytes = await p.toPng();
            iw = p.width;
            ih = p.height;
            break;
          }
          name = '${name.substring(0, name.length - 4)}.png';
        } else {
          final codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes));
          final f = await codec.getNextFrame();
          iw = f.image.width;
          ih = f.image.height;
        }
        if (bytes.length > 15 * 1024 * 1024) throw Exception('Image trop lourde (15 Mo au plus) : exportez le plan en JPG.');
        await sync.sync();
        r = await session.api.uploadForm('evenements/events/${event['id']}/plan-bg', {'hall_id': ?hall.id}, 'file', bytes, name);
        // Proportions du plan : on propose d'ajuster la hauteur pour que le fond ne soit pas déformé
        if (iw != null && ih != null && iw > 0 && mounted) {
          final h = (hall.width * ih / iw).roundToDouble();
          if ((h - hall.height).abs() >= 1 && h >= 4) {
            final fit = await confirm(context, tr('Adapter les proportions ?'),
                tr('Le plan importé fait $iw × $ih pixels. Pour qu\'il ne soit pas déformé, l\'espace peut passer à ${_m(hall.width)} × ${_m(h)} m (largeur inchangée). Vérifiez ensuite l\'échelle : la largeur doit correspondre aux mètres réels.'),
                ok: tr('Adapter'));
            if (fit && mounted) {
              await sync.save(hall.id == null ? 'ev_events' : 'ev_halls', {'id': hall.id ?? event['id'], if (hall.id == null) 'plan_rows': h.toInt() else 'height': h.toInt()});
            }
          }
        }
      }
      final data = asMap(r['data']);
      await LocalDb.put('${r['entity']}', data);
      if (mounted) toast(context, tr(remove ? 'Plan en fond retiré.' : 'Plan importé : placez maintenant les stands par-dessus.'));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  KeyEventResult _key(FocusNode n, KeyEvent e, PlanHall hall) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (_sel == null || FocusManager.instance.primaryFocus != _focus) return KeyEventResult.ignored;
    final step = HardwareKeyboard.instance.isShiftPressed ? 1.0 : hall.grid / 2;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
      _delete();
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _nudge(-step, 0, hall);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _nudge(step, 0, hall);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _nudge(0, -step, hall);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      _nudge(0, step, hall);
    } else if (k == LogicalKeyboardKey.escape) {
      setState(() => _sel = null);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('ev_events'),
      builder: (context, _, _) => ValueListenableBuilder(
        valueListenable: LocalDb.listen('ev_halls'),
        builder: (context, _, _) => ValueListenableBuilder(
          valueListenable: LocalDb.listen('ev_spaces'),
          builder: (context, _, _) => ValueListenableBuilder(
            valueListenable: LocalDb.listen('ev_plan_items'),
            builder: (context, _, _) => _build(context),
          ),
        ),
      ),
    );
  }

  Widget _build(BuildContext context) {
    final halls = evHalls(event);
    final i = _hall.clamp(0, halls.length - 1);
    final hall = halls[i];
    final wide = MediaQuery.of(context).size.width >= 900;
    final sel = _selected;
    if (_sel != null && sel == null) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() => _sel = null) : null);
    final panel = sel == null
        ? _HelpPanel(hall: hall)
        : (_selSpace ? _SpacePanel(key: ValueKey('s${sel['id']}-${sel['w']}-${sel['h']}-${sel['rotation']}-${sel['version']}'), event: event, space: sel, hall: hall) : _ItemPanel(key: ValueKey('i${sel['id']}-${sel['w']}-${sel['h']}-${sel['rotation']}-${sel['version']}'), item: sel, hall: hall));
    final tools = Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      FilledButton.icon(onPressed: () => _addSpace(hall), icon: const Icon(Icons.add_box_outlined, size: 18), label: Text(tr('Stand'))),
      OutlinedButton.icon(onPressed: () => generateRowFor(context, event, hall), icon: const Icon(Icons.view_week_outlined, size: 18), label: Text(tr('Rangée'))),
      PopupMenuButton<String>(
        tooltip: tr('Ajouter un élément'),
        onSelected: (k) => _addItem(hall, k),
        itemBuilder: (_) => [
          for (final e in evPlanKinds.entries)
            PopupMenuItem(value: e.key, child: Row(children: [Icon(_kindIcons[e.key] ?? (e.key == 'texte' ? Icons.title : Icons.crop_square), size: 18, color: _kindColors[e.key]), const SizedBox(width: 10), Text(tr(e.value))])),
        ],
        child: Chip(avatar: const Icon(Icons.add_location_alt_outlined, size: 18), label: Text(tr('Élément'))),
      ),
      if (sel != null) ...[
        const SizedBox(width: 6),
        IconButton(tooltip: tr('Pivoter de -15°'), onPressed: () => _rotate(-15), icon: const Icon(Icons.rotate_left)),
        IconButton(tooltip: tr('Pivoter de +15°'), onPressed: () => _rotate(15), icon: const Icon(Icons.rotate_right)),
        IconButton(tooltip: tr('Quart de tour'), onPressed: () => _rotate(90), icon: const Icon(Icons.rotate_90_degrees_cw_outlined)),
        IconButton(tooltip: tr('Dupliquer'), onPressed: () => _selSpace ? _addSpace(hall, copy: sel) : _addItem(hall, '${sel['kind']}', copy: sel), icon: const Icon(Icons.copy_all_outlined)),
        IconButton(tooltip: tr('Supprimer'), onPressed: _delete, icon: const Icon(Icons.delete_outline, color: YColors.danger)),
      ],
      const SizedBox(width: 6),
      FilterChip(label: Text(tr('Magnétisme ${_m(hall.grid)} m')), selected: _snap, onSelected: (v) => setState(() => _snap = v)),
    ]);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Plan de masse — ${event['name'] ?? ''}')),
        actions: [
          if (_busy) const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          IconButton(tooltip: tr('Exporter en PDF'), onPressed: () => exportPlanPdf(context, event, hall.id), icon: const Icon(Icons.picture_as_pdf_outlined)),
          FilledButton.tonal(onPressed: () => Navigator.pop(context), child: Text(tr('Terminé'))),
          const SizedBox(width: 10),
        ],
      ),
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: (n, e) => _key(n, e, hall),
        child: Column(children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: YColors.line))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (var k = 0; k < halls.length; k++)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(tr('${halls[k].name} · ${_m(halls[k].width)}×${_m(halls[k].height)} m')),
                        selected: k == i,
                        onSelected: (_) => setState(() => (_hall = k, _sel = null)),
                      ),
                    ),
                  IconButton(tooltip: tr('Réglages de cet espace (nom, taille, échelle)'), onPressed: () => _hallSettings(hall), icon: const Icon(Icons.tune)),
                  IconButton(tooltip: tr(hall.bgUrl == null ? 'Importer le plan réel (image ou PDF)' : 'Remplacer le plan en fond'), onPressed: _busy ? null : () => _background(hall), icon: const Icon(Icons.wallpaper_outlined)),
                  if (hall.bgUrl != null) IconButton(tooltip: tr('Retirer le plan en fond'), onPressed: _busy ? null : () => _background(hall, remove: true), icon: const Icon(Icons.hide_image_outlined)),
                  TextButton.icon(onPressed: () => _hallSettings(null), icon: const Icon(Icons.add, size: 18), label: Text(tr('Nouvel espace'))),
                ]),
              ),
              const SizedBox(height: 6),
              tools,
            ]),
          ),
          Expanded(
            child: Row(children: [
              Expanded(
                child: Stack(children: [
                  Positioned.fill(
                    child: FloorCanvas(
                      event: event,
                      hall: hall,
                      editing: true,
                      selected: _sel,
                      snap: _snap,
                      controller: _c,
                      onSelect: (id, isSpace) {
                        _focus.requestFocus();
                        setState(() => (_sel = id, _selSpace = isSpace));
                      },
                      onChange: _onChange,
                    ),
                  ),
                  Positioned(right: 8, top: 8, child: _ZoomButtons(_c)),
                ]),
              ),
              if (wide) Container(width: 320, decoration: BoxDecoration(border: Border(left: BorderSide(color: YColors.line))), child: panel),
            ]),
          ),
          if (!wide) Container(constraints: const BoxConstraints(maxHeight: 280), decoration: BoxDecoration(border: Border(top: BorderSide(color: YColors.line))), child: panel),
        ]),
      ),
    );
  }
}

/// Rangée de stands : même assistant que l'onglet Plan, dans l'espace affiché.
Future<void> generateRowFor(BuildContext context, Map<String, dynamic> event, PlanHall hall) => generateRow(context, event, hallId: hall.id);

class _HelpPanel extends StatelessWidget {
  const _HelpPanel({required this.hall});
  final PlanHall hall;

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(14), children: [
        const EvTip(
            'Importez le plan réel du lieu (icône image, PDF accepté), réglez la taille de l\'espace en mètres, puis ajoutez les stands et les éléments (entrées, scène, toilettes…) par-dessus.'),
        _line(Icons.touch_app_outlined, 'Touchez un élément pour le sélectionner, faites-le glisser pour le déplacer.'),
        _line(Icons.open_in_full, 'Carré bleu (coin) : redimensionner · rond bleu (au-dessus) : pivoter.'),
        _line(Icons.keyboard_outlined, 'Clavier : flèches pour ajuster (Maj = 1 m), Suppr pour supprimer, Échap pour désélectionner.'),
        _line(Icons.zoom_in, 'Molette, pincement ou boutons + / − pour zoomer ; glissez le fond pour vous déplacer.'),
        _line(Icons.layers_outlined, 'Plusieurs espaces : un par hall, extérieur ou étage (« Nouvel espace »).'),
        _line(Icons.palette_outlined, 'Les couleurs des stands sont celles des catégories (réglages de l\'événement).'),
      ]);

  Widget _line(IconData i, String t) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(i, size: 18, color: YColors.blue), const SizedBox(width: 10), Expanded(child: Text(tr(t), style: const TextStyle(fontSize: 13)))]),
      );
}

class _SpacePanel extends StatefulWidget {
  const _SpacePanel({super.key, required this.event, required this.space, required this.hall});
  final Map<String, dynamic> event, space;
  final PlanHall hall;

  @override
  State<_SpacePanel> createState() => _SpacePanelState();
}

class _SpacePanelState extends State<_SpacePanel> {
  late final s = widget.space;
  late final _c = {
    'code': TextEditingController(text: '${s['code'] ?? ''}'),
    'w': TextEditingController(text: _m(_d(s['w']))),
    'h': TextEditingController(text: _m(_d(s['h']))),
    'price': TextEditingController(text: _m(_d(s['price']))),
    'zone': TextEditingController(text: '${s['zone'] ?? ''}'),
    'rotation': TextEditingController(text: '${_d(s['rotation']).toInt()}'),
  };
  late String? _cat = s['category'] as String?;
  late bool _blocked = s['blocked'] == true;

  double _n(String k) => toDouble(_c[k]!.text.replaceAll(',', '.'));

  Future<void> _apply() async {
    final w = _n('w'), h = _n('h');
    if (_c['code']!.text.trim().isEmpty) return toast(context, tr('Indiquez le numéro du stand.'), error: true);
    if (w < .5 || h < .5) return toast(context, tr('Dimensions de 0,5 m au moins.'), error: true);
    if (_d(s['x']) + w > widget.hall.width + .01 || _d(s['y']) + h > widget.hall.height + .01) return toast(context, tr('Le stand dépasserait du plan : déplacez-le d\'abord.'), error: true);
    await context.read<SyncEngine>().save('ev_spaces', {
      'id': s['id'], 'code': _c['code']!.text.trim(), 'category': _cat, 'w': w, 'h': h, 'width_m': w, 'depth_m': h, 'price': _n('price'),
      'zone': _c['zone']!.text.trim().isEmpty ? null : _c['zone']!.text.trim(), 'blocked': _blocked, 'rotation': ((_n('rotation').round() % 360) + 360) % 360,
    });
    if (mounted) toast(context, tr('Stand enregistré.'));
  }

  @override
  Widget build(BuildContext context) {
    final cats = [for (final c in (widget.event['categories'] as List? ?? const [])) asMap(c)];
    final cur = '${widget.event['currency'] ?? context.read<Session>().currency}';
    final b = evOccupancy('${widget.event['id']}')['${s['id']}'];
    Widget f(String k, String l, {String? suffix}) => Expanded(
        child: Field(label: tr(l), child: TextField(controller: _c[k], keyboardType: k == 'code' || k == 'zone' ? null : const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(isDense: true, suffixText: suffix), onSubmitted: (_) => _apply())));
    return ListView(padding: const EdgeInsets.all(14), children: [
      Text(tr('Stand ${s['code']}'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      if (b != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(tr('Réservé : ${b['exhibitor_name'] ?? b['partner_name'] ?? ''}'), style: const TextStyle(color: YColors.blue))),
      const SizedBox(height: 8),
      Row(children: [f('code', 'Numéro'), const SizedBox(width: 8), f('zone', 'Zone')]),
      Field(
        label: tr('Catégorie'),
        child: YDropdown<String?>(
          isExpanded: true,
          initialValue: cats.any((c) => c['name'] == _cat) ? _cat : null,
          items: [DropdownMenuItem(value: null, child: Text(tr('Aucune'))), for (final c in cats) DropdownMenuItem(value: '${c['name']}', child: Row(children: [Container(width: 12, height: 12, color: _hex(c['color'], YColors.blue)), const SizedBox(width: 8), Flexible(child: Text(tr('${c['name']}'), overflow: TextOverflow.ellipsis))]))],
          onChanged: (v) => setState(() {
            _cat = v;
            final cp = cats.where((c) => c['name'] == v).firstOrNull?['price'];
            if (cp != null && _n('price') == 0) _c['price']!.text = _m(_d(cp));
          }),
        ),
      ),
      Row(children: [f('w', 'Largeur', suffix: 'm'), const SizedBox(width: 8), f('h', 'Profondeur', suffix: 'm')]),
      Text(tr('Surface ${_m(_n('w') * _n('h'))} m²'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
      Row(children: [f('price', 'Prix HT', suffix: cur == 'XOF' ? 'F' : cur), const SizedBox(width: 8), f('rotation', 'Rotation', suffix: '°')]),
      SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(tr('Indisponible à la vente')), value: _blocked, onChanged: (v) => setState(() => _blocked = v)),
      Text(tr('Position : ${_m(_d(widget.space['x']))} m × ${_m(_d(widget.space['y']))} m depuis le coin haut-gauche'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
      const SizedBox(height: 10),
      FilledButton(onPressed: _apply, child: Text(tr('Appliquer'))),
    ]);
  }
}

class _ItemPanel extends StatefulWidget {
  const _ItemPanel({super.key, required this.item, required this.hall});
  final Map<String, dynamic> item;
  final PlanHall hall;

  @override
  State<_ItemPanel> createState() => _ItemPanelState();
}

class _ItemPanelState extends State<_ItemPanel> {
  late final i = widget.item;
  late String _kind = '${i['kind'] ?? 'zone'}';
  late String? _color = i['color'] as String?;
  late final _c = {
    'label': TextEditingController(text: '${i['label'] ?? ''}'),
    'w': TextEditingController(text: _m(_d(i['w']))),
    'h': TextEditingController(text: _m(_d(i['h']))),
    'rotation': TextEditingController(text: '${_d(i['rotation']).toInt()}'),
  };

  double _n(String k) => toDouble(_c[k]!.text.replaceAll(',', '.'));

  Future<void> _apply() async {
    final w = _n('w'), h = _n('h');
    if (w < .1 || h < .1) return toast(context, tr('Dimensions trop petites.'), error: true);
    if (_d(i['x']) + w > widget.hall.width + .01 || _d(i['y']) + h > widget.hall.height + .01) return toast(context, tr('L\'élément dépasserait du plan : déplacez-le d\'abord.'), error: true);
    await context.read<SyncEngine>().save('ev_plan_items', {
      'id': i['id'], 'kind': _kind, 'label': _c['label']!.text.trim().isEmpty ? null : _c['label']!.text.trim(), 'color': _color,
      'w': w, 'h': h, 'rotation': ((_n('rotation').round() % 360) + 360) % 360,
    });
    if (mounted) toast(context, tr('Élément enregistré.'));
  }

  @override
  Widget build(BuildContext context) {
    Widget f(String k, String l, {String? suffix}) =>
        Expanded(child: Field(label: tr(l), child: TextField(controller: _c[k], keyboardType: k == 'label' ? null : const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(isDense: true, suffixText: suffix), onSubmitted: (_) => _apply())));
    return ListView(padding: const EdgeInsets.all(14), children: [
      Text(tr(evPlanKinds[_kind] ?? 'Élément'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 8),
      Field(
        label: tr('Type'),
        child: YDropdown<String>(
          isExpanded: true,
          initialValue: evPlanKinds.containsKey(_kind) ? _kind : 'zone',
          items: [for (final e in evPlanKinds.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))],
          onChanged: (v) => setState(() => _kind = v ?? _kind),
        ),
      ),
      Row(children: [f('label', 'Libellé')]),
      Field(
        label: tr('Couleur'),
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          ChoiceChip(label: Text(tr('Auto')), selected: _color == null, onSelected: (_) => setState(() => _color = null)),
          for (final c in evPlanPalette)
            InkWell(
              onTap: () => setState(() => _color = c),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: _hex(c, Colors.grey), borderRadius: BorderRadius.circular(6), border: Border.all(color: _color == c ? YColors.night : YColors.line, width: _color == c ? 3 : 1)),
              ),
            ),
        ]),
      ),
      Row(children: [f('w', 'Largeur', suffix: 'm'), const SizedBox(width: 8), f('h', 'Hauteur', suffix: 'm'), const SizedBox(width: 8), f('rotation', 'Rotation', suffix: '°')]),
      const SizedBox(height: 10),
      FilledButton(onPressed: _apply, child: Text(tr('Appliquer'))),
    ]);
  }
}

class _HallDialog extends StatefulWidget {
  const _HallDialog({this.hall});
  final PlanHall? hall;

  @override
  State<_HallDialog> createState() => _HallDialogState();
}

class _HallDialogState extends State<_HallDialog> {
  late final _c = {
    'name': TextEditingController(text: widget.hall?.name ?? ''),
    'width': TextEditingController(text: _m(widget.hall?.width ?? 40)),
    'height': TextEditingController(text: _m(widget.hall?.height ?? 25)),
    'grid': TextEditingController(text: _m(widget.hall?.grid ?? 1)),
  };

  @override
  Widget build(BuildContext context) {
    final h = widget.hall;
    Widget f(String k, String l, {String? suffix}) => Expanded(
        child: Field(label: tr(l), child: TextField(controller: _c[k], keyboardType: k == 'name' ? null : const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(suffixText: suffix))));
    return YAlertDialog(
      title: Text(tr(h == null ? 'Nouvel espace' : 'Réglages de l\'espace')),
      content: SizedBox(
        width: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Un espace par hall, salle, extérieur ou étage. Sa taille est en mètres réels : c\'est l\'échelle du plan.'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13)),
          const SizedBox(height: 8),
          Row(children: [f('name', 'Nom (ex. : Salle d\'exposition)')]),
          Row(children: [f('width', 'Largeur', suffix: 'm'), const SizedBox(width: 8), f('height', 'Hauteur', suffix: 'm'), const SizedBox(width: 8), f('grid', 'Magnétisme', suffix: 'm')]),
        ]),
      ),
      actions: [
        if (h?.id != null) TextButton(style: TextButton.styleFrom(foregroundColor: YColors.danger), onPressed: () => Navigator.pop(context, {'delete': true}), child: Text(tr('Supprimer l\'espace'))),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(
          onPressed: () {
            final n = _c['name']!.text.trim();
            final w = toDouble(_c['width']!.text.replaceAll(',', '.')).round(), hh = toDouble(_c['height']!.text.replaceAll(',', '.')).round();
            final g = toDouble(_c['grid']!.text.replaceAll(',', '.'));
            if (n.isEmpty) return toast(context, tr('Indiquez le nom.'), error: true);
            if (w < 4 || hh < 4 || w > 2000 || hh > 2000) return toast(context, tr('Taille entre 4 et 2000 m.'), error: true);
            Navigator.pop(context, {'name': n, 'width': w, 'height': hh, 'grid': g < .25 ? .25 : (g > 20 ? 20.0 : g)});
          },
          child: Text(tr('Enregistrer')),
        ),
      ],
    );
  }
}

/// Lien public du plan à partager (réutilisé par l'écran Événements).
void openPublicPlan(Map<String, dynamic> event) {
  if (event['plan_url'] != null) safeLaunchUrl(Uri.parse('${event['plan_url']}'), mode: LaunchMode.externalApplication);
}
