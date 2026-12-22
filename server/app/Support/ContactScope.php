<?php

namespace App\Support;


/**
 * Qui voit quels contacts. Par défaut tout le monde voit tout (rien ne change tant qu'on ne restreint personne).
 *  - all      : tous les contacts ;
 *  - projects : les contacts de ses projets, plus ceux dont on est le commercial ;
 *  - own      : seulement ceux dont on est le commercial.
 * Les administrateurs voient toujours tout.
 */
class ContactScope
{
    public const SCOPES = ['all' => 'Tous les contacts', 'projects' => 'Les contacts de ses projets (et les siens)', 'own' => 'Uniquement ses contacts'];

    /** null = aucune restriction ; sinon ['own' => id, 'projects' => [...]] */
    public static function for($user): ?array
    {
        if (! $user || $user->is_super_admin || Delegation::full($user)) {
            return null;
        }
        $scope = $user->contact_scope ?: 'all';
        if ($scope === 'all') {
            return null;
        }

        return ['own' => (int) $user->id, 'projects' => $scope === 'projects' ? array_values(array_filter((array) $user->contact_project_ids)) : []];
    }

    public static function apply($q, $user, string $table = 'partners'): void
    {
        if (! $s = self::for($user)) {
            return;
        }
        $q->where(function ($w) use ($s, $table) {
            $w->where("$table.salesperson_id", $s['own']);
            foreach ($s['projects'] as $p) {
                $w->orWhereJsonContains("$table.project_ids", $p);
            }
        });
    }

    public static function allows($user, $partner): bool
    {
        if (! $s = self::for($user)) {
            return true;
        }

        return (int) $partner->salesperson_id === $s['own'] || array_intersect((array) $partner->project_ids, $s['projects']) !== [];
    }
}
