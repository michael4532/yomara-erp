<?php

// Modèle de document premium (achat définitif) : débloque le modèle dans la bibliothèque des factures, devis et proformas.
return [
    'key' => 'modele_cadre_bordeaux',
    'name' => 'Modèle Cadre Bordeaux',
    'description' => 'Variante bordeaux du modèle Cadre : rouge profond et filets rosés, pour les cabinets, l\'immobilier, l\'événementiel. Achat définitif.',
    'category' => 'Ventes & clients',
    'icon' => 'description',
    'depends' => ['ventes'],
    'sort' => 80,
    'permissions' => [],
    'sync' => [],
];
