import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/json.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import 'common.dart';

/// Avatar d'une personne : sa photo si elle en a mis une, sinon ses initiales.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.name, this.url, this.radius = 18, this.color = YColors.blue, this.filled = false});
  final String name;
  final String? url;
  final double radius;
  final Color color;
  final bool filled;

  static String initialsOf(String name) => name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();

  @override
  Widget build(BuildContext context) {
    final u = (url ?? '').trim();
    final ini = initialsOf(name);
    final text = Text(ini.isEmpty ? '?' : ini, style: TextStyle(color: filled ? Colors.white : color, fontWeight: FontWeight.w800, fontSize: radius * .68));
    if (u.isEmpty || u == 'null') return CircleAvatar(radius: radius, backgroundColor: filled ? color : color.withValues(alpha: .15), child: text);
    return CircleAvatar(
      radius: radius,
      backgroundColor: color.withValues(alpha: .15),
      child: ClipOval(child: Image.network(u, width: radius * 2, height: radius * 2, fit: BoxFit.cover, errorBuilder: (_, _, _) => text)),
    );
  }
}

/// « Mon profil » : chaque utilisateur règle son nom, sa fonction, son téléphone et sa photo,
/// visibles dans les discussions, les e-mails (expéditeur YoMail, signature) et les menus.
Future<void> showMyProfile(BuildContext context) => showDialog(context: context, builder: (_) => const _MyProfile());

class _MyProfile extends StatefulWidget {
  const _MyProfile();

  @override
  State<_MyProfile> createState() => _MyProfileState();
}

class _MyProfileState extends State<_MyProfile> {
  late final Session s = context.read<Session>();
  late final _name = TextEditingController(text: '${s.user['name'] ?? ''}');
  late final _job = TextEditingController(text: '${s.user['job_title'] ?? ''}'.replaceAll('null', ''));
  late final _phone = TextEditingController(text: '${s.user['phone'] ?? ''}'.replaceAll('null', ''));
  late String? _avatar = s.user['avatar_url'] as String?;
  late final bool _hasMail = s.hasModule('mailbox');
  bool _mailSender = true;
  bool _busy = false;

  Future<void> _photo() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    final bytes = await f.readAsBytes();
    if (bytes.length > 6 * 1024 * 1024) {
      if (mounted) toast(context, tr('Photo trop lourde (6 Mo au plus).'), error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await s.api.uploadForm('me/avatar', {}, 'photo', bytes, f.name);
      setState(() => _avatar = asMap(r['data'])['avatar_url'] as String?);
      await s.refreshBootstrap();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removePhoto() async {
    setState(() => _busy = true);
    try {
      await s.api.delete('me/avatar');
      setState(() => _avatar = null);
      await s.refreshBootstrap();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().length < 2) return toast(context, tr('Indiquez votre nom.'), error: true);
    setState(() => _busy = true);
    try {
      final r = await s.api.put('me/profile', {
        'name': _name.text.trim(),
        'job_title': _job.text.trim(),
        'phone': _phone.text.trim(),
        if (_hasMail) 'mail_sender': _mailSender,
      });
      await s.refreshBootstrap();
      if (!mounted) return;
      final boxes = toDouble(r['mailboxes']).toInt();
      Navigator.pop(context);
      toast(context, tr(boxes > 0 ? 'Profil enregistré. Nom d\'expéditeur mis à jour dans $boxes boîte(s) YoMail.' : 'Profil enregistré.'));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => YAlertDialog(
        title: Text(tr('Mon profil')),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('Vos collègues vous voient ainsi dans les discussions d\'équipe, les e-mails et les fiches partagées.'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13)),
              const SizedBox(height: 16),
              Row(children: [
                PersonAvatar(name: _name.text, url: _avatar, radius: 40),
                const SizedBox(width: 16),
                Expanded(
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    FilledButton.tonalIcon(onPressed: _busy ? null : _photo, icon: const Icon(Icons.photo_camera_outlined, size: 18), label: Text(tr(_avatar == null ? 'Ajouter une photo' : 'Changer la photo'))),
                    if (_avatar != null) TextButton.icon(onPressed: _busy ? null : _removePhoto, icon: const Icon(Icons.delete_outline, size: 18), label: Text(tr('Retirer'))),
                    Text(tr('JPG, PNG ou WebP. Recadrée au carré automatiquement.'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
                  ]),
                ),
              ]),
              const SizedBox(height: 16),
              TextField(controller: _name, decoration: InputDecoration(labelText: tr('Nom affiché')), onChanged: (_) => setState(() {})),
              const SizedBox(height: 10),
              TextField(controller: _job, decoration: InputDecoration(labelText: tr('Fonction (ex. : Responsable commercial)'))),
              const SizedBox(height: 10),
              TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr('Téléphone professionnel'))),
              const SizedBox(height: 6),
              TextField(enabled: false, controller: TextEditingController(text: '${s.user['email'] ?? ''}'), decoration: InputDecoration(labelText: tr('E-mail de connexion (modifiable par un administrateur)'))),
              if (_hasMail)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _mailSender,
                  onChanged: (v) => setState(() => _mailSender = v),
                  title: Text(tr('Utiliser ce nom comme expéditeur de mes boîtes YoMail')),
                  subtitle: Text(tr('Vos nouvelles signatures d\'e-mail reprennent aussi ce nom, cette fonction, ce téléphone et cette photo.')),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Enregistrer'))),
        ],
      );
}
