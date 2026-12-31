<?php

// Modèle de document premium (achat définitif) : débloque le modèle dans la bibliothèque des factures, devis et proformas.
return [
    'key' => 'modele_cadre_emeraude',
    'name' => 'Modèle Cadre Émeraude',
    'description' => 'Variante émeraude du modèle Cadre : vert profond et filets verts, pour l\'agriculture, l\'environnement, la pêche. Achat définitif.',
    'category' => 'Ventes & clients',
    'icon' => 'description',
    'depends' => ['ventes'],
    'sort' => 80,
    'permissions' => [],
    'sync' => [],
];
