<?php

namespace App\Modules\SitesConnectes;

use App\Models\Company;
use App\Support\ServiceRoles;

class SitesConnectesSetup
{
    public function __invoke(Company $company): void
    {
        ServiceRoles::apply($company, ['Direction' => ['sites_connectes.view', 'sites_connectes.manage'], 'Marketing & communication' => ['sites_connectes.view', 'sites_connectes.manage'], 'Commercial' => ['sites_connectes.view']]);
    }
}
