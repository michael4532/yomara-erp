import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/json.dart';
import '../../core/local_db.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../screens/chat_files.dart' show openChatFile, isVideo;
import 'yo_chat_kit.dart';

/// Panneau « Émojis · Médias » de YoChat, façon Telegram : s'ouvre au-dessus de la zone de saisie.
/// Émojis par catégorie avec les récents en tête ; médias déjà échangés dans la conversation.

const yoEmojiCategories = <(String, IconData, String)>[
  ('Smileys', Icons.emoji_emotions_outlined,
      '😀 😃 😄 😁 😆 😅 🤣 😂 🙂 😉 😊 😇 🥰 😍 🤩 😘 😗 😚 😋 😛 😜 🤪 😝 🤑 🤗 🤭 🤫 🤔 🤐 🤨 😐 😑 😶 😏 😒 🙄 😬 😌 😔 😪 🤤 😴 😷 🤒 🤕 🤢 🤮 🥵 🥶 😵 🤯 🤠 🥳 😎 🤓 🧐 😕 😟 🙁 😮 😯 😲 😳 🥺 😦 😧 😨 😰 😥 😢 😭 😱 😖 😣 😞 😓 😩 😫 🥱 😤 😡 😠 🤬 😈 👿 💀 💩 🤡 👻 👽 🤖'),
  ('Gestes', Icons.waving_hand_outlined,
      '👋 🤚 🖐️ ✋ 🖖 👌 🤌 🤏 ✌️ 🤞 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ 👍 👎 ✊ 👊 🤛 🤜 👏 🙌 👐 🤲 🤝 🙏 ✍️ 💪 🦾 👀 🧠 🫶 💅 🤳'),
  ('Cœurs', Icons.favorite_border,
      '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❣️ 💕 💞 💓 💗 💖 💘 💝 💟 ✨ 🔥 💯 💥 💫 ⭐ 🌟 🎉 🎊 🎁 🏆 🥇 🎯'),
  ('Travail', Icons.work_outline,
      '💼 📁 📂 📄 📃 📑 📊 📈 📉 🗂️ 📅 📆 🗓️ 📌 📍 📎 🖇️ ✏️ 🖊️ 📝 📋 📦 📫 📧 📞 ☎️ 📱 💻 🖥️ 🖨️ ⌨️ 🖱️ 💾 💡 🔍 🔒 🔑 🔧 🛠️ ⚙️ ⏰ ⏳ ✅ ☑️ ❌ ❗ ❓ ⚠️ 🚀 💰 💵 💳 🧾 🏦 🤝'),
  ('Nature et repas', Icons.local_dining_outlined,
      '☀️ 🌤️ ⛅ 🌧️ ⛈️ 🌈 🌙 🌍 🌴 🌳 🌻 🌹 🌸 🍀 🐶 🐱 🐔 🐟 🐄 🐐 🦁 🐘 🍎 🍊 🍋 🍌 🍉 🍇 🍓 🥭 🍍 🥥 🍅 🌶️ 🌽 🥖 🍗 🍖 🍔 🍟 🍕 🥗 🍲 🍚 🍛 🍜 🍰 🎂 🍫 ☕ 🍵 🧃 🥤 🍺 🍷 🥂'),
  ('Voyages et sport', Icons.directions_car_outlined,
      '🚗 🚕 🚌 🚚 🚛 🏍️ 🛵 🚲 ✈️ 🚀 🚢 ⛵ 🚉 🏠 🏢 🏬 🏭 🏥 🏫 ⛪ 🕌 🏟️ ⛽ 🚦 🗺️ 🧭 ⚽ 🏀 🏈 🎾 🏐 🥊 🏃 🚴 🏊 🎮 🎲 🎵 🎶 🎤 🎧 📷 🎬 📺'),
  ('Drapeaux', Icons.flag_outlined,
      '🇨🇮 🇸🇳 🇧🇫 🇲🇱 🇬🇳 🇹🇬 🇧🇯 🇳🇪 🇨🇲 🇬🇦 🇨🇬 🇨🇩 🇬🇭 🇳🇬 🇲🇦 🇹🇳 🇩🇿 🇫🇷 🇧🇪 🇨🇭 🇨🇦 🇺🇸 🇬🇧 🇩🇪 🇪🇸 🇮🇹 🇵🇹 🇨🇳 🏁 🏳️ 🏴'),
];

/// Message fait seulement de 1 à 3 émojis : affiché en grand, comme sur Telegram.
bool isEmojiOnly(String s) {
  final t = s.trim();
  if (t.isEmpty || t.length > 24) return false;
  final noEmoji = t.replaceAll(RegExp(r'(\p{Extended_Pictographic}|\p{Regional_Indicator}|[\u{FE0F}\u{200D}\u{1F3FB}-\u{1F3FF}\s])', unicode: true), '');
  if (noEmoji.isNotEmpty) return false;
  final count = RegExp(r'\p{Extended_Pictographic}', unicode: true).allMatches(t).length + RegExp(r'\p{Regional_Indicator}', unicode: true).allMatches(t).length ~/ 2;
  return count >= 1 && count <= 3;
}

class YoEmojiPanel extends StatefulWidget {
  const YoEmojiPanel({super.key, required this.convId, required this.onEmoji, required this.onAttach});
  final String convId;
  final void Function(String emoji) onEmoji;
  final VoidCallback onAttach;

  @override
  State<YoEmojiPanel> createState() => _YoEmojiPanelState();
}

class _YoEmojiPanelState extends State<YoEmojiPanel> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)..addListener(() => setState(() {}));
  final _scroll = ScrollController();
  final _keys = [for (final _ in yoEmojiCategories) GlobalKey()];
  List<String> _recent = [];
  List<Map<String, dynamic>>? _media;

  @override
  void initState() {
    super.initState();
    try {
      _recent = [for (final e in (LocalDb.meta.get('yochat_recent_emoji') as List? ?? const [])) '$e'];
    } catch (_) {}
  }

  @override
  void dispose() {
    _tabs.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _pick(String e) {
    widget.onEmoji(e);
    _recent = [e, ..._recent.where((x) => x != e)].take(24).toList();
    try {
      LocalDb.meta.put('yochat_recent_emoji', _recent);
    } catch (_) {}
    setState(() {});
  }

  Future<void> _loadMedia() async {
    try {
      final r = await context.read<Session>().api.get('discussions/files', query: {'type': 'media', 'conv': widget.convId, 'limit': '60'});
      if (mounted) setState(() => _media = [for (final x in (r['data'] as List? ?? const [])) asMap(x)]);
    } catch (_) {
      if (mounted) setState(() => _media = []);
    }
  }

  Widget _grid(List<String> list) => Wrap(
        children: [
          for (final e in list)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _pick(e),
              child: SizedBox(width: 44, height: 44, child: Center(child: Text(e, style: const TextStyle(fontSize: 26)))),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hint = Theme.of(context).hintColor;
    if (_tabs.index == 1 && _media == null) _loadMedia();
    return Container(
      height: 320,
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(color: YoChatColors.night.withValues(alpha: .14), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Expanded(
          child: _tabs.index == 0
              ? CustomScrollView(controller: _scroll, cacheExtent: 6000, slivers: [
                  if (_recent.isNotEmpty) ...[
                    SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 4), child: Text(tr('Récents'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: hint)))),
                    SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 8), sliver: SliverToBoxAdapter(child: _grid(_recent))),
                  ],
                  for (final (i, (name, _, list)) in yoEmojiCategories.indexed) ...[
                    SliverToBoxAdapter(key: _keys[i], child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 4), child: Text(tr(name), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: hint)))),
                    SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 8), sliver: SliverToBoxAdapter(child: _grid(list.split(' ')))),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 10)),
                ])
              : _media == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(padding: const EdgeInsets.all(10), children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(children: [
                          Expanded(child: Text(tr('Photos et vidéos de la conversation'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: hint))),
                          FilledButton.tonalIcon(onPressed: widget.onAttach, icon: const Icon(Icons.add_photo_alternate_outlined, size: 18), label: Text(tr('Envoyer'))),
                        ]),
                      ),
                      if (_media!.isEmpty) Padding(padding: const EdgeInsets.all(30), child: Center(child: Text(tr('Aucune photo ni vidéo pour le moment.'), style: TextStyle(color: hint)))),
                      GridView.count(
                        crossAxisCount: 4,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 4,
                        crossAxisSpacing: 4,
                        children: [
                          for (final m in _media!)
                            InkWell(
                              onTap: () => openChatFile(context, m),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: isVideo(m)
                                    ? Container(color: const Color(0xFF1B1B2F), child: const Icon(Icons.play_circle_fill, color: Colors.white, size: 34))
                                    : Image.network('${m['file_url']}', fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined)),
                              ),
                            ),
                        ],
                      ),
                    ]),
        ),
        // Barre du bas : catégories d'émojis + onglets Émojis / Médias
        Container(
          height: 46,
          color: dark ? Colors.white.withValues(alpha: .04) : YoChatColors.canvas,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(children: [
            if (_tabs.index == 0)
              Expanded(
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (final (i, (name, icon, _)) in yoEmojiCategories.indexed)
                    IconButton(
                      tooltip: tr(name),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(icon, size: 20, color: hint),
                      onPressed: () {
                        final c = _keys[i].currentContext;
                        if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 250));
                      },
                    ),
                ]),
              )
            else
              const Spacer(),
            SegmentedButton<int>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact),
              segments: [
                ButtonSegment(value: 0, icon: const Icon(Icons.emoji_emotions_outlined, size: 18), label: Text(tr('Émojis'))),
                ButtonSegment(value: 1, icon: const Icon(Icons.photo_library_outlined, size: 18), label: Text(tr('Médias'))),
              ],
              selected: {_tabs.index},
              onSelectionChanged: (v) => _tabs.animateTo(v.first),
            ),
          ]),
        ),
      ]),
    );
  }
}
