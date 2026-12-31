<?php

// Modèle de document premium (achat définitif) : débloque le modèle dans la bibliothèque des factures, devis et proformas.
return [
    'key' => 'modele_cadre_ardoise',
    'name' => 'Modèle Cadre Ardoise',
    'description' => 'Variante ardoise du modèle Cadre : gris anthracite, filets clairs, typographie entièrement sans empattement. Achat définitif.',
    'category' => 'Ventes & clients',
    'icon' => 'description',
    'depends' => ['ventes'],
    'sort' => 80,
    'permissions' => [],
    'sync' => [],
];
