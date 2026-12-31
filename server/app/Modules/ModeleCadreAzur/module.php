<?php

// Modèle de document premium (achat définitif) : débloque le modèle dans la bibliothèque des factures, devis et proformas.
return [
    'key' => 'modele_cadre_azur',
    'name' => 'Modèle Cadre Azur',
    'description' => 'Variante bleu azur du modèle Cadre : cadre émetteur et total teintés de bleu, filets bleu acier. Achat définitif.',
    'category' => 'Ventes & clients',
    'icon' => 'description',
    'depends' => ['ventes'],
    'sort' => 80,
    'permissions' => [],
    'sync' => [],
];
