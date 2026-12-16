<?php

namespace App\Modules\Audiovisuel;

use App\Models\Company;

/** Indicateurs de l'accueil : productions en cours, en retard, tournages de la semaine. */
class Dashboard
{
    public function __invoke(Company $company): array
    {
        $s = app(AvService::class)->stats();

        return [
            ['key' => 'av_active', 'label' => 'Productions en cours', 'value' => $s['active'], 'format' => 'number', 'icon' => 'movie'],
            ['key' => 'av_late', 'label' => 'Productions en retard', 'value' => $s['late'], 'format' => 'number', 'icon' => 'alarm'],
            ['key' => 'av_shoots', 'label' => 'Tournages cette semaine', 'value' => $s['shoots_week'], 'format' => 'number', 'icon' => 'videocam'],
        ];
    }
}
