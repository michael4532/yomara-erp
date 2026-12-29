import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/session.dart';
import '../widgets/common.dart';
import '../widgets/yo_chat_kit.dart' show YoChatColors, YoWordmark;
import 'marketing/automations.dart';
import 'marketing/campaigns.dart';
import 'marketing/contacts.dart';
import 'marketing/forms.dart';
import 'marketing/mk_common.dart';
import 'marketing/templates.dart';
import 'messaging_settings_screen.dart';

export 'marketing/campaigns.dart' show CampaignScreen, ContentEditor, ContentEditorState;
export 'marketing/email_builder.dart' show EmailPreview, EmailBuilder, EmailDesign;
import '../../i18n/i18n.dart';

/// Marketing : campagnes, automatisations, contacts et segments, formulaires et pages, modèles.
class MarketingScreen extends StatefulWidget {
  const MarketingScreen({super.key});

  @override
  State<MarketingScreen> createState() => _MarketingScreenState();
}

class _MarketingScreenState extends State<MarketingScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 5, vsync: this);
  Map<String, dynamic>? _d;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = mkMap(await context.read<Session>().api.get('marketing/overview'));
      if (mounted) setState(() => (_d = d, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canManage = context.watch<Session>().can('marketing.manage');
    final narrow = MediaQuery.sizeOf(context).width < 760;
    final reach = mkMap(_d?['reach']);
    final channels = mkMap(_d?['channels']);
    Widget stat(String label, Object? v, IconData icon, Color c) => Container(
          constraints: BoxConstraints(minWidth: narrow ? 140 : 170),
          padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
          decoration: BoxDecoration(color: YoChatColors.glass, borderRadius: BorderRadius.circular(16), border: Border.all(color: YoChatColors.glassLine)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 34, height: 34, decoration: BoxDecoration(color: c.withValues(alpha: .2), borderRadius: BorderRadius.circular(11)), child: Icon(icon, color: c, size: 19)),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(number(v as num?), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 19, height: 1.1)),
              Text(tr(label), style: const TextStyle(color: YoChatColors.soft, fontSize: 11.5)),
            ]),
          ]),
        );
    final hero = Container(
      decoration: const BoxDecoration(gradient: YoChatColors.railGradient),
      padding: EdgeInsets.fromLTRB(narrow ? 16 : 24, 18, narrow ? 12 : 20, 0),
      child: SafeArea(
        bottom: false,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const YoWordmark(second: 'Marketing', size: 20, icon: Icons.campaign_rounded),
            const Spacer(),
            IconButton(
              tooltip: tr('Canaux d\'envoi'),
              color: Colors.white,
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MessagingSettingsScreen())).then((_) => _load()),
              icon: const Icon(Icons.settings_outlined),
            ),
            if (canManage && _d != null)
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: YoChatColors.yellow, foregroundColor: YoChatColors.night, textStyle: const TextStyle(fontWeight: FontWeight.w800)),
                onPressed: () => newCampaign(context, _d!, _load),
                icon: const Icon(Icons.add),
                label: Text(tr(narrow ? 'Campagne' : 'Nouvelle campagne')),
              ),
          ]),
          const SizedBox(height: 6),
          Text(tr('Campagnes e-mail, SMS et WhatsApp, automatisations, formulaires et contacts'), style: const TextStyle(color: YoChatColors.soft, fontSize: 12.5)),
          const SizedBox(height: 14),
          if (_d != null)
            Wrap(spacing: 10, runSpacing: 10, children: [
              stat('Contacts au total', _d!['contacts_total'], Icons.groups_2_outlined, YoChatColors.yellow),
              for (final ch in ['email', 'sms', 'whatsapp'])
                Tooltip(
                  message: tr(channels[ch] == null ? '${mkChannelLabels[ch]} : canal non configuré' : '${mkChannelLabels[ch]} · ${mkProviderNames[channels[ch]] ?? channels[ch]}'),
                  child: Stack(clipBehavior: Clip.none, children: [
                    stat('Contacts ${mkChannelLabels[ch]}', reach[ch], channelIcons[ch] ?? Icons.send, mkChannelColors[ch]!),
                    Positioned(
                      right: 8,
                      top: 8,
                      child: Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: channels[ch] == null ? YoChatColors.soft.withValues(alpha: .5) : YoChatColors.online)),
                    ),
                  ]),
                ),
            ]),
          const SizedBox(height: 10),
          TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            dividerColor: Colors.transparent,
            labelColor: Colors.white,
            unselectedLabelColor: YoChatColors.soft,
            labelStyle: const TextStyle(fontWeight: FontWeight.w800),
            indicator: const UnderlineTabIndicator(borderSide: BorderSide(color: YoChatColors.yellow, width: 3), borderRadius: BorderRadius.vertical(top: Radius.circular(3))),
            tabs: [
              Tab(text: tr('Campagnes')),
              Tab(text: tr('Automatisations')),
              Tab(text: tr('Contacts & listes')),
              Tab(text: tr('Formulaires & pages')),
              Tab(text: tr('Modèles')),
            ],
          ),
        ]),
      ),
    );
    return Column(children: [
      hero,
      Expanded(
        child: Container(
          color: Theme.of(context).brightness == Brightness.dark ? YoChatColors.canvasDark : YoChatColors.canvas,
          child: _d == null
              ? (_error != null ? OnlineOnlyNotice(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
              : TabBarView(controller: _tabs, children: [
                  CampaignsTab(data: _d!, reload: _load, canManage: canManage),
                  AutomationsTab(overview: _d!, canManage: canManage),
                  ContactsTab(data: _d!, reload: _load, canManage: canManage),
                  FormsTab(overview: _d!, canManage: canManage, reload: _load),
                  TemplatesTab(data: _d!, reload: _load, canManage: canManage),
                ]),
        ),
      ),
    ]);
  }
}
