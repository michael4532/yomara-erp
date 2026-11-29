import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'local_db.dart';

/// Tutoriels vidéo de la chaîne YouTube Yomara Technologies : un tuto par écran (1 à 94),
/// regroupés en playlists par espace de travail.
///
/// Les identifiants des vidéos viennent du serveur (`GET /api/tutorials`), complétés par l'éditeur
/// au fil des mises en ligne : un écran dont la vidéo n'est pas encore publiée ne propose rien.
class Tutorial {
  const Tutorial(this.n, this.title, this.screens);

  final int n;
  final String title;
  final List<String> screens;
}

/// Tutos dans l'ordre de la chaîne, avec les écrans qu'ils présentent.
const tutorials = <Tutorial>[
  Tutorial(1, 'Découvrir Yomara ERP', []),
  Tutorial(2, 'Tableau de bord', ['dashboard']),
  Tutorial(3, 'Pilotage & prévisions', ['pilotage']),
  Tutorial(4, 'Rapports & analyses', ['rapports']),
  Tutorial(5, 'Tableaux de bord Excel', ['tableaux_excel']),
  Tutorial(6, 'Assistant IA', ['ia']),
  Tutorial(7, 'Agences', ['agences']),
  Tutorial(8, 'Approbations', ['approbations']),
  Tutorial(9, 'Ventes', ['ventes']),
  Tutorial(10, 'Clients & fournisseurs', ['contacts']),
  Tutorial(11, 'CRM', ['crm']),
  Tutorial(12, 'Force de vente', ['commercial']),
  Tutorial(13, 'Relances & recouvrement', ['relances']),
  Tutorial(14, 'Liens de paiement', ['pay_links']),
  Tutorial(15, 'Contrats & abonnements', ['abonnements']),
  Tutorial(16, 'Facture normalisée (FNE)', ['fne']),
  Tutorial(17, 'Fidélité', ['fidelite']),
  Tutorial(18, 'Rendez-vous', ['rdv']),
  Tutorial(19, 'Caisse', ['pos']),
  Tutorial(20, 'Restaurant', ['restaurant', 'kitchen']),
  Tutorial(21, 'Achats', ['achats', 'purchase_requests']),
  Tutorial(22, 'Importations & locations', ['appro']),
  Tutorial(23, 'Portail fournisseurs', ['portail_fournisseurs']),
  Tutorial(24, 'Produits & services', ['products']),
  Tutorial(25, 'Listes de prix', ['tarifs']),
  Tutorial(26, 'Stock', ['stock']),
  Tutorial(27, 'Lots & séries', ['lots']),
  Tutorial(28, 'Étiquettes', ['labels']),
  Tutorial(29, 'Livraisons', ['logistique']),
  Tutorial(30, 'Parc automobile', ['flotte']),
  Tutorial(31, 'Sorties de matériel', ['materiel']),
  Tutorial(32, 'Maintenance', ['maintenance']),
  Tutorial(33, 'Qualité', ['qualite']),
  Tutorial(34, 'Développement', ['dev']),
  Tutorial(35, 'Fabrication', ['production']),
  Tutorial(36, 'Interventions', ['interventions']),
  Tutorial(37, 'Service client', ['helpdesk']),
  Tutorial(38, 'Projets', ['projets']),
  Tutorial(39, 'Forfaits & livrables', ['prestations']),
  Tutorial(40, 'Planning des ressources', ['planning']),
  Tutorial(41, 'Feuilles de temps', ['feuilles_temps']),
  Tutorial(42, 'Banque & trésorerie', ['tresorerie']),
  Tutorial(43, 'Comptabilité', ['compta']),
  Tutorial(44, 'Analytique & budgets', ['analytique']),
  Tutorial(45, 'Immobilisations', ['immobilisations']),
  Tutorial(46, 'Devises & cours', ['devises']),
  Tutorial(47, 'Notes de frais', ['notes_frais']),
  Tutorial(48, 'Appels de fonds', ['fonds']),
  Tutorial(49, 'Salariés & congés', ['rh', 'mon_espace']),
  Tutorial(50, 'Mon équipe', ['mon_equipe']),
  Tutorial(51, 'Talents', ['talents']),
  Tutorial(52, 'Paie', ['paie']),
  Tutorial(53, 'Présence', ['pointage', 'kiosk']),
  Tutorial(54, 'Recrutement', ['recrutement']),
  Tutorial(55, 'Stratégie & contenus', ['contenus']),
  Tutorial(56, 'Publicité & acquisition', ['acquisition']),
  Tutorial(57, 'Veille concurrentielle', ['veille']),
  Tutorial(58, 'Réseaux sociaux', ['social']),
  Tutorial(59, 'Liens & QR codes', ['liens']),
  Tutorial(60, 'Marketing', ['marketing']),
  Tutorial(61, 'Sondages & formulaires', ['questionnaires']),
  Tutorial(62, 'Avis Google', ['avis_google']),
  Tutorial(63, 'Site web', ['sites']),
  Tutorial(64, 'Boutique en ligne', ['ecommerce']),
  Tutorial(65, 'WooCommerce', ['woocommerce']),
  Tutorial(66, 'Shopify', ['shopify']),
  Tutorial(67, 'Juridique & contrats', ['juridique']),
  Tutorial(68, 'Gestion locative', ['immobilier']),
  Tutorial(69, 'BTP & chantiers', ['btp']),
  Tutorial(70, 'Location de matériel', ['location']),
  Tutorial(71, 'Appels d\'offres & marchés', ['marches_publics']),
  Tutorial(72, 'Événements & salons', ['evenements']),
  Tutorial(73, 'Billetterie', ['billetterie']),
  Tutorial(74, 'Hébergement web', ['hebergement']),
  Tutorial(75, 'Rapports d\'activité', ['activite']),
  Tutorial(76, 'YoMail', ['mailbox']),
  Tutorial(77, 'WhatsApp', ['whatsapp', 'whatsapp_web']),
  Tutorial(78, 'Agenda', ['agenda']),
  Tutorial(79, 'Yomeet : réunions & webinaires', ['visio']),
  Tutorial(80, 'Demandes internes', ['tickets']),
  Tutorial(81, 'Documents', ['ged']),
  Tutorial(82, 'Archives', ['archives']),
  Tutorial(83, 'Signature électronique', ['signature']),
  Tutorial(84, 'Outils PDF', ['pdf']),
  Tutorial(85, 'Équipe & accès', ['team', 'activity_log']),
  Tutorial(86, 'Paramètres', ['settings']),
  Tutorial(87, 'Moyens de paiement', ['payments']),
  Tutorial(88, 'Sauvegardes', ['backups']),
  Tutorial(89, 'Intégrations & API', ['integrations']),
  Tutorial(90, 'Boutique de modules', ['store', 'licenses', 'license']),
  Tutorial(91, 'Parrainage', ['referral']),
  Tutorial(92, 'Import / export', ['import_export']),
  Tutorial(93, 'Migration depuis un autre logiciel', ['migration']),
  Tutorial(94, 'Champs personnalisés', ['champs']),
];

Tutorial? tutorialForScreen(String screen) {
  for (final t in tutorials) {
    if (t.screens.contains(screen)) return t;
  }
  return null;
}

/// Identifiants YouTube connus (numéro du tuto → vidéo), gardés sur l'appareil.
class TutorialVideos {
  static final ValueNotifier<Map<int, String>> videos = ValueNotifier(_cached());
  static DateTime? _loaded;

  /// Ordinateur et version web seulement : les applications mobiles ne proposent pas les vidéos.
  static bool get supported =>
      kIsWeb || defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.linux;

  static Map<int, String> _cached() {
    try {
      if (!LocalDb.isOpen) return {};
      final raw = LocalDb.state().get('tutorial_videos');
      if (raw is! String) return {};
      return _parse(jsonDecode(raw));
    } catch (_) {
      return {};
    }
  }

  static Map<int, String> _parse(dynamic m) => {
        if (m is Map)
          for (final e in m.entries)
            if (int.tryParse('${e.key}') != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch('${e.value}')) int.parse('${e.key}'): '${e.value}',
      };

  /// Rafraîchit la liste (au plus une fois par heure).
  static Future<void> refresh(ApiClient api) async {
    if (!supported) return;
    if (_loaded != null && DateTime.now().difference(_loaded!) < const Duration(hours: 1)) return;
    _loaded = DateTime.now();
    try {
      final res = await api.get('tutorials');
      final data = res is Map ? res['data'] : null;
      final v = _parse(data is Map ? data['videos'] : null);
      videos.value = v;
      if (LocalDb.isOpen) await LocalDb.state().put('tutorial_videos', jsonEncode({for (final e in v.entries) '${e.key}': e.value}));
    } catch (_) {
      // Hors ligne : on garde la liste en cache
    }
  }

  static String? videoFor(String screen) {
    final t = tutorialForScreen(screen);
    return t == null ? null : videos.value[t.n];
  }

  /// Tutos publiés d'un espace (écrans du groupe), dans l'ordre de la chaîne.
  static List<Tutorial> playlist(List<String> screenIds) => [
        for (final t in tutorials)
          if (videos.value.containsKey(t.n) && t.screens.any(screenIds.contains)) t,
      ];
}
