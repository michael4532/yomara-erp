<?php

return [
    'key' => 'audiovisuel',
    'name' => 'Production audiovisuelle',
    'description' => 'L\'espace du service technique et audiovisuel : productions (reportage, émission, spot, captation, clip…) du brief à la livraison, tournages planifiés avec équipe, matériel et liste des plans (double réservation signalée), rushes, post-production par étapes (dérushage, montage, étalonnage, son, infographie 2D et 3D, sous-titres, export) attribuées aux monteurs et infographistes, versions envoyées au client qui valide ou demande des modifications en ligne, charge de l\'équipe et échéances.',
    'category' => 'Marketing & communication',
    'icon' => 'movie',
    'depends' => ['core'],
    'sort' => 46,
    'setup' => \App\Modules\Audiovisuel\AudiovisuelSetup::class,
    'setup_version' => 1,
    'dashboard' => \App\Modules\Audiovisuel\Dashboard::class,
    'permissions' => [
        'audiovisuel.use' => 'Voir les productions et mettre à jour ses tournages et tâches de post-production',
        'audiovisuel.view' => 'Consulter toutes les productions',
        'audiovisuel.manage' => 'Créer les productions, planifier les tournages, attribuer les tâches, envoyer les versions au client',
    ],
    'sync' => [],
];
