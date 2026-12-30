import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/json.dart';
import '../../core/safe_launch.dart';
import '../../i18n/i18n.dart';
import '../theme.dart';
import '../navigation.dart' show ShellNav;
import '../screens/mailbox/mailbox_screen.dart' show MailboxScreen;
import 'my_profile.dart' show PersonAvatar, socialNetworks;

/// Identité visuelle des messageries Yomara (YoChat, WhatsApp Business, WhatsApp Web) :
/// colonne de nuit à dégradé, accent jaune Yomara, bulles bleues, saisie flottante.
class YoChatColors {
  static const night = Color(0xFF081430);
  static const nightHi = Color(0xFF13306E);
  static const glass = Color(0x14FFFFFF);
  static const glassLine = Color(0x1FFFFFFF);
  static const soft = Color(0xFFB8C6E8);
  static const yellow = Color(0xFFFFC531);
  static const mine1 = Color(0xFF3B82F6);
  static const mine2 = Color(0xFF1D4ED8);
  static const canvas = Color(0xFFEEF2FA);
  static const canvasDark = Color(0xFF0D1426);
  static const online = Color(0xFF2BD98B);
  static const whatsapp = Color(0xFF25D366);

  static const railGradient = LinearGradient(colors: [night, Color(0xFF0D2152), nightHi], begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0, .55, 1]);
  static const mineGradient = LinearGradient(colors: [mine1, mine2], begin: Alignment.topLeft, end: Alignment.bottomRight);
}

/// « YoChat » : Yo en jaune, Chat en blanc, petite bulle.
class YoWordmark extends StatelessWidget {
  const YoWordmark({super.key, this.second = 'Chat', this.size = 22, this.icon = Icons.chat_bubble_rounded});
  final String second;
  final double size;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: size * 1.35,
          height: size * 1.35,
          decoration: BoxDecoration(
            color: YoChatColors.yellow,
            borderRadius: BorderRadius.circular(size * .42).copyWith(bottomLeft: Radius.circular(size * .12)),
            boxShadow: [BoxShadow(color: YoChatColors.yellow.withValues(alpha: .35), blurRadius: 14, offset: const Offset(0, 4))],
          ),
          child: Icon(icon, color: YoChatColors.night, size: size * .8),
        ),
        SizedBox(width: size * .45),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: 'Yo', style: TextStyle(color: YoChatColors.yellow, fontWeight: FontWeight.w900, fontSize: size, letterSpacing: -.6)),
            TextSpan(text: second, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size, letterSpacing: -.6)),
          ]),
        ),
      ]);
}

/// Champ de recherche translucide sur la colonne de nuit.
class YoGlassSearch extends StatelessWidget {
  const YoGlassSearch({super.key, required this.onChanged, this.hint = 'Rechercher'});
  final ValueChanged<String> onChanged;
  final String hint;

  @override
  Widget build(BuildContext context) => TextField(
        style: const TextStyle(color: Colors.white),
        cursorColor: YoChatColors.yellow,
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: YoChatColors.glass,
          prefixIcon: const Icon(Icons.search, size: 20, color: YoChatColors.soft),
          hintText: tr(hint),
          hintStyle: const TextStyle(color: YoChatColors.soft),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: YoChatColors.glassLine)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: YoChatColors.yellow, width: 1.4)),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
        onChanged: onChanged,
      );
}

/// Filtres en pastilles sur la colonne de nuit (la pastille active est jaune).
class YoGlassChips extends StatelessWidget {
  const YoGlassChips({super.key, required this.value, required this.items, required this.onChanged, this.counts = const {}});
  final String value;
  final Map<String, String> items;
  final Map<String, int> counts;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final e in items.entries)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => onChanged(e.key),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                  decoration: BoxDecoration(
                    color: value == e.key ? YoChatColors.yellow : YoChatColors.glass,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: value == e.key ? YoChatColors.yellow : YoChatColors.glassLine),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(e.value, style: TextStyle(color: value == e.key ? YoChatColors.night : Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5)),
                    if ((counts[e.key] ?? 0) > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: value == e.key ? YoChatColors.night : YoChatColors.yellow, borderRadius: BorderRadius.circular(10)),
                        child: Text('${counts[e.key]}', style: TextStyle(color: value == e.key ? Colors.white : YoChatColors.night, fontSize: 10.5, fontWeight: FontWeight.w900)),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
        ]),
      );
}

/// Avatar à anneau : jaune pour les non lus, vert pour « en ligne ».
class YoRingAvatar extends StatelessWidget {
  const YoRingAvatar({super.key, required this.name, this.url, this.size = 46, this.online = false, this.ring, this.group = false, this.color});
  final String name;
  final String? url;
  final double size;
  final bool online;
  final Color? ring;
  final bool group;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final inner = group
        ? CircleAvatar(radius: size / 2 - 3, backgroundColor: (color ?? YoChatColors.yellow).withValues(alpha: .18), child: Icon(Icons.groups_2_rounded, color: color ?? YoChatColors.yellow, size: size * .48))
        : PersonAvatar(name: name, url: url, radius: size / 2 - 3, color: color ?? YoChatColors.mine1, filled: true);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: size,
          height: size,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: ring == null ? null : SweepGradient(colors: [ring!, ring!.withValues(alpha: .4), ring!]),
          ),
          child: Container(padding: const EdgeInsets.all(1), decoration: const BoxDecoration(shape: BoxShape.circle, color: YoChatColors.night), child: inner),
        ),
        if (online)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: size * .27,
              height: size * .27,
              decoration: BoxDecoration(color: YoChatColors.online, shape: BoxShape.circle, border: Border.all(color: YoChatColors.night, width: 2.2)),
            ),
          ),
      ]),
    );
  }
}

/// Bouton d'action discret qui apparaît au survol d'une bulle (ordinateur) : ouvre le menu du message.
class YoHoverMenu extends StatefulWidget {
  const YoHoverMenu({super.key, required this.child, required this.onMenu, this.mine = false});
  final Widget child;
  final void Function(Offset at) onMenu;
  final bool mine;

  @override
  State<YoHoverMenu> createState() => _YoHoverMenuState();
}

class _YoHoverMenuState extends State<YoHoverMenu> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Stack(clipBehavior: Clip.none, children: [
          widget.child,
          Positioned(
            top: 6,
            right: widget.mine ? null : -30,
            left: widget.mine ? -30 : null,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: _hover ? 1 : 0,
              child: IgnorePointer(
                ignoring: !_hover,
                child: Builder(
                  builder: (ctx) => Material(
                    color: Theme.of(context).colorScheme.surface,
                    shape: const CircleBorder(),
                    elevation: 2,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () {
                        final box = ctx.findRenderObject() as RenderBox;
                        widget.onMenu(box.localToGlobal(box.size.bottomCenter(Offset.zero)));
                      },
                      child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.expand_more_rounded, size: 18, color: Theme.of(context).hintColor)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      );
}

/// Voile affiché pendant qu'un fichier est glissé au-dessus de la conversation.
class YoDropOverlay extends StatelessWidget {
  const YoDropOverlay({super.key, required this.visible, this.label = 'Déposez vos fichiers pour les envoyer'});
  final bool visible;
  final String label;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: visible ? 1 : 0,
          child: Container(
            margin: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: YoChatColors.night.withValues(alpha: .82),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: YoChatColors.yellow, width: 2.5),
            ),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 86,
                  height: 86,
                  decoration: const BoxDecoration(color: YoChatColors.yellow, shape: BoxShape.circle),
                  child: const Icon(Icons.file_download_outlined, size: 44, color: YoChatColors.night),
                ),
                const SizedBox(height: 18),
                Text(tr(label), style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(tr('Vous pourrez ajouter un commentaire avant l\'envoi.'), style: const TextStyle(color: YoChatColors.soft)),
              ]),
            ),
          ),
        ),
      );
}

/// Fichier prêt à partir, avec sa légende.
class YoOutgoing {
  YoOutgoing(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
  final caption = TextEditingController();

  bool get isImage => RegExp(r'\.(jpe?g|png|gif|webp|bmp)$', caseSensitive: false).hasMatch(name);
  String get size {
    final b = bytes.length;
    if (b < 1024) return '$b o';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} Ko';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} Mo';
  }
}

/// Aperçu avant envoi (comme WhatsApp) : grande vignette, bande des fichiers, une légende par fichier.
/// Renvoie la liste à envoyer, ou null si l'utilisateur annule.
Future<List<YoOutgoing>?> showYoSendSheet(BuildContext context, List<YoOutgoing> files, {Future<List<YoOutgoing>> Function()? addMore, String to = ''}) =>
    showDialog<List<YoOutgoing>>(context: context, barrierColor: Colors.black.withValues(alpha: .7), builder: (_) => _SendSheet(files: files, addMore: addMore, to: to));

class _SendSheet extends StatefulWidget {
  const _SendSheet({required this.files, this.addMore, required this.to});
  final List<YoOutgoing> files;
  final Future<List<YoOutgoing>> Function()? addMore;
  final String to;

  @override
  State<_SendSheet> createState() => _SendSheetState();
}

class _SendSheetState extends State<_SendSheet> {
  late final List<YoOutgoing> _files = List.of(widget.files);
  int _i = 0;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _send() => Navigator.pop(context, _files);

  @override
  Widget build(BuildContext context) {
    final f = _files[_i.clamp(0, _files.length - 1)];
    final wide = MediaQuery.of(context).size.width > 700;
    return Dialog(
      backgroundColor: YoChatColors.night,
      insetPadding: EdgeInsets.all(wide ? 40 : 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 8, 6),
            child: Row(children: [
              const YoWordmark(size: 16),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr(widget.to.isEmpty ? '${_files.length} fichier(s)' : 'À ${widget.to} · ${_files.length} fichier(s)'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: YoChatColors.soft),
                ),
              ),
              IconButton(tooltip: tr('Annuler'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white)),
            ]),
          ),
          // Aperçu
          Flexible(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 18),
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 220),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .25), borderRadius: BorderRadius.circular(18)),
              child: Center(
                child: f.isImage
                    ? Padding(padding: const EdgeInsets.all(10), child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(f.bytes, fit: BoxFit.contain)))
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Container(
                          width: 92,
                          height: 112,
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12).copyWith(topRight: const Radius.circular(28))),
                          child: Center(
                            child: Text(
                              f.name.contains('.') ? f.name.split('.').last.toUpperCase() : 'FICHIER',
                              style: const TextStyle(color: YoChatColors.mine2, fontWeight: FontWeight.w900, fontSize: 18),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(f.name, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                        ),
                        Text(f.size, style: const TextStyle(color: YoChatColors.soft)),
                      ]),
              ),
            ),
          ),
          // Bande des fichiers
          if (_files.length > 1 || widget.addMore != null)
            SizedBox(
              height: 74,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
                children: [
                  for (final (i, x) in _files.indexed)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Stack(clipBehavior: Clip.none, children: [
                        InkWell(
                          onTap: () => setState(() => _i = i),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 58,
                            height: 58,
                            decoration: BoxDecoration(
                              color: YoChatColors.glass,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: i == _i ? YoChatColors.yellow : YoChatColors.glassLine, width: i == _i ? 2.5 : 1),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: x.isImage
                                ? Image.memory(x.bytes, fit: BoxFit.cover)
                                : const Icon(Icons.insert_drive_file_outlined, color: Colors.white),
                          ),
                        ),
                        Positioned(
                          top: -6,
                          right: -6,
                          child: InkWell(
                            onTap: () => setState(() {
                              _files.removeAt(i);
                              if (_files.isEmpty) {
                                Navigator.pop(context);
                                return;
                              }
                              _i = _i.clamp(0, _files.length - 1);
                            }),
                            child: const CircleAvatar(radius: 10, backgroundColor: Colors.white, child: Icon(Icons.close, size: 13, color: YoChatColors.night)),
                          ),
                        ),
                      ]),
                    ),
                  if (widget.addMore != null)
                    InkWell(
                      onTap: () async {
                        final more = await widget.addMore!();
                        if (more.isNotEmpty && mounted) setState(() => _files.addAll(more));
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: YoChatColors.glassLine)),
                        child: const Icon(Icons.add, color: YoChatColors.yellow),
                      ),
                    ),
                ],
              ),
            ),
          // Légende + envoi
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
            child: Row(children: [
              Expanded(
                // Entrée envoie ; Maj + Entrée va à la ligne (sur téléphone, la touche Entrée va à la ligne, on envoie avec le bouton)
                child: Focus(
                  onKeyEvent: (n, e) {
                    if (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) && !HardwareKeyboard.instance.isShiftPressed) {
                      _send();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: TextField(
                  key: ValueKey(f),
                  controller: f.caption,
                  focusNode: _focus,
                  style: const TextStyle(color: Colors.white),
                  cursorColor: YoChatColors.yellow,
                  minLines: 1,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: YoChatColors.glass,
                    hintText: tr(_files.length > 1 ? 'Ajouter un commentaire à ce fichier…' : 'Ajouter un commentaire…'),
                    hintStyle: const TextStyle(color: YoChatColors.soft),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  ),
                ),
                ),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: tr('Envoyer'),
                child: InkWell(
                  onTap: _send,
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: YoChatColors.yellow,
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: YoChatColors.yellow.withValues(alpha: .4), blurRadius: 16, offset: const Offset(0, 4))],
                    ),
                    child: const Icon(Icons.send_rounded, color: YoChatColors.night),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Fiche d'une personne : photo, fonction, présentation, contacts et liens sociaux.
Future<void> showPersonCard(BuildContext context, Map<String, dynamic> p, {VoidCallback? onMessage}) => showDialog(
      context: context,
      builder: (ctx) {
        final socials = asMap(p['socials']);
        final email = '${p['contact_email'] ?? ''}'.trim().isNotEmpty ? '${p['contact_email']}' : '${p['email'] ?? ''}';
        final phone = '${p['phone'] ?? ''}'.replaceAll('null', '').trim();
        // Actions en tuiles : pastille d'icône en dégradé coloré (message, e-mail, appel), libellé dessous
        Widget action(IconData i, String label, VoidCallback onTap, {Color color = YoChatColors.yellow}) => Expanded(
              child: Material(
                color: YoChatColors.glass,
                borderRadius: BorderRadius.circular(18),
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: YoChatColors.glassLine)),
                    child: Column(children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(colors: [color, Color.lerp(color, Colors.black, .35)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
                          boxShadow: [BoxShadow(color: color.withValues(alpha: .45), blurRadius: 14, offset: const Offset(0, 4))],
                        ),
                        child: Icon(i, color: Colors.white, size: 22),
                      ),
                      const SizedBox(height: 8),
                      Text(tr(label), style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
              ),
            );
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(18),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Container(
              decoration: BoxDecoration(gradient: YoChatColors.railGradient, borderRadius: BorderRadius.circular(28)),
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Align(alignment: Alignment.centerRight, child: IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close, color: YoChatColors.soft))),
                YoRingAvatar(name: '${p['name'] ?? ''}', url: p['avatar_url'] as String?, size: 104, online: p['online'] == true, ring: YoChatColors.yellow),
                const SizedBox(height: 14),
                Text('${p['name'] ?? ''}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                if ('${p['job_title'] ?? ''}'.replaceAll('null', '').isNotEmpty)
                  Text('${p['job_title']}', textAlign: TextAlign.center, style: const TextStyle(color: YoChatColors.soft)),
                const SizedBox(height: 4),
                Text(tr(p['online'] == true ? 'En ligne' : 'Hors ligne'), style: TextStyle(color: p['online'] == true ? YoChatColors.online : YoChatColors.soft, fontSize: 12.5, fontWeight: FontWeight.w700)),
                if ('${p['bio'] ?? ''}'.replaceAll('null', '').isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: YoChatColors.glass, borderRadius: BorderRadius.circular(14)),
                    child: Text('${p['bio']}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, height: 1.35)),
                  ),
                ],
                const SizedBox(height: 16),
                Row(children: [
                  if (onMessage != null) ...[
                    action(Icons.chat_bubble_rounded, 'Message', () {
                      Navigator.pop(ctx);
                      onMessage();
                    }, color: const Color(0xFFFBBF24)),
                    const SizedBox(width: 8),
                  ],
                  if (email.isNotEmpty) ...[
                    action(Icons.mail_rounded, 'E-mail', () {
                      // YoMail de l'appli (rédaction ouverte, destinataire rempli) ; sinon la messagerie de l'appareil
                      final nav = ShellNav.of(context);
                      if (nav != null && (nav.available.isEmpty || nav.available.contains('mailbox'))) {
                        Navigator.pop(ctx);
                        MailboxScreen.composeTo.value = [
                          {'email': email, 'name': '${p['name'] ?? ''}'},
                        ];
                        nav.go('mailbox');
                      } else {
                        safeLaunchUrl(Uri.parse('mailto:${Uri.encodeComponent(email).replaceAll('%40', '@')}'), mode: LaunchMode.externalApplication);
                      }
                    }, color: const Color(0xFF60A5FA)),
                    const SizedBox(width: 8),
                  ],
                  if (phone.isNotEmpty) action(Icons.call_rounded, 'Appeler', () => safeLaunchUrl(Uri(scheme: 'tel', path: phone.replaceAll(' ', ''))), color: const Color(0xFF34D399)),
                ]),
                if (email.isNotEmpty || phone.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  if (email.isNotEmpty) SelectableText(email, style: const TextStyle(color: YoChatColors.soft, fontSize: 13)),
                  if (phone.isNotEmpty) SelectableText(phone, style: const TextStyle(color: YoChatColors.soft, fontSize: 13)),
                ],
                if (socials.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                    for (final e in socials.entries)
                      if (socialNetworks[e.key] != null)
                        ActionChip(
                          backgroundColor: YoChatColors.glass,
                          side: const BorderSide(color: YoChatColors.glassLine),
                          avatar: Icon(socialNetworks[e.key]!.$2, size: 16, color: YoChatColors.yellow),
                          label: Text(socialNetworks[e.key]!.$1, style: const TextStyle(color: Colors.white)),
                          onPressed: () => safeLaunchUrl(Uri.parse('${e.value}'), mode: LaunchMode.externalApplication),
                        ),
                  ]),
                ],
              ]),
            ),
          ),
        );
      },
    );

/// Fond de conversation Yomara : léger dégradé et motif de points (sans image à charger).
class YoCanvasPainter extends CustomPainter {
  YoCanvasPainter(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: dark ? const [YoChatColors.canvasDark, Color(0xFF111C35)] : const [Color(0xFFF3F6FC), YoChatColors.canvas],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(rect),
    );
    final dot = Paint()..color = (dark ? Colors.white : YColors.blue).withValues(alpha: dark ? .035 : .05);
    for (double y = 12; y < size.height; y += 26) {
      for (double x = (y ~/ 26).isEven ? 12 : 25; x < size.width; x += 26) {
        canvas.drawCircle(Offset(x, y), 1.3, dot);
      }
    }
  }

  @override
  bool shouldRepaint(YoCanvasPainter old) => old.dark != dark;
}
