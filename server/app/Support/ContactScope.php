<?php

namespace App\Support;

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Qui voit quels contacts (projets / événements : SELAB Livestock Show, Parlons Élevage…).
 * Par défaut tout le monde voit tout : rien ne change tant qu'on ne restreint personne.
 *  - all      : tous les contacts, sauf ceux des projets exclus pour la personne ;
 *  - projects : les contacts de ses projets (chef de projet, commercial), plus ceux dont on est le commercial ;
 *  - own      : seulement ceux dont on est le commercial.
 * En plus, un contact précis peut être masqué à des personnes nommées (fiche du contact).
 * Les administrateurs voient toujours tout ; on voit toujours ses propres contacts (dont on est le commercial).
 */
class ContactScope
{
    public const SCOPES = ['all' => 'Tous les contacts', 'projects' => 'Les contacts de ses projets (et les siens)', 'own' => 'Uniquement ses contacts'];

    /** null = aucune restriction ; sinon ['own' => id, 'all' => bool, 'projects' => [...], 'exclude' => [...]] */
    public static function for($user): ?array
    {
        if (! $user || $user->is_super_admin || Delegation::full($user)) {
            return null;
        }
        $scope = $user->contact_scope ?: 'all';

        return [
            'own' => (int) $user->id,
            'all' => $scope === 'all',
            'projects' => $scope === 'projects' ? array_values(array_filter((array) $user->contact_project_ids)) : [],
            'exclude' => $scope === 'all' ? array_values(array_filter((array) ($user->contact_excluded_project_ids ?? []))) : [],
        ];
    }

    /** Projets que la personne peut voir et attribuer : null = tous. */
    public static function projectsFor($user): ?array
    {
        $s = self::for($user);
        if (! $s || ($s['all'] && ! $s['exclude'])) {
            return null;
        }
        if ($s['all']) {
            return DB::table('ct_projects')->where('company_id', $user->company_id)->whereNull('deleted_at')->whereNotIn('id', $s['exclude'])->pluck('id')->all();
        }

        return $s['projects'];
    }

    /** Réponse de connexion pour l'application (null = voit tout). */
    public static function client($user): ?array
    {
        $s = self::for($user);
        if (! $s || ($s['all'] && ! $s['exclude'])) {
            return null;
        }

        return ['scope' => $s['all'] ? 'all' : ($s['projects'] ? 'projects' : 'own'), 'projects' => self::projectsFor($user) ?? []];
    }

    protected static function hasHidden(): bool
    {
        static $has = null;

        return $has ??= Schema::hasColumn('partners', 'hidden_user_ids');
    }

    public static function apply($q, $user, string $table = 'partners'): void
    {
        if (! $s = self::for($user)) {
            return;
        }
        // Contact masqué nommément à cette personne
        if (self::hasHidden()) {
            $q->where(fn ($w) => $w->whereNull("$table.hidden_user_ids")->orWhereJsonDoesntContain("$table.hidden_user_ids", $s['own']));
        }
        if ($s['all']) {
            if ($s['exclude']) {
                $q->where(function ($w) use ($s, $table) {
                    $w->where("$table.salesperson_id", $s['own'])->orWhere(function ($w2) use ($s, $table) {
                        foreach ($s['exclude'] as $p) {
                            $w2->where(fn ($w3) => $w3->whereNull("$table.project_ids")->orWhereJsonDoesntContain("$table.project_ids", $p));
                        }
                    });
                });
            }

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
        if (in_array($s['own'], array_map('intval', (array) ($partner->hidden_user_ids ?? [])), true)) {
            return false;
        }
        if ((int) $partner->salesperson_id === $s['own']) {
            return true;
        }
        $pids = (array) $partner->project_ids;
        if ($s['all']) {
            return array_intersect($pids, $s['exclude']) === [];
        }

        return array_intersect($pids, $s['projects']) !== [];
    }

    /** Range un contact dans un projet (exposant, sponsor d'un événement…) et prévient les appareils. */
    public static function attachToProject(?string $partnerId, ?string $projectId): void
    {
        if (! $partnerId || ! $projectId || ! Schema::hasColumn('partners', 'project_ids')) {
            return;
        }
        $p = DB::table('partners')->where('id', $partnerId)->first(['id', 'company_id', 'project_ids']);
        $ids = $p ? (array) json_decode((string) $p->project_ids, true) : [];
        if (! $p || in_array($projectId, $ids, true)) {
            return;
        }
        $ids[] = $projectId;
        DB::table('partners')->where('id', $partnerId)->update(['project_ids' => json_encode(array_values($ids)), 'updated_at' => now()]);
        DB::table('sync_changes')->insert(['company_id' => $p->company_id, 'entity' => 'partners', 'record_id' => $partnerId, 'op' => 'upsert', 'created_at' => now()]);
    }
}
