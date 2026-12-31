import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle, Uint8List;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart' show networkImage;

import '../core/amount_words.dart';
import '../core/custom_fields.dart';
import '../core/vat.dart';
import '../core/fne.dart';
import '../core/local_db.dart';
import '../state/session.dart';
import '../ui/screens/documents_screen.dart';
import '../ui/screens/document_editor.dart' show paymentMethods;
import '../ui/widgets/common.dart';
import '../i18n/i18n.dart';
import '../ui/widgets/pdf_viewer.dart';
import 'doc_templates.dart';
import '../core/json.dart';

/// Génère le PDF d'un document (facture, devis…) entièrement en local :
/// impression et export fonctionnent sans connexion.
Future<void> printDocument({
  required Session session,
  required DocConfig config,
  required Map<String, dynamic> doc,
  List<Map<String, dynamic>> payments = const [],
}) async {
  final bytes = await buildDocumentPdf(session: session, config: config, doc: doc, payments: payments);
  final number = doc['number'] ?? ((doc['status'] ?? 'draft') == 'draft' ? 'BROUILLON' : (doc['reference'] != null && '${doc['reference']}'.isNotEmpty ? 'N° ${doc['reference']}' : 'EN ATTENTE DE NUMÉRO'));
  await previewPdf(name: '${config.types[doc['type']]} $number.pdf', onLayout: (_) async => bytes);
}

/// Logo mis en cache (une seule requête par session ; ignoré hors connexion).
final _logoCache = <String, pw.ImageProvider?>{};

Future<pw.ImageProvider?> _logo(String url) async {
  if (!url.startsWith('http')) return null;
  if (_logoCache.containsKey(url)) return _logoCache[url];
  try {
    return _logoCache[url] = await networkImage(url).timeout(const Duration(seconds: 5));
  } catch (_) {
    return _logoCache[url] = null;
  }
}

PdfColor _hex(dynamic v, String fallback) {
  final s = '${v ?? ''}'.trim();
  try {
    return PdfColor.fromHex(RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(s) ? (s.startsWith('#') ? s : '#$s') : fallback);
  } catch (_) {
    return PdfColor.fromHex(fallback);
  }
}

/// Couleur mélangée avec du blanc (teinte claire pour fonds).
PdfColor _tint(PdfColor c, double t) => PdfColor(c.red + (1 - c.red) * t, c.green + (1 - c.green) * t, c.blue + (1 - c.blue) * t);

/// Texte lisible sur une couleur de fond.
PdfColor _on(PdfColor c) => (0.299 * c.red + 0.587 * c.green + 0.114 * c.blue) > 0.62 ? PdfColor.fromHex('#111827') : PdfColors.white;

/// Fichier d'une police des modèles (corps ou titres).
String _fontAsset(String? family, String weight) => switch (family) {
      'inter' => 'assets/fonts/Inter-$weight.ttf',
      'lora' => 'assets/fonts/pdf/Lora-$weight.ttf',
      'playfair' => 'assets/fonts/pdf/Playfair-$weight.ttf',
      'poppins' => 'assets/fonts/pdf/Poppins-$weight.ttf',
      _ => 'assets/fonts/Roboto-$weight.ttf',
    };

final _fontCache = <String, pw.Font>{};

Future<pw.Font> _font(String? family, String weight) async {
  final path = _fontAsset(family, weight);
  return _fontCache[path] ??= pw.Font.ttf(await rootBundle.load(path));
}

/// Hauteur (depuis le haut de la page) des décors qui portent l'en-tête « sur fond ».
const _bandHeight = 172.0;

/// Décors de page (arrière-plan) des modèles : bandeau, vague, oblique, cercles, frise, cadre, filets.
/// Repère PDF : origine en bas à gauche. Sur les pages suivantes, seul un rappel discret reste en haut.
void _paintDecor(PdfGraphics c, PdfPoint size, String decor, PdfColor primary, PdfColor accent, PdfColor third, bool first) {
  final w = size.x, h = size.y;
  void rect(double x, double y, double rw, double rh, PdfColor col) => c
    ..setFillColor(col)
    ..drawRect(x, y, rw, rh)
    ..fillPath();
  void poly(List<List<double>> pts, PdfColor col) {
    c
      ..setFillColor(col)
      ..moveTo(pts.first[0], pts.first[1]);
    for (final p in pts.skip(1)) {
      c.lineTo(p[0], p[1]);
    }
    c
      ..closePath()
      ..fillPath();
  }

  void circle(double x, double y, double r, PdfColor col) => c
    ..setFillColor(col)
    ..drawEllipse(x, y, r, r)
    ..fillPath();

  switch (decor) {
    case 'band':
      if (!first) return rect(0, h - 10, w, 10, primary);
      rect(0, h - _bandHeight, w, _bandHeight, primary);
      rect(0, h - _bandHeight - 4, w, 4, accent);
      rect(0, 0, w, 8, primary);
    case 'wave':
      if (!first) return rect(0, h - 10, w, 10, primary);
      // Vague du haut : fond plein, bord inférieur ondulé, liseré d'accent qui suit la vague
      void wave(double base, PdfColor col) {
        c
          ..setFillColor(col)
          ..moveTo(0, h)
          ..lineTo(w, h)
          ..lineTo(w, h - base + 18)
          ..curveTo(w * .72, h - base - 26, w * .45, h - base + 30, w * .22, h - base - 4)
          ..curveTo(w * .12, h - base - 18, w * .05, h - base - 10, 0, h - base + 2)
          ..closePath()
          ..fillPath();
      }
      wave(_bandHeight - 2, accent);
      wave(_bandHeight - 10, primary);
      // Vague du bas, sous le pied de page
      c
        ..setFillColor(_tint(primary, .82))
        ..moveTo(0, 0)
        ..lineTo(0, 22)
        ..curveTo(w * .3, 40, w * .6, 4, w, 26)
        ..lineTo(w, 0)
        ..closePath()
        ..fillPath();
    case 'diagonal':
      if (!first) return rect(0, h - 10, w, 10, primary);
      poly([
        [0, h],
        [w, h],
        [w, h - _bandHeight - 12],
        [0, h - _bandHeight + 22],
      ], accent);
      poly([
        [0, h],
        [w, h],
        [w, h - _bandHeight - 4],
        [0, h - _bandHeight + 30],
      ], primary);
      poly([
        [w, 0],
        [w - 150, 0],
        [w, 46],
      ], accent);
      poly([
        [w, 0],
        [w - 90, 0],
        [w, 28],
      ], primary);
    case 'circles':
      // Cercles teintés, en partie hors de la page : lisibles sous le texte
      if (first) {
        circle(w - 30, h - 20, 150, _tint(primary, .9));
        circle(w - 215, h - 18, 30, _tint(accent, .78));
        circle(w + 20, h - 150, 44, _tint(accent, .86));
      } else {
        circle(w - 10, h - 10, 70, _tint(primary, .92));
      }
      circle(-30, 60, 110, _tint(primary, .93));
      circle(60, 20, 34, _tint(accent, .82));
    case 'kente':
      // Frise inspirée des tissages : blocs de couleurs alternés, petits carrés intérieurs
      void frieze(double y, double fh) {
        const seg = 28.0;
        final cols = [primary, accent, third, accent];
        var i = 0;
        for (var x = 0.0; x < w; x += seg, i++) {
          final col = cols[i % cols.length];
          rect(x, y, seg, fh, col);
          final inner = i.isEven ? third == col ? accent : third : primary == col ? accent : primary;
          final q = fh / 3;
          rect(x + seg / 2 - q / 2, y + q, q, q, inner);
          rect(x + 2, y + fh - 3, seg - 4, 1.2, PdfColors.white);
          rect(x + 2, y + 1.8, seg - 4, 1.2, PdfColors.white);
        }
      }
      frieze(h - (first ? 22 : 12), first ? 22 : 12);
      frieze(0, 12);
    case 'frame':
      // Double cadre fin et coins marqués
      c
        ..setStrokeColor(primary)
        ..setLineWidth(1.4)
        ..drawRect(16, 16, w - 32, h - 32)
        ..strokePath()
        ..setStrokeColor(accent)
        ..setLineWidth(.6)
        ..drawRect(21, 21, w - 42, h - 42)
        ..strokePath();
      for (final p in [
        [12.0, 12.0],
        [w - 20, 12.0],
        [12.0, h - 20],
        [w - 20, h - 20],
      ]) {
        rect(p[0], p[1], 8, 8, accent);
      }
    case 'arc':
      // En-tête foncé au bord inférieur arrondi, liseré d'accent, quart de cercle en pied
      if (!first) return rect(0, h - 10, w, 10, primary);
      void arc(double base, PdfColor col) {
        c
          ..setFillColor(col)
          ..moveTo(0, h)
          ..lineTo(w, h)
          ..lineTo(w, h - base + 30)
          ..curveTo(w * .66, h - base - 34, w * .3, h - base - 34, 0, h - base + 30)
          ..closePath()
          ..fillPath();
      }
      arc(_bandHeight + 4, accent);
      arc(_bandHeight - 3, primary);
      circle(w + 6, -6, 70, _tint(accent, .55));
      circle(w + 6, -6, 46, primary);
    case 'corners':
      // Triangles superposés dans les coins (haut droit, bas gauche) : en-tête clair
      if (first) {
        poly([
          [w, h],
          [w - 165, h],
          [w, h - 118],
        ], _tint(primary, .88));
        poly([
          [w, h],
          [w - 92, h],
          [w, h - 66],
        ], accent);
        poly([
          [w, h],
          [w - 48, h],
          [w, h - 35],
        ], primary);
      } else {
        poly([
          [w, h],
          [w - 70, h],
          [w, h - 50],
        ], primary);
      }
      poly([
        [0, 0],
        [190, 0],
        [0, 120],
      ], _tint(primary, .9));
      poly([
        [0, 0],
        [104, 0],
        [0, 66],
      ], accent);
      poly([
        [0, 0],
        [52, 0],
        [0, 34],
      ], primary);
    case 'stripes':
      rect(0, h - 10, w, 10, primary);
      rect(0, h - 14, w, 2.5, accent);
      rect(0, h - 17, w, 1, _tint(primary, .6));
      rect(0, 0, w, 6, primary);
      rect(0, 8, w, 1.5, accent);
  }
}

/// Décors qui posent un fond foncé sous l'en-tête (texte de l'en-tête en clair).
const _darkTopDecors = {'band', 'wave', 'diagonal', 'arc'};

/// PDF du document (impression, envoi par e-mail ou WhatsApp).
/// [template] : spécification imposée (aperçu du studio) ; sinon modèle du document ou par défaut.
/// Images des cachets / signatures apposés (référencées par empreinte) : en cache sur l'appareil, sinon demandées
/// au serveur (le PDF reste disponible hors ligne une fois le document ouvert en ligne).
Future<Map<String, String>> _stampImages(Session session, Map<String, dynamic> doc) async {
  final shas = [for (final x in (doc['stamps'] as List? ?? const [])) if (x is Map && x['image_sha'] is String) '${x['image_sha']}'];
  final out = <String, String>{};
  final missing = <String>[];
  for (final sha in shas) {
    final c = LocalDb.state().get('stamp_img_$sha');
    c is String ? out[sha] = c : missing.add(sha);
  }
  if (missing.isNotEmpty) {
    try {
      final r = asMap(await session.api.get('ventes/stamps/images', query: {'sha[]': missing}));
      asMap(r['data']).forEach((k, v) {
        out[k] = '$v';
        LocalDb.state().put('stamp_img_$k', '$v');
      });
    } catch (_) {}
  }
  return out;
}

Future<Uint8List> buildDocumentPdf({
  required Session session,
  required DocConfig config,
  required Map<String, dynamic> doc,
  List<Map<String, dynamic>> payments = const [],
  Map<String, dynamic>? template,
}) async {
  final spec = template ?? resolveTemplate(session, doc, config.entity);
  final stampImages = await _stampImages(session, doc);
  final style = asMap(spec['style']);
  final blocks = [for (final b in (spec['blocks'] as List? ?? defaultBlocks)) if (b is Map && b['hidden'] != true) Map<String, dynamic>.from(b)];
  final titles = asMap(spec['titles']);

  final regular = await _font(style['font'] as String?, 'Regular');
  final bold = await _font(style['font'] as String?, 'Bold');
  // Police des titres (nom de la société, titre du document) : celle du corps si aucune n'est choisie
  final titleFontName = '${style['title_font'] ?? ''}';
  final titleFont = titleFontName.isEmpty ? bold : await _font(titleFontName, 'Bold');
  final company = session.company;
  final currency = '${doc['currency'] ?? session.currency}';
  final rate = toDouble(doc['exchange_rate'] ?? 1);
  final primary = _hex(style['primary'], '#0B1B3A');
  final accent = _hex(style['accent'], '#FFC531');
  final grey = PdfColor.fromHex('#5B6B85');
  final radius = toDouble(style['radius'] ?? 6);
  final third = _hex(style['third'], '#C1272D');
  final decor = '${style['decor'] ?? 'none'}';
  final totalsStyle = '${style['totals'] ?? 'tint'}';
  // En-tête « sur fond » : seulement sur un décor foncé ; sinon on retombe sur le cartouche
  var headerStyle = '${style['header'] ?? 'box'}';
  if (headerStyle == 'overlay' && !_darkTopDecors.contains(decor)) headerStyle = 'box';
  final tableStyle = '${style['table'] ?? 'dark'}';
  pw.TextStyle titleStyle({PdfColor? color, double size = 16, double spacing = 0}) =>
      pw.TextStyle(font: titleFont, fontBold: titleFont, fontWeight: pw.FontWeight.bold, color: color, fontSize: size, letterSpacing: spacing);

  final typeLabel = '${titles[doc['type']] ?? (config.types[doc['type']] ?? 'Document').toUpperCase()}';
  final docNumber = doc['number'] ?? ((doc['status'] ?? 'draft') == 'draft' ? 'BROUILLON' : (doc['reference'] != null && '${doc['reference']}'.isNotEmpty ? 'N° ${doc['reference']}' : 'EN ATTENTE DE NUMÉRO'));
  final partner = LocalDb.get('partners', doc['partner_id'] as String?);
  final lines = List<Map<String, dynamic>>.from((doc['lines'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)));

  final sale = config.entity == 'sales_documents';
  final settings = session.companySettings;
  // TVA : colonnes masquées et mention légale quand la société n'est pas assujettie (ventes sans aucune TVA)
  final noVat = sale && !vatSubject(session) && toDouble(doc['tax_total']) == 0;
  final regime = settings['tax_regime'];
  // Mode de règlement : celui de la facture, sinon les paiements reçus, sinon le mode par défaut de la société
  final payModes = <String>{
    if (doc['payment_method'] != null) '${paymentMethods[doc['payment_method']] ?? doc['payment_method']}',
    if (doc['payment_method'] == null) for (final p in payments) '${paymentMethods[p['method']] ?? p['method']}',
  };
  if (payModes.isEmpty && sale && paymentMethods.containsKey(settings['default_payment_method'])) payModes.add(paymentMethods[settings['default_payment_method']]!);
  final receiptBox = sale && ['invoice', 'delivery', 'order'].contains(doc['type']) && ((doc['receipt_box'] as bool?) ?? settings['invoice_receipt_box'] == true);
  final words = sale && ['invoice', 'proforma', 'quote', 'credit_note', 'deposit'].contains(doc['type']) && settings['invoice_amount_words'] != false && toDouble(doc['total']) > 0;
  // Comptes bancaires imprimés : celui choisi sur la facture, sinon tous ceux « sur les factures »
  final allBanks = invoiceBanks(session);
  final chosenBanks = doc['bank_account'] == null ? allBanks : allBanks.where((b) => bankKey(b) == doc['bank_account']).toList();
  final banks = chosenBanks.isEmpty ? allBanks : chosenBanks;
  final firstBank = banks.firstOrNull;
  final capital = toDouble(settings['capital']);
  final legal = [
    if (settings['legal_form'] != null) '${settings['legal_form']}',
    if (capital > 0) 'au capital de ${money(capital, session.currency)}',
  ].join(' ');
  // Document pas encore validé (un brouillon pas encore synchronisé n'a pas de statut)
  final isDraft = (doc['status'] ?? 'draft') == 'draft' && doc['number'] == null;
  final logo = await _logo('${company['logo_url'] ?? ''}');
  // TVA ventilée par taux (comme l'exige une facture avec plusieurs taux)
  final vatByRate = <double, double>{};
  for (final l in lines) {
    final r = toDouble(l['tax_rate']);
    if (r > 0) vatByRate[r] = (vatByRate[r] ?? 0) + toDouble(l['tax_amount']);
  }
  final docWord = switch (doc['type']) {
    'quote' => 'le présent devis',
    'proforma' => 'la présente facture proforma',
    'credit_note' => 'le présent avoir',
    'deposit' => 'la présente facture d\'acompte',
    _ => 'la présente facture',
  };
  final offer = ['quote', 'proforma'].contains(doc['type']);

  final pdf = pw.Document(version: PdfVersion.pdf_1_4, theme: pw.ThemeData.withFont(base: regular, bold: bold));

  pw.Widget kv(String k, String v, {bool strong = false, PdfColor? color, double? size}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(tr(k), style: pw.TextStyle(fontWeight: strong ? pw.FontWeight.bold : null, color: color ?? (strong ? primary : null), fontSize: size))),
          pw.Text(tr(v), style: pw.TextStyle(fontWeight: strong ? pw.FontWeight.bold : null, color: color ?? (strong ? primary : null), fontSize: size)),
        ]),
      );

  pw.Widget boxed(pw.Widget child, {PdfColor? border, PdfColor? fill}) => pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(color: fill, border: pw.Border.all(color: border ?? PdfColors.grey300), borderRadius: pw.BorderRadius.circular(radius.clamp(0, 8))),
        child: child,
      );

  // ---------- Blocs ----------

  List<pw.Widget> companyLines({PdfColor? color, pw.CrossAxisAlignment align = pw.CrossAxisAlignment.start, bool showName = true}) {
    final c = color ?? PdfColors.black;
    final small = pw.TextStyle(color: color == null ? grey : _tint(color, .15), fontSize: 9);
    return [
      if (showName) pw.Text(tr('${company['name'] ?? ''}'), style: titleStyle(size: 18, color: color ?? primary)),
      if (legal.isNotEmpty) pw.Text(tr(legal), style: small),
      if (company['address'] != null) pw.Text(tr('${company['address']}'), style: pw.TextStyle(color: c)),
      if (company['city'] != null) pw.Text(tr('${company['city']}'), style: pw.TextStyle(color: c)),
      if (company['phone'] != null) pw.Text(tr('Tél. ${company['phone']}'), style: pw.TextStyle(color: c)),
      if (company['email'] != null) pw.Text(tr('${company['email']}'), style: pw.TextStyle(color: c)),
    ];
  }

  List<pw.Widget> titleLines(PdfColor titleColor, PdfColor textColor, {pw.CrossAxisAlignment align = pw.CrossAxisAlignment.end, double size = 16}) => [
        pw.Text(tr(typeLabel), style: titleStyle(color: titleColor, size: size)),
        pw.Text(tr('$docNumber'), style: pw.TextStyle(color: textColor)),
        pw.SizedBox(height: 4),
        pw.Text(tr('Date : ${dateFr(doc['date'])}'), style: pw.TextStyle(color: textColor, fontSize: 9)),
        if (doc['due_date'] != null) pw.Text(tr('${offer ? 'Valable jusqu\'au' : 'Échéance'} : ${dateFr(doc['due_date'])}'), style: pw.TextStyle(color: textColor, fontSize: 9)),
      ];

  pw.Widget? logoW(double h) => logo == null ? null : pw.Image(logo, height: h, fit: pw.BoxFit.contain);

  List<pw.Widget> header() {
    switch (headerStyle) {
      case 'plain':
        return [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [if (logo != null) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 6), child: logoW(48)), ...companyLines()])),
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: titleLines(primary, PdfColors.black, size: 22)),
          ]),
          pw.SizedBox(height: 8),
          pw.Divider(color: accent, thickness: 1.2),
        ];
      case 'band':
        final on = _on(primary);
        return [
          pw.Container(
            padding: const pw.EdgeInsets.all(16),
            decoration: pw.BoxDecoration(color: primary, borderRadius: pw.BorderRadius.circular(radius)),
            child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              if (logo != null) pw.Padding(padding: const pw.EdgeInsets.only(right: 12), child: pw.Container(padding: const pw.EdgeInsets.all(4), color: PdfColors.white, child: logoW(44))),
              pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: companyLines(color: on))),
              pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: titleLines(accent == primary ? on : accent, on, size: 18)),
            ]),
          ),
        ];
      case 'centered':
        return [
          pw.Center(child: pw.Column(children: [
            if (logo != null) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 6), child: logoW(56)),
            pw.Text(tr('${company['name'] ?? ''}'), style: titleStyle(size: 20, color: primary, spacing: 1.5)),
            if (legal.isNotEmpty) pw.Text(tr(legal), style: pw.TextStyle(color: grey, fontSize: 9)),
            pw.Text(
              tr([company['address'], company['city'], if (company['phone'] != null) 'Tél. ${company['phone']}', company['email']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
              style: pw.TextStyle(color: grey, fontSize: 9),
              textAlign: pw.TextAlign.center,
            ),
            pw.SizedBox(height: 12),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
              pw.Container(width: 60, height: 1, color: accent),
              pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 10), child: pw.Text(tr(typeLabel), style: titleStyle(color: accent, size: 16, spacing: 2))),
              pw.Container(width: 60, height: 1, color: accent),
            ]),
            pw.SizedBox(height: 4),
            pw.Text(tr('N° $docNumber · ${dateFr(doc['date'])}${doc['due_date'] != null ? ' · ${offer ? 'valable jusqu\'au' : 'échéance'} ${dateFr(doc['due_date'])}' : ''}'), style: pw.TextStyle(fontSize: 9, color: grey)),
          ])),
        ];
      case 'split':
        final on = _on(primary);
        return [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(
              flex: 3,
              child: pw.Container(
                height: logo != null ? 150 : 110,
                padding: const pw.EdgeInsets.all(14),
                decoration: pw.BoxDecoration(color: _tint(primary, .9), borderRadius: pw.BorderRadius.horizontal(left: pw.Radius.circular(radius))),
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [if (logo != null) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 6), child: logoW(44)), ...companyLines()]),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Container(
                height: logo != null ? 150 : 110,
                padding: const pw.EdgeInsets.all(14),
                decoration: pw.BoxDecoration(color: primary, borderRadius: pw.BorderRadius.horizontal(right: pw.Radius.circular(radius))),
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, mainAxisAlignment: pw.MainAxisAlignment.center, children: titleLines(on, on, size: 18)),
              ),
            ),
          ]),
          pw.Container(height: 4, color: accent),
        ];
      case 'overlay':
        // Texte posé sur le décor foncé du haut de page (bandeau, vague, oblique)
        final on = _on(primary);
        return [
          pw.SizedBox(
            height: _bandHeight - 36 - 26,
            child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              if (logo != null)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(right: 12),
                  child: pw.Container(padding: const pw.EdgeInsets.all(5), decoration: pw.BoxDecoration(color: PdfColors.white, borderRadius: pw.BorderRadius.circular(radius.clamp(0, 8))), child: logoW(46)),
                ),
              pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: companyLines(color: on))),
              pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: titleLines(accent == primary ? on : accent, on, size: 24)),
            ]),
          ),
          pw.SizedBox(height: 40),
        ];
      case 'stacked':
        // Grand titre, coordonnées à droite, bandeau d'informations avec le montant dû mis en avant
        final due = config.payableTypes.contains(doc['type']) ? toDouble(doc['total']) - toDouble(doc['amount_paid']) : toDouble(doc['total']);
        pw.Widget cell(String label, String value, {bool strong = false}) => pw.Expanded(
              flex: strong ? 3 : 2,
              child: pw.Container(
                height: 50,
                padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                color: strong ? primary : null,
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text(tr(label), style: pw.TextStyle(fontSize: 8, color: strong ? _tint(_on(primary), .2) : grey)),
                  pw.SizedBox(height: 2),
                  pw.Text(tr(value), style: pw.TextStyle(fontSize: strong ? 12 : 10, fontWeight: pw.FontWeight.bold, color: strong ? _on(primary) : null)),
                ]),
              ),
            );
        return [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                if (logo != null) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 10), child: logoW(42)),
                pw.Text(tr(typeLabel), style: titleStyle(color: primary, size: typeLabel.length > 14 ? 26 : 34, spacing: .5)),
                pw.Container(margin: const pw.EdgeInsets.only(top: 4), width: 46, height: 4, color: accent),
              ]),
            ),
            pw.SizedBox(width: 16),
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              pw.Text(tr('${company['name'] ?? ''}'), style: titleStyle(size: 13, color: primary)),
              for (final l in [legal, company['address'], company['city'], if (company['phone'] != null) 'Tél. ${company['phone']}', company['email']])
                if (l != null && '$l'.isNotEmpty) pw.Text(tr('$l'), style: pw.TextStyle(fontSize: 9, color: grey)),
            ]),
          ]),
          pw.SizedBox(height: 16),
          pw.Container(
            decoration: pw.BoxDecoration(border: pw.Border.all(color: _tint(primary, .75)), borderRadius: pw.BorderRadius.circular(radius.clamp(0, 8))),
            child: pw.Row(children: [
              cell('Numéro', '$docNumber'),
              cell('Date', dateFr(doc['date'])),
              if (doc['due_date'] != null) cell(offer ? 'Valable jusqu\'au' : 'Échéance', dateFr(doc['due_date'])),
              cell(offer ? 'Montant' : (config.payableTypes.contains(doc['type']) ? 'Montant dû' : 'Total'), money(due, currency), strong: true),
            ]),
          ),
        ];
      default: // 'box'
        final on = _on(primary);
        return [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [if (logo != null) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 6), child: logoW(54)), ...companyLines()])),
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(color: primary, borderRadius: pw.BorderRadius.circular(radius)),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: titleLines(accent, on)),
            ),
          ]),
        ];
    }
  }

  List<pw.Widget> parties(Map<String, dynamic> b) {
    final box = pw.Container(
      width: b['align'] == 'full' ? null : 240,
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _tint(primary, .75)), borderRadius: pw.BorderRadius.circular(radius.clamp(0, 8))),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(tr(config.partnerLabel.toUpperCase()), style: pw.TextStyle(fontSize: 8, color: primary, fontWeight: pw.FontWeight.bold)),
        pw.Text(tr('${doc['partner_name'] ?? '—'}'), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        if (partner?['address'] != null) pw.Text(tr('${partner!['address']}')),
        if (partner?['city'] != null) pw.Text(tr('${partner!['city']}')),
        if (partner?['phone'] != null) pw.Text(tr('${partner!['phone']}')),
        if (partner?['tax_id'] != null) pw.Text(tr('NCC ${partner!['tax_id']}')),
        if ('${partner?['code'] ?? ''}'.isNotEmpty) pw.Text(tr('Code client : ${partner!['code']}'), style: pw.TextStyle(fontSize: 9, color: grey)),
        for (final f in customFieldsFor('partners'))
          if (f['show_on_pdf'] == true && !customEmpty(asMap(partner?['custom'])['${f['key']}']))
            pw.Text(tr('${f['label']} : ${customDisplay(f, asMap(partner!['custom'])['${f['key']}'])}')),
      ]),
    );
    return [
      pw.SizedBox(height: 20),
      if (b['align'] == 'full')
        box
      else
        pw.Row(children: [if (b['align'] != 'left') pw.Spacer(), box, if (b['align'] == 'left') pw.Spacer()]),
    ];
  }

  List<pw.Widget> info() => [
        if (doc['reference'] != null) ...[pw.SizedBox(height: 8), pw.Text(tr('Référence : ${doc['reference']}'))],
        for (final f in customFieldsFor(config.entity))
          if (f['show_on_pdf'] == true && !customEmpty(asMap(doc['custom'])['${f['key']}']))
            pw.Padding(padding: const pw.EdgeInsets.only(top: 3), child: pw.Text(tr('${f['label']} : ${customDisplay(f, asMap(doc['custom'])['${f['key']}'])}'))),
      ];

  List<pw.Widget> lineTable() {
    final headerBg = switch (tableStyle) {
      'accent' => accent,
      'light' => _tint(primary, .88),
      'lines' => null,
      _ => primary,
    };
    final headerText = headerBg == null ? primary : _on(headerBg);
    return [
      pw.SizedBox(height: 16),
      pw.TableHelper.fromTextArray(
        headers: noVat ? ['Désignation', 'Qté', 'Prix unitaire', 'Remise', 'Total'] : ['Désignation', 'Qté', 'P.U. HT', 'Remise', 'TVA', 'Total TTC'],
        data: [
          for (final l in lines)
            [
              '${l['description']}',
              qty(l['quantity'] as num?) + (l['unit'] != null ? ' ${l['unit']}' : ''),
              money(toDouble(l['unit_price']), currency),
              toDouble(l['discount_percent']) > 0 ? '${number(toDouble(l['discount_percent']))} %' : '',
              if (!noVat) '${number(toDouble(l['tax_rate']))} %',
              money(toDouble(l['total']), currency),
            ],
        ],
        headerAlignments: {0: pw.Alignment.centerLeft},
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: headerText, fontSize: 9),
        headerDecoration: headerBg == null
            ? pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: primary, width: 1.2)))
            : pw.BoxDecoration(color: headerBg, borderRadius: pw.BorderRadius.vertical(top: pw.Radius.circular(radius.clamp(0, 6)))),
        cellStyle: const pw.TextStyle(fontSize: 9),
        cellAlignments: {0: pw.Alignment.centerLeft, 1: pw.Alignment.centerRight, 2: pw.Alignment.centerRight, 3: pw.Alignment.centerRight, 4: pw.Alignment.centerRight, 5: pw.Alignment.centerRight},
        columnWidths: {0: const pw.FlexColumnWidth(4)},
        border: null,
        rowDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey200))),
        oddRowDecoration: tableStyle == 'striped' ? pw.BoxDecoration(color: _tint(primary, .94)) : null,
      ),
    ];
  }

  List<pw.Widget> totals() => [
        pw.SizedBox(height: 16),
        pw.Row(children: [
          pw.Spacer(),
          pw.SizedBox(
            width: 230,
            child: pw.Column(children: [
              if (!noVat) kv('Total HT', money(toDouble(doc['subtotal']), currency)),
              if (toDouble(doc['discount_total']) > 0) kv('dont remises', money(toDouble(doc['discount_total']), currency)),
              if (!noVat && vatByRate.length <= 1) kv(vatByRate.length == 1 ? 'TVA ${vatPct(vatByRate.keys.first)} %' : 'TVA', money(toDouble(doc['tax_total']), currency)),
              if (!noVat && vatByRate.length > 1)
                for (final e in (vatByRate.entries.toList()..sort((a, b) => b.key.compareTo(a.key)))) kv('TVA ${vatPct(e.key)} %', money(e.value, currency)),
              switch (totalsStyle) {
                // Total sur fond plein, en grand
                'solid' => pw.Container(
                    margin: const pw.EdgeInsets.only(top: 6),
                    padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: pw.BoxDecoration(color: primary, borderRadius: pw.BorderRadius.circular(radius.clamp(0, 6))),
                    child: kv(noVat ? 'Total' : 'Total TTC', money(toDouble(doc['total']), currency), strong: true, color: _on(primary), size: 12),
                  ),
                // Total souligné d'un trait d'accent
                'line' => pw.Container(
                    margin: const pw.EdgeInsets.only(top: 6),
                    padding: const pw.EdgeInsets.only(top: 6, bottom: 4),
                    decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: accent, width: 2), bottom: pw.BorderSide(color: accent, width: .6))),
                    child: kv(noVat ? 'Total' : 'Total TTC', money(toDouble(doc['total']), currency), strong: true, size: 12),
                  ),
                _ => pw.Container(
                    margin: const pw.EdgeInsets.only(top: 4),
                    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: pw.BoxDecoration(color: _tint(primary, .9), borderRadius: pw.BorderRadius.circular(radius.clamp(0, 6))),
                    child: kv(noVat ? 'Total' : 'Total TTC', money(toDouble(doc['total']), currency), strong: true),
                  ),
              },
              if (noVat) pw.Padding(padding: const pw.EdgeInsets.only(top: 2), child: pw.Text(tr('TVA non applicable'), style: pw.TextStyle(fontSize: 8, color: grey))),
              if (currency != session.currency && rate > 0) ...[
                pw.SizedBox(height: 2),
                pw.Text(tr('Contrevaleur : ${money(toDouble(doc['total']) * rate, session.currency)} (1 $currency = ${number(rate, decimals: rate == rate.roundToDouble() ? 0 : 3)})'), style: pw.TextStyle(fontSize: 8, color: grey)),
              ],
              if (config.payableTypes.contains(doc['type']) && toDouble(doc['amount_paid']) > 0) ...[
                kv('Déjà réglé', money(toDouble(doc['amount_paid']), currency)),
                kv('Reste à payer', money(toDouble(doc['total']) - toDouble(doc['amount_paid']), currency), strong: true),
              ],
            ]),
          ),
        ]),
      ];

  List<pw.Widget> wordsBlock() => !words
      ? const []
      : [
          pw.SizedBox(height: 12),
          pw.RichText(
            text: pw.TextSpan(style: const pw.TextStyle(fontSize: 9.5), children: [
              pw.TextSpan(text: tr('Arrêté${doc['type'] == 'quote' || doc['type'] == 'credit_note' ? '' : 'e'} $docWord à la somme de : ')),
              pw.TextSpan(text: tr(_cap(amountInWords(toDouble(doc['total']), currency))), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.TextSpan(text: tr(noVat ? '.' : ' TTC.')),
            ]),
          ),
        ];

  List<pw.Widget> notes() {
    final term = doc['payment_term_id'] != null && LocalDb.hasEntity('payment_terms') ? LocalDb.get('payment_terms', '${doc['payment_term_id']}') : null;
    final schedule = ((doc['schedule'] as List?)?.length ?? 0) > 1 ? doc['schedule'] as List : const [];
    if (doc['notes'] == null && term == null && schedule.isEmpty) return const [];
    return [
      pw.SizedBox(height: 10),
      if (doc['notes'] != null) pw.Text(tr('${doc['notes']}'), style: pw.TextStyle(color: grey, fontSize: 9)),
      if (term != null) pw.Padding(padding: const pw.EdgeInsets.only(top: 6), child: pw.Text(tr('Conditions de paiement : ${term['name']}'), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold))),
      for (final i in schedule) pw.Text(tr('• ${dateFr(i['date'])} : ${money(toDouble(i['amount']), currency)}'), style: pw.TextStyle(color: grey, fontSize: 9)),
    ];
  }

  List<pw.Widget> payment() {
    final note = settings['payment_instructions'];
    final showBanks = sale && ['invoice', 'quote', 'proforma', 'deposit', 'order'].contains(doc['type']);
    final qrElsewhere = blocks.any((b) => b['type'] == 'qr');
    if (payModes.isEmpty && (!showBanks || (banks.isEmpty && note == null && (doc['pay_url'] == null || qrElsewhere)))) return const [];
    return [
      pw.SizedBox(height: 14),
      boxed(
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(tr('Règlement'), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: primary)),
          pw.SizedBox(height: 4),
          if (payModes.isNotEmpty) pw.Text(tr('Mode de règlement : ${payModes.join(', ')}'), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
          if (showBanks)
            for (final b in banks)
              pw.Text(
                tr([
                  '${b['bank']}',
                  if (b['holder'] != null) 'Titulaire : ${b['holder']}',
                  if (b['account'] != null) 'RIB : ${b['account']}',
                  if (b['iban'] != null) 'IBAN : ${b['iban']}',
                  if (b['swift'] != null) 'SWIFT : ${b['swift']}',
                ].join(' · ')),
                style: const pw.TextStyle(fontSize: 9),
              ),
          if (showBanks && note != null) pw.Padding(padding: const pw.EdgeInsets.only(top: 4), child: pw.Text(tr('$note'), style: pw.TextStyle(fontSize: 9, color: grey))),
          // le bloc « Code QR » du modèle affiche déjà le paiement en grand
          if (showBanks && doc['pay_url'] != null && !blocks.any((b) => b['type'] == 'qr'))
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 6),
              child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
                pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: '${doc['pay_url']}', width: 54, height: 54, drawText: false),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text(tr('Payez en ligne : scannez le code (Mobile Money, carte)'), style: pw.TextStyle(fontSize: 9, color: primary, fontWeight: pw.FontWeight.bold)),
                    pw.Text(tr('${doc['pay_url']}'), style: pw.TextStyle(fontSize: 8, color: grey)),
                  ]),
                ),
              ]),
            ),
        ]),
        border: _tint(primary, .7),
      ),
    ];
  }

  List<pw.Widget> fneBlock() {
    if (config.entity != 'sales_documents' && config.entity != 'purchase_documents') return const [];
    final fne = fneCertFor(doc['id'] as String?);
    if (fne == null) return const [];
    if (fne['status'] != 'certified') {
      return [pw.SizedBox(height: 12), pw.Text(tr('Certification FNE (DGI) en cours de transmission.'), style: pw.TextStyle(fontSize: 9, color: grey))];
    }
    return [
      pw.SizedBox(height: 16),
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: primary, width: 1), borderRadius: pw.BorderRadius.circular(4)),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          if (fne['verify_url'] != null) pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: '${fne['verify_url']}', width: 76, height: 76, drawText: false),
          pw.SizedBox(width: 12),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(tr(fne['invoice_type'] == 'refund' ? 'AVOIR NORMALISÉ ÉLECTRONIQUE — DGI' : 'FACTURE NORMALISÉE ÉLECTRONIQUE — DGI'), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: primary)),
              pw.SizedBox(height: 3),
              if (fne['reference'] != null) pw.Text(tr('N° FNE : ${fne['reference']}'), style: const pw.TextStyle(fontSize: 9)),
              if (fne['ncc'] != null) pw.Text(tr('NCC émetteur : ${fne['ncc']}'), style: const pw.TextStyle(fontSize: 9)),
              if (fne['certified_at'] != null) pw.Text(tr('Certifiée le ${dateFr(fne['certified_at'])}'), style: const pw.TextStyle(fontSize: 9)),
              if (fne['fiscal_stamp'] != null && '${fne['fiscal_stamp']}'.length <= 80) pw.Text(tr('Sticker : ${fne['fiscal_stamp']}'), style: const pw.TextStyle(fontSize: 8)),
              pw.SizedBox(height: 3),
              pw.Text(tr('Scannez le QR code pour vérifier l\'authenticité de cette facture sur le site de la DGI.'), style: pw.TextStyle(fontSize: 8, color: grey)),
            ]),
          ),
        ]),
      ),
    ];
  }

  pw.Widget signBox(String title, String hint, {String? bottom}) => pw.Expanded(
        child: pw.Container(
          height: 90,
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400), borderRadius: pw.BorderRadius.circular(radius.clamp(0, 6))),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(tr(title), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: primary)),
            pw.Text(tr(hint), style: pw.TextStyle(fontSize: 8, color: grey)),
            pw.Spacer(),
            if (bottom != null) pw.Text(tr(bottom), style: pw.TextStyle(fontSize: 8, color: grey)),
          ]),
        ),
      );

  final companyName = '${company['name'] ?? 'la société'}';

  // Cachets et signatures apposés à la validation (copie figée sur le document)
  final stamps = [
    for (final x in (doc['stamps'] as List? ?? const []))
      if (x is Map && (stampImages[x['image_sha']] ?? x['image']) is String) {...Map<String, dynamic>.from(x), 'image': stampImages[x['image_sha']] ?? x['image']},
  ];
  var stampsShown = false;

  pw.ImageProvider? stampImage(Map<String, dynamic> st) {
    try {
      return pw.MemoryImage(base64Decode('${st['image']}'.split(',').last));
    } catch (_) {
      return null;
    }
  }

  /// Case de la société : signatures et cachets choisis à la validation, nom et fonction du signataire.
  pw.Widget companySign(String title, String hint) {
    if (stamps.isEmpty) return signBox(title, hint);
    stampsShown = true;
    final signs = stamps.where((x) => x['kind'] == 'signature').toList();
    final seals = stamps.where((x) => x['kind'] != 'signature').toList();
    final who = [for (final x in signs) [x['signer_name'], x['signer_title']].where((v) => v != null && '$v'.isNotEmpty).join(', ')].where((v) => v.isNotEmpty).join(' · ');
    return pw.Expanded(
      child: pw.Container(
        height: 118,
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400), borderRadius: pw.BorderRadius.circular(radius.clamp(0, 6))),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(tr(title), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: primary)),
          pw.Expanded(
            child: pw.Stack(alignment: pw.Alignment.center, children: [
              pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly, children: [
                for (final x in seals)
                  if (stampImage(x) case final img?) pw.Opacity(opacity: .92, child: pw.Image(img, height: 74, fit: pw.BoxFit.contain)),
              ]),
              pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly, children: [
                for (final x in signs)
                  if (stampImage(x) case final img?) pw.Image(img, height: 46, fit: pw.BoxFit.contain),
              ]),
            ]),
          ),
          if (who.isNotEmpty) pw.Text(who, style: pw.TextStyle(fontSize: 8, color: grey)),
        ]),
      ),
    );
  }

  /// Bloc « Code QR » : paiement en ligne s'il existe, sinon vérification FNE, sinon lien choisi dans le studio,
  /// sinon carte de visite de la société (le client enregistre vos coordonnées en scannant).
  List<pw.Widget> qrBlock(Map<String, dynamic> b) {
    final fneUrl = (doc['fne'] is Map) ? (doc['fne'] as Map)['verify_url'] : null;
    final custom = '${b['url'] ?? ''}'.trim();
    String data, title, sub;
    if (doc['verify_url'] != null) {
      data = '${doc['verify_url']}';
      title = 'Scannez pour vérifier l\'authenticité';
      sub = doc['pay_url'] != null || sale && ['invoice', 'deposit'].contains(doc['type'])
          ? 'Vous ouvrez ce document en ligne, tenu par l\'émetteur : montants, état du règlement et paiement en ligne.'
          : 'Vous ouvrez ce document en ligne, tenu par l\'émetteur : comparez numéro et montants.';
    } else if (doc['pay_url'] != null) {
      data = '${doc['pay_url']}';
      title = 'Scannez pour payer';
      sub = 'Mobile Money ou carte, en quelques secondes.';
    } else if (custom.isNotEmpty) {
      data = custom;
      title = '${b['text'] ?? ''}'.trim().isEmpty ? 'Scannez pour nous retrouver' : '${b['text']}';
      sub = custom;
    } else if (fneUrl != null) {
      data = '$fneUrl';
      title = 'Scannez pour vérifier';
      sub = 'Authenticité de la facture sur le site de la DGI.';
    } else {
      String esc(Object? v) => '${v ?? ''}'.replaceAllMapped(RegExp(r'[\\;,:]'), (m) => '\\${m[0]}');
      data = 'MECARD:N:${esc(company['name'])};${company['phone'] != null ? 'TEL:${esc(company['phone'])};' : ''}'
          '${company['email'] != null ? 'EMAIL:${esc(company['email'])};' : ''}${company['address'] != null ? 'ADR:${esc([company['address'], company['city']].where((e) => e != null).join(', '))};' : ''};';
      title = 'Scannez pour enregistrer nos coordonnées';
      sub = [company['phone'], company['email']].where((e) => e != null && '$e'.isNotEmpty).join(' · ');
    }
    return [
      pw.SizedBox(height: 16),
      pw.Container(
        padding: const pw.EdgeInsets.all(12),
        decoration: pw.BoxDecoration(color: _tint(accent, .88), borderRadius: pw.BorderRadius.circular(toDouble(style['radius'] ?? 6) + 4)),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          pw.Container(
            padding: const pw.EdgeInsets.all(5),
            decoration: pw.BoxDecoration(color: PdfColors.white, borderRadius: pw.BorderRadius.circular(6)),
            child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: data, width: 78, height: 78, drawText: false, color: primary),
          ),
          pw.SizedBox(width: 14),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(tr(title), style: titleStyle(size: 13, color: primary)),
              pw.SizedBox(height: 3),
              if (sub.isNotEmpty) pw.Text(tr(sub), style: pw.TextStyle(fontSize: 9, color: grey)),
              pw.SizedBox(height: 6),
              pw.Container(height: 2.5, width: 46, color: accent),
            ]),
          ),
        ]),
      ),
    ];
  }

  /// Petit code QR d'authenticité sous les totaux (tous les modèles sans bloc « Code QR ») : mène au document en ligne.
  List<pw.Widget> verifyStrip() {
    if (doc['verify_url'] == null || settings['doc_verify_qr'] == false || blocks.any((b) => b['type'] == 'qr') || doc['status'] == 'draft') return const [];
    return [
      pw.SizedBox(height: 10),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.end, children: [
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(tr('Document authentique'), style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: primary)),
          pw.Text(tr('Scannez pour le vérifier en ligne'), style: pw.TextStyle(fontSize: 7.5, color: grey)),
        ]),
        pw.SizedBox(width: 8),
        pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: '${doc['verify_url']}', width: 44, height: 44, drawText: false, color: primary),
      ]),
    ];
  }

  // ---------- Mise en page « Cadre » (en-tête logo / titre, cadres Émetteur et Adressé à, tableau quadrillé) ----------
  final cadre = style['layout'] == 'cadre';
  final boxFill = _hex(style['box'], '#E6E6E6');
  final rule = _hex(style['rule'], '#555555');
  final ink = _hex(style['ink'], '#1F2A5C');
  String plain(double v) => number(v, decimals: v == v.roundToDouble() ? 0 : 2);
  String q2(num? v) {
    final d = toDouble(v);
    return d == d.roundToDouble() && d >= 0 && d < 10 ? '0${d.toInt()}' : qty(v);
  }

  final currencyWords = switch (currency) {
    'XOF' => 'Francs CFA BCEAO',
    'XAF' => 'Francs CFA BEAC',
    'EUR' => 'euros',
    'USD' => 'dollars US',
    _ => currency,
  };

  List<pw.Widget> cadreHeader() {
    final t = '${titles[doc['type']] ?? config.types[doc['type']] ?? 'Document'}';
    final invoiceLike = ['invoice', 'deposit', 'credit_note'].contains(doc['type']);
    final meta = <String>[
      if (invoiceLike) 'Date facturation : ${dateFr(doc['date'])}' else 'Date : ${dateFr(doc['date'])}',
      if (doc['due_date'] != null) invoiceLike ? 'Date échéance : ${dateFr(doc['due_date'])}' : (offer ? 'Date de fin de validité : ${dateFr(doc['due_date'])}' : 'Échéance : ${dateFr(doc['due_date'])}'),
      if (offer && '${partner?['code'] ?? ''}'.isNotEmpty) 'Code client : ${partner!['code']}',
      if (doc['reference'] != null && '${doc['reference']}'.isNotEmpty) 'Réf. : ${doc['reference']}',
    ];
    return [
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (logo != null) pw.Padding(padding: const pw.EdgeInsets.only(top: 14), child: logoW(42)) else pw.Text(tr(companyName), style: titleStyle(size: 16, color: ink)),
        pw.Spacer(),
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(tr('$t $docNumber'), style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#1A1A1A'))),
          pw.SizedBox(height: 4),
          for (final m in meta) pw.Text(tr(m), style: pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#333333'))),
        ]),
      ]),
    ];
  }

  List<pw.Widget> cadreParties() {
    final small = pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#222222'));
    final web = company['website'] ?? settings['website'];
    return [
      pw.SizedBox(height: 34),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          flex: 9,
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(tr('Émetteur'), style: small),
            pw.SizedBox(height: 4),
            pw.Container(
              height: 128,
              width: double.infinity,
              padding: const pw.EdgeInsets.fromLTRB(9, 10, 9, 9),
              color: boxFill,
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text(tr(companyName), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10.5, color: ink)),
                if (company['address'] != null) pw.Text(tr('${company['address']}'), style: pw.TextStyle(fontSize: 9, color: ink)),
                if (company['city'] != null) pw.Text(tr('${company['city']}'), style: pw.TextStyle(fontSize: 9, color: ink)),
                pw.SizedBox(height: 8),
                if (company['phone'] != null) pw.Text(tr('Tél.: ${company['phone']}'), style: pw.TextStyle(fontSize: 9, color: ink)),
                if (company['email'] != null) pw.Text(tr('Email: ${company['email']}'), style: pw.TextStyle(fontSize: 9, color: ink)),
                if (web != null && '$web'.isNotEmpty) pw.Text(tr('Web: $web'), style: pw.TextStyle(fontSize: 9, color: ink)),
              ]),
            ),
          ]),
        ),
        pw.SizedBox(width: 24),
        pw.Expanded(
          flex: 11,
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(tr('Adressé à'), style: small),
            pw.SizedBox(height: 4),
            pw.Container(
              height: 128,
              width: double.infinity,
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: rule, width: .6)),
              child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
                pw.Text(tr('${doc['partner_name'] ?? '—'}'), textAlign: pw.TextAlign.center, style: titleStyle(size: 12.5, color: PdfColors.black)),
                for (final l in [
                  partner?['address'],
                  partner?['city'],
                  if (partner?['phone'] != null) 'Tél. : ${partner!['phone']}',
                  if (partner?['email'] != null) '${partner!['email']}',
                  if (partner?['tax_id'] != null) 'N° CC : ${partner!['tax_id']}',
                ])
                  if (l != null && '$l'.isNotEmpty) pw.Text(tr('$l'), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
              ]),
            ),
          ]),
        ),
      ]),
    ];
  }

  List<pw.Widget> cadreTable() {
    final disc = lines.any((l) => toDouble(l['discount_percent']) > 0);
    const cell = pw.TextStyle(fontSize: 9.5);
    pw.Widget c(String t, {pw.Alignment a = pw.Alignment.center, pw.TextStyle? st}) =>
        pw.Container(alignment: a, padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4), child: pw.Text(tr(t), style: st ?? cell));
    final head = pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#111111'));
    return [
      pw.SizedBox(height: 46),
      pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text(tr('Montants exprimés en $currencyWords'), style: pw.TextStyle(fontSize: 8, color: PdfColor.fromHex('#333333')))),
      pw.SizedBox(height: 3),
      pw.Table(
        border: pw.TableBorder.all(color: rule, width: .6),
        columnWidths: {0: const pw.FlexColumnWidth(5.4), 1: const pw.FlexColumnWidth(.75), 2: const pw.FlexColumnWidth(1.15), 3: const pw.FlexColumnWidth(.75), if (disc) 4: const pw.FlexColumnWidth(.8), (disc ? 5 : 4): const pw.FlexColumnWidth(1.2)},
        children: [
          pw.TableRow(children: [
            c('Désignation', a: pw.Alignment.centerLeft, st: head),
            if (!noVat) c('TVA', st: head) else c('', st: head),
            c('P.U. HT', st: head),
            c('Qté', st: head),
            if (disc) c('Rem.', st: head),
            c('Total HT', st: head),
          ]),
          for (final l in lines)
            pw.TableRow(children: [
              c('${l['description'] ?? ''}', a: pw.Alignment.centerLeft, st: const pw.TextStyle(fontSize: 10)),
              c(noVat ? '' : '${vatPct(toDouble(l['tax_rate']))}%'),
              c(plain(toDouble(l['unit_price']))),
              c(q2(l['quantity'] as num?)),
              if (disc) c(toDouble(l['discount_percent']) > 0 ? '${number(toDouble(l['discount_percent']))} %' : ''),
              c(plain(toDouble(l['quantity']) * toDouble(l['unit_price']) * (1 - toDouble(l['discount_percent']) / 100))),
            ]),
        ],
      ),
    ];
  }

  List<pw.Widget> cadreTotals() {
    pw.Widget row(String k, String v, {bool fill = false, bool strong = false}) => pw.Container(
          color: fill ? boxFill : null,
          padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 6),
          child: pw.Row(children: [
            pw.SizedBox(width: 30),
            pw.Expanded(child: pw.Text(tr(k), style: pw.TextStyle(fontSize: 10, fontWeight: strong ? pw.FontWeight.bold : null))),
            pw.Text(tr(v), style: pw.TextStyle(fontSize: 10, fontWeight: strong ? pw.FontWeight.bold : null)),
            pw.SizedBox(width: 12),
          ]),
        );
    final payable = config.payableTypes.contains(doc['type']) && toDouble(doc['amount_paid']) > 0;
    return [
      pw.SizedBox(height: 4),
      pw.Row(children: [
        pw.Spacer(),
        pw.SizedBox(
          width: 250,
          child: pw.Column(children: [
            row('Total HT', plain(toDouble(doc['subtotal']))),
            if (!noVat)
              for (final e in (vatByRate.entries.toList()..sort((a, b) => b.key.compareTo(a.key)))) row('Total TVA ${vatPct(e.key)} %', plain(e.value)),
            pw.SizedBox(height: 6),
            row(noVat ? 'Total' : 'Total TTC', plain(toDouble(doc['total'])), fill: true),
            if (payable) ...[
              row('Déjà réglé', plain(toDouble(doc['amount_paid']))),
              row('Reste à payer', plain(toDouble(doc['total']) - toDouble(doc['amount_paid'])), strong: true),
            ],
            if (noVat) pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text(tr('TVA non applicable'), style: pw.TextStyle(fontSize: 8, color: grey))),
          ]),
        ),
      ]),
    ];
  }

  /// Cachets et signatures posés librement en bas à droite (sans case), comme sur un document tamponné à la main.
  List<pw.Widget> bareStamps() {
    if (stamps.isEmpty) return const [];
    stampsShown = true;
    final signs = stamps.where((x) => x['kind'] == 'signature').toList();
    final seals = stamps.where((x) => x['kind'] != 'signature').toList();
    return [
      pw.SizedBox(height: 40),
      pw.Row(children: [
        pw.Spacer(),
        pw.SizedBox(
          width: 210,
          height: 120,
          child: pw.Stack(alignment: pw.Alignment.center, children: [
            for (final x in seals)
              if (stampImage(x) case final img?) pw.Image(img, height: 92, fit: pw.BoxFit.contain),
            for (final x in signs)
              if (stampImage(x) case final img?) pw.Positioned(bottom: 2, left: 20, child: pw.Image(img, height: 52, fit: pw.BoxFit.contain)),
          ]),
        ),
      ]),
    ];
  }

  List<String> cadreFooter() {
    final b = firstBank;
    final cap = capital > 0 ? 'Capital : ${plain(capital)}' : null;
    return [
      ['Siège social: $companyName', [company['address'], company['city'], company['country'] == 'CI' ? 'Côte d\'Ivoire' : company['country']].where((e) => e != null && '$e'.isNotEmpty).join(', ')]
          .where((e) => e.isNotEmpty).join(' - '),
      [
        if (company['phone'] != null) 'Téléphone: ${company['phone']}',
        company['website'] ?? settings['website'],
        company['email'],
        if (company['trade_register'] != null) 'RCCM ${company['trade_register']}',
        if (company['tax_id'] != null) 'N° CC : ${company['tax_id']}',
        if (settings['legal_form'] != null) '${settings['legal_form']}',
        cap,
      ].where((e) => e != null && '$e'.isNotEmpty).join(' - '),
      if (b != null)
        [
          'Domiciliation : ${b['bank'] ?? ''}',
          if (b['holder'] != null) 'Titulaire : ${b['holder']}',
          if (b['account'] != null) 'Numéro de compte : ${b['account']}',
          if (b['iban'] != null) 'IBAN : ${b['iban']}',
          if (b['swift'] != null) 'SWIFT (BIC) : ${b['swift']}',
        ].join(' - '),
      if ('${settings['invoice_footer'] ?? ''}'.trim().isNotEmpty) '${settings['invoice_footer']}'.trim(),
    ];
  }

  List<pw.Widget> render(Map<String, dynamic> b) => switch ('${b['type']}') {
        'qr' => qrBlock(b),
        'header' => cadre ? cadreHeader() : header(),
        'parties' => cadre ? cadreParties() : parties(b),
        'stamps' => bareStamps(),
        'info' => info(),
        'lines' => cadre ? cadreTable() : lineTable(),
        'totals' => [...(cadre ? cadreTotals() : totals()), ...verifyStrip()],
        'words' => wordsBlock(),
        'notes' => notes(),
        'payment' => payment(),
        'fne' => fneBlock(),
        // Case « Pour décharge » : signature du client à la remise de la facture ou de la marchandise
        'receipt' => !receiptBox
            ? const []
            : [
                pw.SizedBox(height: 20),
                pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  signBox('Pour décharge — le client', 'Nom, date, signature et cachet', bottom: 'Reçu le : ____ / ____ / ________'),
                  pw.SizedBox(width: 16),
                  companySign('Pour $companyName', 'Signature et cachet'),
                ]),
              ],
        // « Bon pour accord » : devis, offres et proformas
        'acceptance' => !(sale && offer)
            ? const []
            : [
                pw.SizedBox(height: 20),
                pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  signBox('Bon pour accord — le client', 'Date, nom, signature et cachet, précédés de la mention « Bon pour accord »', bottom: 'Le : ____ / ____ / ________'),
                  pw.SizedBox(width: 16),
                  companySign('Pour $companyName', 'Signature et cachet'),
                ]),
              ],
        'signature' => [
            pw.SizedBox(height: 20),
            pw.Row(children: [
              if (b['align'] != 'left') pw.Spacer(),
              pw.SizedBox(width: 230, child: pw.Row(children: [companySign('${b['label'] ?? 'Pour $companyName'}', '${b['hint'] ?? 'Signature et cachet'}')])),
              if (b['align'] == 'left') pw.Spacer(),
            ]),
          ],
        'text' => '${b['text'] ?? ''}'.trim().isEmpty
            ? const []
            : [
                pw.SizedBox(height: 8),
                pw.Text(
                  tr('${b['text']}'),
                  textAlign: switch (b['align']) { 'center' => pw.TextAlign.center, 'right' => pw.TextAlign.right, _ => pw.TextAlign.left },
                  style: pw.TextStyle(fontSize: toDouble(b['size'] ?? 10).clamp(7, 20), fontWeight: b['bold'] == true ? pw.FontWeight.bold : null, color: b['color'] == 'primary' ? primary : null),
                ),
              ],
        'divider' => [pw.SizedBox(height: 8), pw.Divider(color: b['color'] == 'accent' ? accent : _tint(primary, .6), thickness: 1)],
        'spacer' => [pw.SizedBox(height: toDouble(b['height'] ?? 16).clamp(4, 120))],
        'footer_note' => settings['invoice_footer'] == null ? const [] : [pw.SizedBox(height: 20), pw.Text(tr('${settings['invoice_footer']}'), style: pw.TextStyle(fontSize: 9, color: grey))],
        _ => const [],
      };

  pdf.addPage(pw.MultiPage(
    pageTheme: pw.PageTheme(
      pageFormat: PdfPageFormat.a4,
      margin: decor == 'frame' ? const pw.EdgeInsets.fromLTRB(44, 44, 44, 52) : pw.EdgeInsets.fromLTRB(style['sidebar'] == true ? 46 : 36, decor == 'kente' ? 40 : 36, 36, 48),
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      buildBackground: (ctx) => pw.FullPage(
        ignoreMargins: true,
        child: pw.Stack(children: [
          // Décor du modèle (le premier en-tête n'est que sur la première page)
          if (decor != 'none')
            pw.Positioned.fill(child: pw.CustomPaint(painter: (c, size) => _paintDecor(c, size, decor, primary, accent, third, ctx.pageNumber == 1))),
          // Filigrane : le logo de la société, très clair, au centre de la page
          if (style['watermark'] == true && logo != null)
            pw.Center(child: pw.Opacity(opacity: .06, child: pw.Image(logo, width: 300, fit: pw.BoxFit.contain))),
          // Bandeau de pied de page
          if (style['footer_band'] == true && !{'band', 'wave', 'diagonal', 'arc', 'corners', 'kente', 'stripes'}.contains(decor)) ...[
            pw.Positioned(left: 0, right: 0, bottom: 0, child: pw.Container(height: 8, color: primary)),
            pw.Positioned(left: 0, right: 0, bottom: 8, child: pw.Container(height: 2.5, color: accent)),
          ],
          // Liseré latéral (modèles qui le prévoient)
          if (style['sidebar'] == true) pw.Positioned(left: 0, top: 0, bottom: 0, child: pw.Container(width: 12, color: primary)),
          if (style['sidebar'] == true) pw.Positioned(left: 12, top: 0, bottom: 0, child: pw.Container(width: 3, color: accent)),
          // Filigrane « BROUILLON » : un brouillon ne vaut pas facture
          if (isDraft)
            pw.Center(
              child: pw.Transform.rotate(
                angle: 0.6,
                child: pw.Text(tr('BROUILLON'), style: pw.TextStyle(fontSize: 96, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#ECEFF4'))),
              ),
            ),
        ]),
      ),
    ),
    footer: (ctx) => cadre
        ? pw.Column(children: [
            pw.Divider(color: PdfColors.grey300, thickness: .5),
            for (final l in cadreFooter()) pw.Text(tr(l), textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 6.8, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#222222'))),
            if (ctx.pagesCount > 1) pw.Text(tr('Page ${ctx.pageNumber}/${ctx.pagesCount}'), style: pw.TextStyle(fontSize: 7, color: grey)),
          ])
        : pw.Column(children: [
      pw.Divider(color: _tint(primary, .7)),
      // Pied de page : identité légale, coordonnées et banque de la société
      pw.Text(
        tr([
          [company['name'], if (legal.isNotEmpty) legal].join(' — '),
          [company['address'], company['city']].where((e) => e != null && '$e'.isNotEmpty).join(', '),
          if (company['phone'] != null) 'Tél. ${company['phone']}',
          company['email'],
        ].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
        style: pw.TextStyle(fontSize: 8, color: grey, fontWeight: pw.FontWeight.bold),
        textAlign: pw.TextAlign.center,
      ),
      pw.Text(
        tr([
          if (company['trade_register'] != null) 'RCCM ${company['trade_register']}',
          if (company['tax_id'] != null) 'NCC ${company['tax_id']}',
          if (regime != null) 'Régime : $regime',
          if (sale && !vatSubject(session)) 'Non assujetti à la TVA',
          if (firstBank != null) [firstBank['bank'], if (firstBank['account'] != null) 'RIB ${firstBank['account']}', if (firstBank['iban'] != null) 'IBAN ${firstBank['iban']}'].where((e) => e != null).join(' '),
        ].where((e) => e.isNotEmpty).join(' · ')),
        style: pw.TextStyle(fontSize: 8, color: grey),
        textAlign: pw.TextAlign.center,
      ),
      pw.SizedBox(height: 2),
      pw.Text(tr('Page ${ctx.pageNumber}/${ctx.pagesCount}'), style: pw.TextStyle(fontSize: 8, color: grey)),
    ]),
    build: (ctx) => [
      for (final b in blocks) ...render(b),
      // Document cacheté / signé dont le modèle n'a pas de case « société » : la case est ajoutée à la fin
      if (stamps.isNotEmpty && !stampsShown && cadre) ...bareStamps(),
      if (stamps.isNotEmpty && !stampsShown) ...[
        pw.SizedBox(height: 20),
        pw.Row(children: [pw.Spacer(), pw.SizedBox(width: 250, child: pw.Row(children: [companySign('Pour $companyName', 'Signature et cachet')]))]),
      ],
    ],
  ));

  return pdf.save();
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
