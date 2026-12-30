<?php

namespace App\Modules\Marketing;

/**
 * Modèles premium (e-mail, SMS, WhatsApp) vendus à l'unité dans Marketing › Modèles › Premium.
 * Aperçu gratuit ; une fois payé, le modèle est copié dans les modèles de la société (achat définitif).
 */
class PremiumTemplates
{
    public static function price(): float
    {
        return (float) config('erp.marketing.premium_price', 5000);
    }

    /** Bandeau signature : dégradé, accroche et grand titre. */
    protected static function band(string $kicker, string $title, string $sub, string $c1, string $c2, string $ink = '#FFFFFF'): array
    {
        return ['type' => 'html', 'html' => '<div style="background:linear-gradient(135deg,'.$c1.' 0%,'.$c2.' 100%);background-color:'.$c1.';border-radius:14px;padding:34px 28px;text-align:center;color:'.$ink.';">'
            .'<div style="font-size:12px;letter-spacing:3px;text-transform:uppercase;opacity:.85;margin-bottom:10px;">'.$kicker.'</div>'
            .'<div style="font-size:32px;line-height:1.15;font-weight:800;margin-bottom:10px;">'.$title.'</div>'
            .'<div style="font-size:15px;line-height:1.5;opacity:.92;">'.$sub.'</div></div>'];
    }

    /** Chiffres clés sur une ligne. */
    protected static function stats(array $items, string $color): array
    {
        $td = '';
        foreach ($items as [$n, $l]) {
            $td .= '<td width="'.intdiv(100, count($items)).'%" style="text-align:center;padding:10px 4px;"><div style="font-size:28px;font-weight:800;color:'.$color.';">'.$n.'</div><div style="font-size:12px;color:#5B6B85;">'.$l.'</div></td>';
        }

        return ['type' => 'html', 'html' => '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="border:1px solid #E3E8F1;border-radius:12px;"><tr>'.$td.'</tr></table>'];
    }

    /** Étapes numérotées. */
    protected static function steps(array $items, string $color): array
    {
        $h = '';
        foreach ($items as $i => [$t, $d]) {
            $h .= '<tr><td width="44" valign="top" style="padding:8px 0;"><div style="width:32px;height:32px;line-height:32px;border-radius:16px;background:'.$color.';color:#fff;text-align:center;font-weight:800;">'.($i + 1).'</div></td>'
                .'<td valign="top" style="padding:8px 0;"><div style="font-weight:700;font-size:15px;">'.$t.'</div><div style="font-size:14px;color:#5B6B85;line-height:1.5;">'.$d.'</div></td></tr>';
        }

        return ['type' => 'html', 'html' => '<table role="presentation" width="100%" cellspacing="0" cellpadding="0">'.$h.'</table>'];
    }

    /** Billet : date, heure et lieu. */
    protected static function ticket(string $date, string $time, string $place, string $color): array
    {
        $cell = fn ($k, $v) => '<td style="padding:12px;text-align:center;border-right:1px dashed '.$color.';"><div style="font-size:11px;letter-spacing:2px;color:#5B6B85;text-transform:uppercase;">'.$k.'</div><div style="font-size:16px;font-weight:800;color:'.$color.';">'.$v.'</div></td>';

        return ['type' => 'html', 'html' => '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="border:2px solid '.$color.';border-radius:12px;"><tr>'.$cell('Date', $date).$cell('Heure', $time).'<td style="padding:12px;text-align:center;"><div style="font-size:11px;letter-spacing:2px;color:#5B6B85;text-transform:uppercase;">Lieu</div><div style="font-size:16px;font-weight:800;color:'.$color.';">'.$place.'</div></td></tr></table>'];
    }

    /** « \\n » écrit dans les textes entre apostrophes : vrais retours à la ligne. */
    protected static function nl(array $blocks): array
    {
        array_walk_recursive($blocks, function (&$v) {
            if (is_string($v)) {
                $v = str_replace('\\n', "\n", $v);
            }
        });

        return $blocks;
    }

    protected static function foot(): array
    {
        return ['type' => 'footer', 'text' => "{{entreprise}} · Vous recevez cet e-mail car vous êtes client ou abonné.\n[Se désinscrire]({{lien_desinscription}})", 'align' => 'center'];
    }

    public static function emails(): array
    {
        $i = fn ($n) => EmailLayouts::img($n);
        $social = ['type' => 'social', 'website' => 'https://', 'facebook' => 'https://facebook.com/', 'instagram' => 'https://instagram.com/', 'whatsapp' => '2250700000000'];
        $serif = 'Georgia, \'Times New Roman\', serif';
        $e = fn (string $key, string $name, string $cat, string $desc, array $style, string $subject, string $pre, array $blocks) => [
            'key' => 'p_'.$key, 'channel' => 'email', 'name' => $name, 'category' => $cat, 'description' => $desc, 'style' => $style,
            'subject' => $subject, 'preheader' => $pre, 'blocks' => self::nl(array_merge($blocks, [self::foot()])),
        ];

        return [
            $e('soldes', 'Grandes soldes de fin d\'année', 'Vente', 'Bandeau doré, compte à rebours, six produits remisés et code personnel',
                ['primary' => '#B8860B', 'background' => '#1A1A1A', 'card' => '#FFFFFF', 'text' => '#1A1A1A'], '{{prenom}}, les grandes soldes commencent', 'Jusqu\'à -50 % pendant 10 jours', [
                    self::band('Du 20 au 31 décembre', 'Jusqu\'à -50 %', 'Les plus belles remises de l\'année, réservées à nos clients.', '#1A1A1A', '#B8860B'),
                    ['type' => 'text', 'text' => 'Bonjour {{prenom}},\n\nPour finir l\'année en beauté, **{{entreprise}}** baisse ses prix sur plus de 200 articles. Les quantités sont limitées : les premiers servis seront les mieux servis.', 'align' => 'center'],
                    ['type' => 'products', 'title' => 'Sélection coup de cœur', 'button_label' => 'Je réserve', 'items' => [
                        ['image' => $i('product-1.jpg'), 'name' => 'Sac cuir', 'price' => '17 500 F', 'old_price' => '35 000 F', 'url' => 'https://'],
                        ['image' => $i('product-2.jpg'), 'name' => 'Baskets', 'price' => '21 000 F', 'old_price' => '30 000 F', 'url' => 'https://'],
                        ['image' => $i('product-3.jpg'), 'name' => 'Gourde isotherme', 'price' => '4 900 F', 'old_price' => '7 000 F', 'url' => 'https://'],
                    ]],
                    ['type' => 'coupon', 'text' => '-10 % supplémentaires avec votre code', 'code' => 'VIP-{{prenom}}', 'expires' => 'Valable jusqu\'au 31 décembre'],
                    ['type' => 'button', 'label' => 'Voir toutes les remises', 'url' => 'https://', 'align' => 'center'],
                    $social,
                ]),
            $e('black_friday', 'Black Friday', 'Vente', 'Fond noir, néon jaune, offres en cascade et urgence', ['primary' => '#FFD400', 'background' => '#0A0A0A', 'card' => '#111111', 'text' => '#F5F5F5'],
                'BLACK FRIDAY : 24 h pour en profiter', 'Nos plus grosses remises de l\'année', [
                    self::band('Un seul jour', 'BLACK FRIDAY', 'Vendredi de 00 h à 23 h 59 : prix cassés en magasin et en ligne.', '#0A0A0A', '#2B2B2B', '#FFD400'),
                    self::stats([['-70 %', 'sur l\'électronique'], ['-50 %', 'sur la mode'], ['0 F', 'livraison Abidjan']], '#FFD400'),
                    ['type' => 'product', 'image' => $i('product-6.jpg'), 'name' => 'L\'offre star', 'description' => 'Stock limité à 50 pièces.', 'price' => '59 000 F', 'button_label' => 'Je fonce', 'url' => 'https://'],
                    ['type' => 'button', 'label' => 'Accéder aux offres', 'url' => 'https://', 'align' => 'center', 'color' => '#FFD400'],
                ]),
            $e('ouverture', 'Ouverture de boutique', 'Événement', 'Annonce d\'inauguration avec billet, plan d\'accès et cadeau de bienvenue', ['primary' => '#0E9F6E', 'background' => '#EEF8F3'],
                'Nous ouvrons nos portes, {{prenom}} !', 'Inauguration samedi : cadeau pour les 100 premiers', [
                    ['type' => 'hero', 'image' => $i('welcome.jpg'), 'title' => 'Grande inauguration', 'text' => 'Notre nouvelle boutique vous attend. Animations, dégustation et cadeaux toute la journée.', 'bg_color' => '#0E9F6E'],
                    self::ticket('Samedi 14', '10 h – 20 h', 'Cocody, Riviera 3', '#0E9F6E'),
                    ['type' => 'columns3', 'cols' => [['title' => 'Cadeau', 'text' => 'Offert aux 100 premiers visiteurs'], ['title' => 'Tombola', 'text' => 'Un panier garni à gagner'], ['title' => 'Musique', 'text' => 'DJ et ambiance dès 16 h']]],
                    ['type' => 'button', 'label' => 'Voir l\'itinéraire', 'url' => 'https://', 'align' => 'center'],
                    $social,
                ]),
            $e('appli', 'Lancement d\'application mobile', 'Vente', 'Présentation d\'appli en trois étapes et liens des stores', ['primary' => '#5B3DF5', 'background' => '#F3F1FF'],
                'Notre application est disponible', 'Commandez en 3 clics depuis votre téléphone', [
                    self::band('Nouveau', 'Tout {{entreprise}} dans votre poche', 'Commandes, suivi, fidélité : téléchargez l\'application gratuite.', '#5B3DF5', '#00C2FF'),
                    self::steps([['Téléchargez', 'Sur Google Play ou l\'App Store.'], ['Connectez-vous', 'Avec votre numéro de téléphone.'], ['Profitez', '500 points offerts à la première commande.']], '#5B3DF5'),
                    ['type' => 'columns', 'left' => '[Google Play](https://)', 'right' => '[App Store](https://)'],
                    ['type' => 'button', 'label' => 'Télécharger l\'application', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('webinaire', 'Invitation à un webinaire', 'Événement', 'Programme, intervenants et inscription en un clic', ['primary' => '#0B5FFF', 'background' => '#EEF3FF', 'font' => 'Verdana, Geneva, sans-serif'],
                '{{prenom}}, une heure pour faire grandir votre activité', 'Webinaire gratuit, places limitées', [
                    self::band('Webinaire gratuit', 'Vendre plus avec le digital', 'Une heure de conseils concrets, en direct, avec questions-réponses.', '#0B1B3A', '#0B5FFF'),
                    self::ticket('Jeudi 18', '15 h GMT', 'En ligne', '#0B5FFF'),
                    self::steps([['Les bases qui marchent', 'Réseaux sociaux, WhatsApp, e-mail : ce qui rapporte vraiment.'], ['Études de cas', 'Trois entreprises ivoiriennes qui ont doublé leurs ventes.'], ['Vos questions', '20 minutes d\'échange en direct.']], '#0B5FFF'),
                    ['type' => 'button', 'label' => 'Je réserve ma place', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('gala', 'Soirée de gala VIP', 'Événement', 'Invitation élégante noir et or, typographie à empattements, tenue exigée', ['primary' => '#C9A227', 'background' => '#0D0D0D', 'card' => '#151515', 'text' => '#F3EBD3', 'font' => $serif],
                'Invitation personnelle', 'Une soirée d\'exception', [
                    self::band('Sur invitation', 'Soirée de gala', 'Nous avons l\'honneur de vous convier à une soirée d\'exception.', '#151515', '#3A2E0C', '#F3EBD3'),
                    ['type' => 'text', 'text' => 'Cher(e) {{prenom}},\n\nPour célébrer nos 10 ans, **{{entreprise}}** réunit ses partenaires autour d\'un dîner, de musique live et de surprises.', 'align' => 'center'],
                    self::ticket('Vendredi 27', '19 h 30', 'Sofitel Ivoire', '#C9A227'),
                    ['type' => 'text', 'text' => '*Tenue de soirée exigée · Réponse souhaitée avant le 20*', 'align' => 'center'],
                    ['type' => 'button', 'label' => 'Confirmer ma présence', 'url' => 'https://', 'align' => 'center', 'color' => '#C9A227'],
                ]),
            $e('rentree', 'Rentrée scolaire', 'Vente', 'Liste de fournitures, packs par niveau et paiement échelonné', ['primary' => '#F97316', 'background' => '#FFF6EC'],
                'Rentrée : vos packs prêts à emporter', 'Fournitures, uniformes, cartables : tout au même endroit', [
                    ['type' => 'hero', 'image' => $i('article-2.jpg'), 'title' => 'Une rentrée sans stress', 'text' => 'Des packs complets par classe, préparés à l\'avance.', 'bg_color' => '#F97316'],
                    ['type' => 'columns3', 'cols' => [['title' => 'Primaire', 'text' => 'Pack complet dès 25 000 F'], ['title' => 'Collège', 'text' => 'Pack complet dès 35 000 F'], ['title' => 'Lycée', 'text' => 'Pack complet dès 45 000 F']]],
                    ['type' => 'text', 'text' => 'Paiement en **3 fois sans frais** par Mobile Money. Retrait en boutique ou livraison à domicile.', 'align' => 'center'],
                    ['type' => 'button', 'label' => 'Commander mon pack', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('fetes_religieuses', 'Vœux de Tabaski et Ramadan', 'Fêtes', 'Message de paix, motif vert et or, horaires et offre de fête', ['primary' => '#0F7B3F', 'background' => '#F2F8F3', 'font' => $serif],
                'Bonne fête, {{prenom}}', 'Nos vœux de paix et de partage', [
                    self::band('Fête de partage', 'Barka da Sallah', 'Que cette fête apporte paix, santé et prospérité à votre famille.', '#0F7B3F', '#C9A227'),
                    ['type' => 'text', 'text' => 'Toute l\'équipe de **{{entreprise}}** vous souhaite une excellente fête. Pour l\'occasion, nos horaires changent :', 'align' => 'center'],
                    self::stats([['Veille', '8 h – 21 h'], ['Jour J', 'Fermé'], ['Lendemain', '10 h – 18 h']], '#0F7B3F'),
                    ['type' => 'coupon', 'text' => 'Votre cadeau de fête', 'code' => 'FETE15', 'expires' => '-15 % pendant 7 jours'],
                ]),
            $e('saint_valentin', 'Saint-Valentin', 'Fêtes', 'Rose et bordeaux, idées cadeaux pour elle et lui', ['primary' => '#C2185B', 'background' => '#FFF0F5', 'font' => $serif],
                'Faites-lui plaisir, {{prenom}} ❤', 'Idées cadeaux livrées le 14', [
                    self::band('14 février', 'Dites-le avec style', 'Nos plus belles idées cadeaux, emballées et livrées le jour J.', '#C2185B', '#7B1035'),
                    ['type' => 'products', 'title' => 'Pour elle · Pour lui', 'button_label' => 'Offrir', 'items' => [
                        ['image' => $i('product-4.jpg'), 'name' => 'Coffret parfum', 'price' => '25 000 F', 'url' => 'https://'],
                        ['image' => $i('product-5.jpg'), 'name' => 'Montre', 'price' => '45 000 F', 'url' => 'https://'],
                        ['image' => $i('product-1.jpg'), 'name' => 'Sac', 'price' => '30 000 F', 'url' => 'https://'],
                    ]],
                    ['type' => 'text', 'text' => 'Emballage cadeau et carte personnalisée **offerts**.', 'align' => 'center'],
                ]),
            $e('fete_meres', 'Fête des mères', 'Fêtes', 'Hommage tendre, sélection de cadeaux et message à personnaliser', ['primary' => '#D9467A', 'background' => '#FFF4F7'],
                'Pour la meilleure des mamans', 'Une sélection pensée pour elle', [
                    ['type' => 'hero', 'image' => $i('birthday.jpg'), 'title' => 'Bonne fête maman', 'text' => 'Parce qu\'elle mérite le meilleur, toute l\'année.', 'bg_color' => '#D9467A'],
                    ['type' => 'columns3', 'cols' => [['image' => $i('product-4.jpg'), 'title' => 'Bien-être', 'text' => 'Soins et parfums'], ['image' => $i('product-1.jpg'), 'title' => 'Mode', 'text' => 'Sacs et pagnes'], ['image' => $i('product-5.jpg'), 'title' => 'Bijoux', 'text' => 'Or et argent']]],
                    ['type' => 'quote', 'text' => 'Un cadeau qui vient du cœur vaut tous les trésors.', 'author' => 'L\'équipe {{entreprise}}'],
                    ['type' => 'button', 'label' => 'Choisir son cadeau', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('restaurant_menu', 'Menu de la semaine (restaurant)', 'Restauration', 'Plats du jour, prix, réservation et livraison', ['primary' => '#B4441C', 'background' => '#FBF3EA', 'font' => $serif],
                'Au menu cette semaine', 'Garba royal, kédjénou, alloco… réservez votre table', [
                    self::band('Cette semaine', 'Le menu du chef', 'Produits frais du marché, cuisinés le jour même.', '#5A1E0B', '#B4441C'),
                    ['type' => 'products', 'title' => 'Plats du jour', 'button_label' => 'Commander', 'items' => [
                        ['image' => $i('article-1.jpg'), 'name' => 'Kédjénou de poulet', 'price' => '5 000 F', 'url' => 'https://'],
                        ['image' => $i('article-3.jpg'), 'name' => 'Poisson braisé', 'price' => '7 000 F', 'url' => 'https://'],
                        ['image' => $i('article-2.jpg'), 'name' => 'Sauce graine', 'price' => '4 500 F', 'url' => 'https://'],
                    ]],
                    ['type' => 'columns', 'left' => '**Sur place**\nDu lundi au samedi, 11 h – 23 h', 'right' => '**Livraison**\nAbidjan, en 45 minutes'],
                    ['type' => 'button', 'label' => 'Réserver une table', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('hotel', 'Offre séjour (hôtel)', 'Hôtellerie', 'Chambre, petit-déjeuner, piscine : forfait week-end', ['primary' => '#0F6E7A', 'background' => '#EEF7F8', 'font' => $serif],
                'Un week-end rien que pour vous', 'Forfait 2 nuits, petit-déjeuner inclus', [
                    ['type' => 'hero', 'image' => $i('event.jpg'), 'title' => 'Évadez-vous ce week-end', 'text' => '2 nuits, petit-déjeuner et accès spa à prix doux.', 'bg_color' => '#0F6E7A'],
                    self::stats([['2 nuits', 'chambre supérieure'], ['Inclus', 'petit-déjeuner'], ['-25 %', 'sur le spa']], '#0F6E7A'),
                    ['type' => 'product', 'image' => $i('welcome.jpg'), 'name' => 'Forfait Évasion', 'description' => 'Pour deux personnes, valable jusqu\'à fin du mois.', 'price' => '120 000 F', 'button_label' => 'Réserver', 'url' => 'https://'],
                ]),
            $e('immobilier', 'Nouveau programme immobilier', 'Immobilier', 'Résidence, plans, prix de lancement et visite', ['primary' => '#1D3557', 'background' => '#F1F4F8'],
                'Devenez propriétaire, {{prenom}}', 'Prix de lancement sur 20 logements', [
                    self::band('Prix de lancement', 'Résidence Les Palmiers', 'Appartements du 2 au 4 pièces, livraison en 18 mois.', '#1D3557', '#457B9D'),
                    self::stats([['20', 'logements'], ['dès 35 M', 'F CFA'], ['15 ans', 'paiement']], '#1D3557'),
                    ['type' => 'columns', 'left_image' => $i('service-custom.jpg'), 'left' => '**3 pièces**\n92 m², balcon, parking', 'right_image' => $i('service-web.jpg'), 'right' => '**4 pièces**\n125 m², terrasse, 2 parkings'],
                    ['type' => 'button', 'label' => 'Planifier une visite', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('sante', 'Campagne de dépistage (santé)', 'Santé', 'Message de prévention, créneaux et prise de rendez-vous', ['primary' => '#0077B6', 'background' => '#EEF7FC'],
                'Votre santé d\'abord, {{prenom}}', 'Bilan de santé à tarif préférentiel ce mois-ci', [
                    self::band('Ce mois-ci', 'Faites votre bilan de santé', 'Dépistage diabète, tension et cholestérol en 30 minutes.', '#0077B6', '#00B4D8'),
                    self::steps([['Prenez rendez-vous', 'En ligne ou par téléphone.'], ['Venez à jeun', 'Le matin, entre 7 h et 10 h.'], ['Recevez vos résultats', 'Par SMS sous 48 h, avec conseils du médecin.']], '#0077B6'),
                    ['type' => 'button', 'label' => 'Prendre rendez-vous', 'url' => 'https://', 'align' => 'center'],
                    ['type' => 'text', 'text' => '*Ce message ne remplace pas l\'avis d\'un médecin.*', 'align' => 'center'],
                ]),
            $e('epargne', 'Offre d\'épargne (banque, microfinance)', 'Finance', 'Taux, simulation et ouverture de compte en agence ou en ligne', ['primary' => '#00563F', 'background' => '#F0F6F3'],
                'Faites fructifier votre épargne', 'Jusqu\'à 5 % par an, sans frais d\'ouverture', [
                    self::band('Compte épargne', 'Jusqu\'à 5 % par an', 'Votre argent travaille pour vous, en toute sécurité.', '#00563F', '#2D9C6E'),
                    self::stats([['5 %', 'taux annuel'], ['0 F', 'ouverture'], ['24 h', 'retrait']], '#00563F'),
                    ['type' => 'text', 'text' => 'Exemple : 50 000 F par mois pendant 3 ans deviennent environ **1 940 000 F**.'],
                    ['type' => 'button', 'label' => 'Ouvrir mon compte', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('etude_cas', 'Étude de cas client (agence, B2B)', 'Prospection', 'Problème, solution, résultats chiffrés et témoignage', ['primary' => '#6C2BD9', 'background' => '#F6F2FE'],
                'Comment nous avons doublé ses ventes', 'Étude de cas : résultats en 90 jours', [
                    self::band('Étude de cas', '+120 % de ventes en 90 jours', 'Comment une boutique d\'Abidjan a transformé ses réseaux sociaux.', '#2A0E61', '#6C2BD9'),
                    ['type' => 'columns', 'left' => '**Le défi**\nPeu de visibilité en ligne et des ventes stagnantes.', 'right' => '**Notre réponse**\nSite rapide, publicités ciblées et relances WhatsApp.'],
                    self::stats([['+120 %', 'ventes'], ['x3', 'abonnés'], ['-40 %', 'coût client']], '#6C2BD9'),
                    ['type' => 'quote', 'text' => 'Nous recevons maintenant des commandes tous les jours.', 'author' => 'Gérante, boutique de mode'],
                    ['type' => 'button', 'label' => 'Obtenir les mêmes résultats', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('magazine', 'Newsletter magazine', 'Information', 'Mise en page éditoriale : à la une, brèves et agenda', ['primary' => '#111111', 'background' => '#F5F2EC', 'font' => $serif],
                'Le mag de {{entreprise}} — édition du mois', 'À la une, brèves et agenda', [
                    ['type' => 'menu', 'links' => "À la une|https://\nBrèves|https://\nAgenda|https://"],
                    ['type' => 'image', 'url' => $i('news.jpg'), 'alt' => 'À la une'],
                    ['type' => 'heading', 'text' => 'À la une : l\'année de tous les projets'],
                    ['type' => 'text', 'text' => 'Nouveaux services, nouvelles équipes, nouveaux clients : retour sur ce qui a marqué notre mois. [Lire l\'article](https://)'],
                    ['type' => 'columns3', 'cols' => [['image' => $i('article-1.jpg'), 'title' => 'Brève', 'text' => 'Nouvelle agence à Bouaké.'], ['image' => $i('article-2.jpg'), 'title' => 'Portrait', 'text' => 'Rencontre avec notre équipe.'], ['image' => $i('article-3.jpg'), 'title' => 'Agenda', 'text' => 'Nos rendez-vous du mois.']]],
                    $social,
                ]),
            $e('rapport_annuel', 'Bilan annuel en chiffres', 'Information', 'Chiffres clés, temps forts et remerciements', ['primary' => '#0B5FFF', 'background' => '#F4F6FB'],
                'Notre année en chiffres', 'Merci pour votre confiance', [
                    self::band('Bilan de l\'année', 'Merci, {{prenom}} !', 'Grâce à vous, cette année a été exceptionnelle.', '#0B1B3A', '#0B5FFF'),
                    self::stats([['12 000', 'clients servis'], ['98 %', 'satisfaits'], ['4', 'nouvelles agences']], '#0B5FFF'),
                    self::steps([['Janvier', 'Lancement de la livraison à domicile.'], ['Juin', 'Ouverture de l\'agence de Yamoussoukro.'], ['Novembre', 'Application mobile disponible.']], '#0B5FFF'),
                    ['type' => 'button', 'label' => 'Découvrir nos projets', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('recrutement', 'Nous recrutons', 'Ressources humaines', 'Postes ouverts, avantages et candidature', ['primary' => '#E63946', 'background' => '#FFF3F3'],
                'Rejoignez l\'équipe {{entreprise}}', '3 postes ouverts à Abidjan', [
                    self::band('Recrutement', 'Rejoignez une équipe qui grandit', 'Nous cherchons des talents motivés pour accompagner notre croissance.', '#1D1D1D', '#E63946'),
                    ['type' => 'columns3', 'cols' => [['title' => 'Commercial(e)', 'text' => 'CDI · Abidjan'], ['title' => 'Comptable', 'text' => 'CDI · Plateau'], ['title' => 'Livreur', 'text' => 'CDD · Cocody']]],
                    ['type' => 'columns', 'left' => '**Nos avantages**\nPrimes, assurance santé, formation.', 'right' => '**Le processus**\nCV, entretien, réponse sous 10 jours.'],
                    ['type' => 'button', 'label' => 'Postuler', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('parrainage', 'Programme de parrainage', 'Fidélisation', 'Récompense double, code personnel et étapes', ['primary' => '#00A86B', 'background' => '#EFFAF5'],
                'Parrainez et gagnez, {{prenom}}', '5 000 F pour vous, 5 000 F pour votre filleul', [
                    self::band('Parrainage', '5 000 F + 5 000 F', 'Pour vous et pour chaque ami que vous nous présentez.', '#00704A', '#00A86B'),
                    self::steps([['Partagez votre code', 'Par WhatsApp, SMS ou réseaux sociaux.'], ['Votre ami commande', 'Il reçoit 5 000 F de réduction.'], ['Vous êtes récompensé', '5 000 F crédités sur votre compte.']], '#00A86B'),
                    ['type' => 'coupon', 'text' => 'Votre code de parrainage', 'code' => 'AMI-{{prenom}}', 'expires' => 'Sans limite de filleuls'],
                ]),
            $e('panier', 'Panier abandonné', 'Vente', 'Rappel doux, produit gardé, garanties et bouton de reprise', ['primary' => '#FF6B00', 'background' => '#FFF6EE'],
                '{{prenom}}, votre panier vous attend', 'Nous l\'avons gardé de côté pour vous', [
                    ['type' => 'heading', 'text' => 'Vous avez oublié quelque chose ?', 'align' => 'center'],
                    ['type' => 'product', 'image' => $i('product-2.jpg'), 'name' => 'Votre article', 'description' => 'Gardé pour vous pendant 48 h.', 'price' => '24 500 F', 'button_label' => 'Finaliser ma commande', 'url' => 'https://'],
                    ['type' => 'columns3', 'cols' => [['title' => 'Paiement', 'text' => 'Mobile Money ou à la livraison'], ['title' => 'Livraison', 'text' => '24 h à Abidjan'], ['title' => 'Retour', 'text' => '7 jours pour changer d\'avis']]],
                    ['type' => 'coupon', 'text' => 'Un petit coup de pouce', 'code' => 'RETOUR5', 'expires' => '-5 % pendant 48 h'],
                ]),
            $e('livraison', 'Commande expédiée', 'Service client', 'Suivi en étapes, récapitulatif et contact livreur', ['primary' => '#2563EB', 'background' => '#F1F5FF'],
                'Votre commande est en route', 'Suivez votre livraison en temps réel', [
                    self::band('Bonne nouvelle', 'Votre commande arrive', 'Votre colis a quitté notre entrepôt.', '#1E3A8A', '#2563EB'),
                    self::steps([['Commande confirmée', 'Nous avons bien reçu votre paiement.'], ['Expédiée', 'Le livreur est en route.'], ['Livrée', 'Aujourd\'hui entre 14 h et 18 h.']], '#2563EB'),
                    ['type' => 'button', 'label' => 'Suivre ma livraison', 'url' => 'https://', 'align' => 'center'],
                    ['type' => 'text', 'text' => 'Une question ? Répondez simplement à cet e-mail ou écrivez-nous sur WhatsApp.', 'align' => 'center'],
                ]),
            $e('onboarding', 'Bienvenue en 3 étapes (logiciel, service)', 'Fidélisation', 'Accueil d\'un nouveau client avec démarrage guidé', ['primary' => '#7C3AED', 'background' => '#F5F3FF'],
                'Bienvenue {{prenom}} ! Démarrez en 3 étapes', 'Tout est prêt pour vous', [
                    self::band('Bienvenue', 'Ravi de vous compter parmi nous', 'Voici comment bien démarrer en moins de 10 minutes.', '#4C1D95', '#7C3AED'),
                    self::steps([['Complétez votre profil', 'Logo, coordonnées, préférences.'], ['Invitez votre équipe', 'Chacun avec ses droits.'], ['Lancez-vous', 'Votre première action en un clic.']], '#7C3AED'),
                    ['type' => 'button', 'label' => 'Commencer maintenant', 'url' => 'https://', 'align' => 'center'],
                    ['type' => 'text', 'text' => 'Besoin d\'aide ? Notre équipe répond 6 j/7 par WhatsApp.', 'align' => 'center'],
                ]),
            $e('salon', 'Invitation à un salon (stand)', 'Événement', 'Badge gratuit, numéro de stand et nouveautés présentées', ['primary' => '#D97706', 'background' => '#FFF8EB'],
                'Retrouvez-nous au salon, stand B12', 'Badge gratuit avec ce code', [
                    self::band('Salon professionnel', 'Rendez-vous stand B12', 'Démonstrations, nouveautés et offres réservées aux visiteurs.', '#78350F', '#D97706'),
                    self::ticket('15 – 17 mars', '9 h – 18 h', 'Parc des expositions', '#D97706'),
                    ['type' => 'coupon', 'text' => 'Votre badge visiteur gratuit', 'code' => 'SALON-B12', 'expires' => 'À présenter à l\'accueil'],
                    ['type' => 'button', 'label' => 'Prendre rendez-vous sur le stand', 'url' => 'https://', 'align' => 'center'],
                ]),
            $e('don', 'Appel aux dons (ONG, association)', 'Solidarité', 'Cause, impact concret par montant et don en ligne', ['primary' => '#E76F51', 'background' => '#FDF4F1'],
                'Ensemble, changeons des vies', 'Chaque don compte', [
                    ['type' => 'hero', 'image' => $i('article-2.jpg'), 'title' => 'Offrez une rentrée à un enfant', 'text' => 'Cette année, aidez-nous à équiper 1 000 élèves.', 'bg_color' => '#E76F51'],
                    self::stats([['5 000 F', 'un kit de fournitures'], ['15 000 F', 'un uniforme et un cartable'], ['50 000 F', 'une année de cantine']], '#E76F51'),
                    ['type' => 'button', 'label' => 'Je fais un don', 'url' => 'https://', 'align' => 'center'],
                    ['type' => 'text', 'text' => 'Don par Mobile Money accepté. Un reçu vous est envoyé.', 'align' => 'center'],
                ]),
            $e('renouvellement', 'Renouvellement d\'abonnement', 'Service client', 'Échéance, avantages conservés et renouvellement en un clic', ['primary' => '#0F766E', 'background' => '#EFFAF8'],
                'Votre abonnement arrive à échéance', 'Renouvelez pour garder vos avantages', [
                    self::band('Rappel', 'Plus que 7 jours', 'Votre abonnement prend fin bientôt : renouvelez sans interruption.', '#134E4A', '#0F766E'),
                    ['type' => 'columns3', 'cols' => [['title' => 'Sans coupure', 'text' => 'Vos services restent actifs'], ['title' => '-10 %', 'text' => 'Sur le paiement annuel'], ['title' => '2 min', 'text' => 'Par Mobile Money']]],
                    ['type' => 'button', 'label' => 'Renouveler maintenant', 'url' => 'https://', 'align' => 'center'],
                ]),
        ];
    }

    public static function texts(): array
    {
        $t = fn (string $ch, string $key, string $cat, string $name, string $text) => ['key' => 'p_'.$ch.'_'.$key, 'channel' => $ch, 'category' => $cat, 'name' => $name, 'description' => mb_substr(str_replace("\n", ' ', $text), 0, 90).'…', 'text' => $text];

        return [
            // SMS : 160 caractères environ, une idée, une action
            $t('sms', 'vente_flash', 'Vente', 'Vente flash 24 h', '{{entreprise}} : VENTE FLASH 24 h ! Jusqu\'à -40 % sur tout le magasin, aujourd\'hui seulement. Code FLASH40. Stop SMS : répondez STOP'),
            $t('sms', 'nouveaute', 'Vente', 'Arrivage exclusif', '{{prenom}}, arrivage exclusif chez {{entreprise}} ! Les premières pièces sont pour nos clients fidèles : passez avant samedi.'),
            $t('sms', 'rdv_j1', 'Service client', 'Rappel de rendez-vous J-1', 'Rappel : {{prenom}}, votre rendez-vous chez {{entreprise}} est demain. Un empêchement ? Répondez 2 pour le déplacer.'),
            $t('sms', 'paiement', 'Service client', 'Paiement reçu', 'Merci {{prenom}} ! Nous avons bien reçu votre paiement. {{entreprise}} prépare votre commande, vous serez prévenu à l\'expédition.'),
            $t('sms', 'relance_facture', 'Finance', 'Relance de facture courtoise', 'Bonjour {{prenom}}, sauf erreur, votre facture {{entreprise}} reste à régler. Paiement possible par Mobile Money. Merci de votre confiance.'),
            $t('sms', 'anniversaire', 'Fidélisation', 'Anniversaire VIP', 'Joyeux anniversaire {{prenom}} ! {{entreprise}} vous offre -20 % toute la semaine avec le code BDAY20. Belle journée !'),
            $t('sms', 'retour', 'Fidélisation', 'Client inactif', '{{prenom}}, cela fait longtemps ! {{entreprise}} vous réserve un cadeau à votre prochaine visite. Valable 15 jours.'),
            $t('sms', 'evenement', 'Événement', 'Invitation événement', '{{entreprise}} vous invite samedi à 16 h : animations, dégustation et surprises ! Répondez OUI pour réserver votre place.'),
            $t('sms', 'livraison', 'Service client', 'Livraison du jour', '{{prenom}}, votre commande {{entreprise}} sera livrée aujourd\'hui entre 14 h et 18 h. Le livreur vous appellera avant de passer.'),
            $t('sms', 'avis', 'Fidélisation', 'Note de satisfaction', 'Merci {{prenom}} ! Notez votre expérience chez {{entreprise}} de 1 à 5 en répondant à ce SMS. Votre avis nous fait grandir.'),
            $t('sms', 'fetes', 'Fêtes', 'Vœux de fin d\'année', 'Toute l\'équipe {{entreprise}} vous souhaite de joyeuses fêtes, {{prenom}} ! Merci pour cette belle année à vos côtés.'),
            $t('sms', 'stock', 'Vente', 'Produit de nouveau disponible', 'Bonne nouvelle {{prenom}} : l\'article que vous attendiez est de nouveau disponible chez {{entreprise}}. Réservez-le vite, stock limité !'),
            // WhatsApp : plus riche, mise en forme *gras*, listes et émojis
            $t('whatsapp', 'catalogue', 'Vente', 'Catalogue de la semaine', "Bonjour {{prenom}} 👋\n\n*Les nouveautés {{entreprise}} sont là !* 🛍️\n\n✅ Livraison 24 h à Abidjan\n✅ Paiement Mobile Money ou à la livraison\n✅ Échange sous 7 jours\n\nRépondez *CATALOGUE* pour recevoir toutes les photos et les prix 📸"),
            $t('whatsapp', 'promo', 'Vente', 'Promotion du week-end', "🔥 *PROMO DU WEEK-END* 🔥\n\n{{prenom}}, profitez de *-30 %* sur une sélection jusqu'à dimanche minuit !\n\n🎁 Code : *WEEKEND30*\n📍 En boutique et en ligne\n\nRépondez *JE VEUX* et nous vous réservons votre article."),
            $t('whatsapp', 'bienvenue', 'Fidélisation', 'Bienvenue nouveau client', "Bienvenue chez *{{entreprise}}*, {{prenom}} ! 🎉\n\nVoici ce que nous pouvons faire pour vous :\n1️⃣ Commander un produit\n2️⃣ Suivre une commande\n3️⃣ Parler à un conseiller\n\nRépondez simplement par le chiffre de votre choix 😊"),
            $t('whatsapp', 'devis', 'Prospection', 'Envoi de devis', "Bonjour {{prenom}},\n\nComme convenu, voici votre *devis {{entreprise}}* 📄\n\n• Validité : 30 jours\n• Délai : 7 jours après accord\n• Paiement : 50 % à la commande\n\nUne question ? Je reste disponible ici même 🙂"),
            $t('whatsapp', 'relance_devis', 'Prospection', 'Relance après devis', "Bonjour {{prenom}} 🙂\n\nAvez-vous pu consulter notre proposition ?\n\nNous pouvons :\n🔹 l'adapter à votre budget\n🔹 étaler le paiement\n🔹 démarrer dès la semaine prochaine\n\nRépondez *OK* pour valider ou *APPEL* pour être rappelé."),
            $t('whatsapp', 'rdv', 'Service client', 'Confirmation de rendez-vous', "✅ *Rendez-vous confirmé*\n\n👤 {{prenom}}\n🏢 {{entreprise}}\n📅 Demain\n\nRépondez :\n*1* pour confirmer\n*2* pour déplacer\n\nÀ très vite !"),
            $t('whatsapp', 'commande', 'Service client', 'Suivi de commande', "📦 *Votre commande est en route !*\n\nBonjour {{prenom}}, votre colis {{entreprise}} a été remis au livreur.\n\n🕑 Livraison prévue aujourd'hui\n📞 Le livreur vous appellera avant de passer\n\nMerci pour votre confiance 🙏"),
            $t('whatsapp', 'avis', 'Fidélisation', 'Demande d\'avis avec émojis', "Merci {{prenom}} pour votre achat chez *{{entreprise}}* ! 🙏\n\nComment s'est passée votre expérience ?\n\n😍 Excellente\n🙂 Bonne\n😐 Moyenne\n\nRépondez avec un émoji, cela nous aide énormément !"),
            $t('whatsapp', 'evenement', 'Événement', 'Invitation à un événement', "🎉 *Vous êtes invité(e) !*\n\n{{prenom}}, {{entreprise}} organise une journée portes ouvertes :\n\n📅 Samedi\n🕓 De 10 h à 18 h\n🎁 Cadeaux pour les premiers arrivés\n\nRépondez *OUI* pour réserver votre place."),
            $t('whatsapp', 'parrainage', 'Fidélisation', 'Parrainage', "🤝 *Parrainez vos proches !*\n\n{{prenom}}, pour chaque ami qui commande chez {{entreprise}} :\n\n💰 5 000 F pour vous\n💰 5 000 F pour lui\n\nPartagez simplement ce message avec votre code : *AMI-{{prenom}}*"),
            $t('whatsapp', 'relance_paiement', 'Finance', 'Rappel de paiement aimable', "Bonjour {{prenom}} 🙂\n\nPetit rappel : votre facture *{{entreprise}}* arrive à échéance.\n\n💳 Paiement par Mobile Money accepté\n🧾 Reçu envoyé aussitôt\n\nSi c'est déjà fait, merci et ignorez ce message 🙏"),
            $t('whatsapp', 'fetes', 'Fêtes', 'Vœux et horaires des fêtes', "✨ *Joyeuses fêtes {{prenom}} !* ✨\n\nToute l'équipe {{entreprise}} vous remercie pour cette année.\n\n🕘 Horaires des fêtes :\n• 24 et 31 : 9 h – 15 h\n• 25 et 1er : fermé\n\n🎁 -15 % jusqu'au 5 janvier avec le code *FETES15*"),
        ];
    }

    /** @return array<int, array> tout le catalogue (50 modèles) */
    public static function all(): array
    {
        return array_merge(self::emails(), self::texts());
    }

    /** Modèle acheté : copié dans les modèles de la société (une seule fois), l'acheteur est prévenu. */
    public static function install(int $companyId, string $key, ?int $userId = null): ?Models\Template
    {
        $p = self::find($key);
        if (! $p) {
            return null;
        }
        $t = Models\Template::withoutGlobalScopes()->withTrashed()->where('company_id', $companyId)->where('premium_key', $key)->first();
        if ($t) {
            $t->trashed() && $t->restore();

            return $t;
        }
        $t = new Models\Template;
        $t->forceFill(['company_id' => $companyId, 'premium_key' => $key, 'name' => $p['name'], 'channel' => $p['channel'], 'category' => $p['category'] ?? null,
            'subject' => $p['subject'] ?? null, 'preheader' => $p['preheader'] ?? null, 'blocks' => $p['blocks'] ?? null, 'style' => $p['style'] ?? null, 'text' => $p['text'] ?? null])->save();
        if ($userId) {
            \App\Models\AppNotification::send($companyId, [$userId], 'marketing', 'Modèle premium « '.$p['name'].' » ajouté à vos modèles', 'Ouvrez-le pour le personnaliser.', 'marketing', 'template:'.$t->id);
        }

        return $t;
    }

    public static function find(string $key): ?array
    {
        return collect(self::all())->firstWhere('key', $key);
    }
}
