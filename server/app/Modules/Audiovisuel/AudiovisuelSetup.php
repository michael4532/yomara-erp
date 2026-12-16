<?php

namespace App\Modules\Audiovisuel;

use App\Models\Company;
use App\Models\Role;

/** Droits par défaut : la direction pilote, les autres rôles suivent les productions où ils sont affectés. */
class AudiovisuelSetup
{
    public function __invoke(Company $company): void
    {
        foreach (Role::withoutGlobalScopes()->where('company_id', $company->id)->get() as $role) {
            $perms = $role->permissions ?? [];
            $add = match ($role->name) {
                'Direction' => ['audiovisuel.manage', 'audiovisuel.view'],
                'Administrateur', 'Lecture seule', 'Livreur', 'Caissier', 'Serveur', 'Praticien' => [],
                default => ['audiovisuel.use'],
            };
            $add = array_diff($add, $perms);
            if ($add) {
                $role->permissions = array_values(array_merge($perms, $add));
                $role->save();
            }
        }
    }
}
