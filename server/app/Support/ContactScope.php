<?php

namespace App\Support;

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Qui voit quels contacts.
 * Un contact appartient soit à la base standard (aucun projet), soit à un ou plusieurs projets (salons, événements…).
 * Accès général de la personne (Équipe › Contacts visibles) :
 *  - all      : tous les contacts, sauf ceux des projets exclus pour elle ;
 *  - standard : la base standard, plus ses projets, plus ses propres contacts ;
 *  - own      : ses propres contacts, plus ses projets.
 * « Ses projets » : ceux dont elle est membre (chef de projet, adjoint, commercial, observateur), selon ses droits
 * dans chacun (tous les contacts du projet, ou seulement les siens).
 * Un contact précis peut aussi être masqué à des personnes nommées. Les administrateurs voient tout ;
 * chacun voit toujours les contacts dont il est le commercial.
 */
class ContactScope
{
    public const SCOPES = ['all' => 'Tous les contacts', 'standard' => 'La base standard et ses projets', 'own' => 'Ses contacts et ses projets'];

    /** null = aucune restriction ; sinon ['own', 'all', 'standard', 'projects' (tous leurs contacts), 'exclude'] */
    public static function for($user): ?array
    {
        if (! $user || $user->is_super_admin || Delegation::full($user)) {
            return null;
        }
        $scope = $user->contact_scope ?: 'all';
        $member = ProjectAccess::projectsWith($user, 'contacts', 'all');
        // Ancien réglage « ses projets » (avant les équipes de projet)
        if ($scope === 'projects') {
            $member = array_values(array_unique([...$member, ...array_filter((array) $user->contact_project_ids)]));
            $scope = 'own';
        }

        return [
            'own' => (int) $user->id,
            'all' => $scope === 'all',
            'standard' => $scope === 'standard',
            'projects' => $member,
            // Membre d'un projet exclu : son appartenance l'emporte
            'exclude' => $scope === 'all' ? array_values(array_diff(array_filter((array) ($user->contact_excluded_project_ids ?? [])), array_keys(ProjectAccess::memberships($user)))) : [],
        ];
    }

    /** Projets dans lesquels la personne peut ranger un contact ou une vente (projets en cours) : null = tous. */
    public static function projectsFor($user): ?array
    {
        $s = self::for($user);
        if (! $s) {
            return null;
        }
        $member = [];
        foreach (ProjectAccess::memberships($user) as $pid => $m) {
            if ($m['active'] && $m['rights']['edit']) {
                $member[] = $pid;
            }
        }
        if ($s['all']) {
            $others = DB::table('ct_projects')->where('company_id', $user->company_id)->whereNull('deleted_at')->where('active', true)->whereNotIn('id', $s['exclude'])->pluck('id')->all();

            return array_values(array_unique([...$others, ...$member]));
        }

        return $member;
    }

    /** Réponse de connexion pour l'application. */
    public static function client($user): ?array
    {
        $s = self::for($user);
        $members = [];
        foreach (ProjectAccess::memberships($user) as $pid => $m) {
            $members[$pid] = ['role' => $m['role'], 'rights' => $m['rights']];
        }
        if (! $s) {
            return $members ? ['scope' => 'admin', 'projects' => null, 'members' => $members] : null;
        }

        return ['scope' => $s['all'] ? 'all' : ($s['standard'] ? 'standard' : 'own'), 'projects' => self::projectsFor($user) ?? [], 'members' => $members, 'exclude' => $s['exclude']];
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
            if ($s['standard']) {
                $w->orWhereNull("$table.project_ids")->orWhereJsonLength("$table.project_ids", 0);
            }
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
        $pids = array_values(array_filter((array) $partner->project_ids));
        if ($s['all']) {
            return array_intersect($pids, $s['exclude']) === [];
        }
        if ($s['standard'] && ! $pids) {
            return true;
        }

        return array_intersect($pids, $s['projects']) !== [];
    }

    /** Peut modifier ce contact : il le voit, et n'est pas simple observateur de tous ses projets. */
    public static function canEdit($user, $partner): bool
    {
        if (! self::allows($user, $partner)) {
            return false;
        }
        $s = self::for($user);
        if (! $s || $s['all'] || (int) $partner->salesperson_id === $s['own']) {
            return true;
        }
        $pids = array_values(array_filter((array) $partner->project_ids));
        if (! $pids) {
            return $s['standard'];
        }
        foreach ($pids as $p) {
            if (ProjectAccess::member($user, $p)['rights']['edit'] ?? false) {
                return true;
            }
        }

        return false;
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
