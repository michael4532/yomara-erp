<?php

return [
    'key' => 'sites_connectes',
    'name' => 'Sites connectés & statistiques',
    'description' => 'Reliez à l\'ERP n\'importe quel site (WordPress, Wix, Shopify, site sur mesure…) avec une ligne de code ou par API : visites et visiteurs, pages les plus vues, provenance, appareils, et formulaires du site récupérés automatiquement (contact, devis, inscription), versés dans le CRM et le Marketing, équipe prévenue.',
    'category' => 'Marketing & communication',
    'icon' => 'travel_explore',
    'depends' => ['core'],
    'sort' => 50,
    'setup' => \App\Modules\SitesConnectes\SitesConnectesSetup::class,
    'setup_version' => 1,
    'permissions' => [
        'sites_connectes.view' => 'Consulter les statistiques des sites connectés et les formulaires reçus',
        'sites_connectes.manage' => 'Connecter des sites, voir leurs clés et traiter les formulaires',
    ],
    'sync' => [],
];
