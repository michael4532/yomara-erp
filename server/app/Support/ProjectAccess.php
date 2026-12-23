<?php

namespace App\Support;

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Équipes de projet (projets de contacts, salons, événements).
 *  - Le créateur du projet en est le chef de projet : il a tous les droits sur son projet.
 *  - Il invite des collaborateurs et choisit leur rôle : chef de projet adjoint, commercial projet, observateur,
 *    puis ajuste ce que chacun peut faire (contacts, stands, sponsors, partenaires, mailing, chiffre d'affaires).
 *  - Être membre d'un projet donne les accès nécessaires pour y travailler (contacts, événement lié, ventes),
 *    limités à ce projet.
 */
class ProjectAccess
{
    public const ROLES = [
        'manager' => 'Chef de projet',
        'co_manager' => 'Chef de projet adjoint',
        'sales' => 'Commercial projet',
        'viewer' => 'Observateur',
    ];

    /**
     * Droits dans le projet :
     *  contacts : all (tous les contacts du projet) · own (ceux qu'il a enregistrés)
     *  edit     : créer et modifier les contacts du projet
     *  stands / sponsors / partners : voir les offres et vendre (stands, packs sponsors, partenariats) de l'événement lié
     *  mailing  : campagnes (e-mail, SMS, WhatsApp) vers les contacts du projet
     *  revenue  : all (chiffre d'affaires de tout le projet) · own (ses ventes) · none
     *  team     : inviter des collaborateurs et régler leurs droits
     */
    public const PRESETS = [
        'manager' => ['contacts' => 'all', 'edit' => true, 'stands' => true, 'sponsors' => true, 'partners' => true, 'mailing' => true, 'revenue' => 'all', 'team' => true],
        'co_manager' => ['contacts' => 'all', 'edit' => true, 'stands' => true, 'sponsors' => true, 'partners' => true, 'mailing' => true, 'revenue' => 'all', 'team' => true],
        'sales' => ['contacts' => 'own', 'edit' => true, 'stands' => true, 'sponsors' => true, 'partners' => false, 'mailing' => false, 'revenue' => 'own', 'team' => false],
        'viewer' => ['contacts' => 'all', 'edit' => false, 'stands' => false, 'sponsors' => false, 'partners' => false, 'mailing' => false, 'revenue' => 'all', 'team' => false],
    ];

    /** Cache limité à la requête en cours (les équipes changent d'une requête à l'autre). */
    protected static function cacheGet(string $key): ?array
    {
        return request()->attributes->get('project_access')[$key] ?? null;
    }

    protected static function cachePut(string $key, array $v): array
    {
        $all = request()->attributes->get('project_access', []);
        $all[$key] = $v;
        request()->attributes->set('project_access', $all);

        return $v;
    }

    public static function flush(): void
    {
        request()->attributes->remove('project_access');
    }

    public static function enabled(): bool
    {
        static $on = null;

        return $on ??= Schema::hasTable('ct_project_members');
    }

    /** Droits complets d'un membre (préréglage du rôle + ajustements). */
    public static function rights(string $role, ?array $custom = null): array
    {
        $base = self::PRESETS[$role] ?? self::PRESETS['viewer'];
        if (in_array($role, ['manager', 'co_manager'], true)) {
            return $base; // chef et adjoint : tout, sans exception
        }
        $out = $base;
        foreach ((array) $custom as $k => $v) {
            if (! array_key_exists($k, $base) || $k === 'team') {
                continue;
            }
            $out[$k] = in_array($k, ['contacts', 'revenue'], true)
                ? (in_array($v, $k === 'contacts' ? ['all', 'own'] : ['all', 'own', 'none'], true) ? $v : $base[$k])
                : (bool) $v;
        }

        return $out;
    }

    /**
     * Projets dont la personne est membre : [project_id => ['role', 'rights', 'active']].
     * Les projets terminés restent consultables (historique) mais n'acceptent plus de nouveaux contacts ni ventes.
     */
    public static function memberships($user): array
    {
        if (! $user || ! self::enabled()) {
            return [];
        }
        $key = $user->company_id.':'.$user->id;
        if (($hit = self::cacheGet($key)) !== null) {
            return $hit;
        }
        $out = [];
        $rows = DB::table('ct_project_members as m')->join('ct_projects as p', 'p.id', '=', 'm.project_id')
            ->where('m.user_id', $user->id)->where('m.company_id', $user->company_id)->whereNull('m.deleted_at')->whereNull('p.deleted_at')
            ->get(['m.project_id', 'm.role', 'm.rights', 'p.active']);
        foreach ($rows as $r) {
            $out[$r->project_id] = ['role' => $r->role, 'rights' => self::rights($r->role, json_decode((string) $r->rights, true) ?: []), 'active' => (bool) $r->active];
        }

        return self::cachePut($key, $out);
    }

    public static function member($user, ?string $projectId): ?array
    {
        return $projectId ? (self::memberships($user)[$projectId] ?? null) : null;
    }

    /** Peut régler le projet et son équipe : chef, adjoint, ou administrateur. */
    public static function canManage($user, ?string $projectId): bool
    {
        if (! $user) {
            return false;
        }
        if ($user->is_super_admin || Delegation::full($user)) {
            return true;
        }

        return (bool) (self::member($user, $projectId)['rights']['team'] ?? false);
    }

    /** Projets (ids) où la personne a ce droit. */
    public static function projectsWith($user, string $right, $value = true, bool $activeOnly = false): array
    {
        $ids = [];
        foreach (self::memberships($user) as $pid => $m) {
            if ($activeOnly && ! $m['active']) {
                continue;
            }
            if ($m['rights'][$right] === $value) {
                $ids[] = $pid;
            }
        }

        return $ids;
    }

    /**
     * Droits ouverts par l'appartenance à un projet, pour que le membre puisse y travailler sans réglage
     * supplémentaire de son rôle (l'accès reste limité au projet : contacts, événement lié, ventes).
     */
    public static function grants($user): array
    {
        $g = [];
        foreach (self::memberships($user) as $m) {
            $r = $m['rights'];
            $g[] = 'core.contacts.view';
            if ($r['edit']) {
                $g[] = 'core.contacts.manage';
            }
            if ($r['revenue'] !== 'none') {
                $g[] = 'ventes.view';
            }
            if ($r['stands'] || $r['sponsors'] || $r['partners'] || $m['role'] === 'viewer') {
                $g[] = 'evenements.view';
            }
            if ($r['stands'] || $r['sponsors'] || $r['partners']) {
                $g[] = 'evenements.sell';
            }
            if (in_array($m['role'], ['manager', 'co_manager'], true)) {
                $g[] = 'evenements.lead';
                $g[] = 'evenements.view';
                $g[] = 'evenements.sell';
            }
            if ($r['mailing']) {
                $g[] = 'marketing.view';
                $g[] = 'marketing.manage';
            }
        }

        return array_values(array_unique($g));
    }

    /** Membres d'un projet, pour l'écran d'équipe. */
    public static function team(string $projectId): array
    {
        return DB::table('ct_project_members as m')->leftJoin('users as u', 'u.id', '=', 'm.user_id')
            ->where('m.project_id', $projectId)->whereNull('m.deleted_at')->orderByRaw("CASE m.role WHEN 'manager' THEN 0 WHEN 'co_manager' THEN 1 WHEN 'sales' THEN 2 ELSE 3 END")
            ->get(['m.user_id', 'm.role', 'm.rights', 'u.name', 'u.email'])
            ->map(fn ($r) => ['user_id' => (int) $r->user_id, 'name' => $r->name, 'email' => $r->email, 'role' => $r->role,
                'rights' => self::rights($r->role, json_decode((string) $r->rights, true) ?: [])])->all();
    }
}
