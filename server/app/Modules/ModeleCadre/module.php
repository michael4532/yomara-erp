<?php

// Modèle de document premium (achat définitif) : débloque le modèle dans la bibliothèque des factures, devis et proformas.
return [
    'key' => 'modele_cadre',
    'name' => 'Modèle Cadre',
    'description' => 'Le modèle de facture des entreprises de services : logo et titre en tête, cadre « Émetteur » gris et cadre « Adressé à », tableau quadrillé, total TTC grisé, pied de page légal et bancaire, cachet et signature en bas à droite. Achat définitif.',
    'category' => 'Ventes & clients',
    'icon' => 'description',
    'depends' => ['ventes'],
    'sort' => 80,
    'permissions' => [],
    'sync' => [],
];
