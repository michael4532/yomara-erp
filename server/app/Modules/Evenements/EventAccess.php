<?php

namespace App\Modules\Evenements;

use App\Models\User;
use App\Modules\Evenements\Models\Booking;
use App\Modules\Evenements\Models\Event;
use Illuminate\Database\Eloquent\Builder;

/**
 * Qui voit et modifie quoi dans un événement.
 *  - Le responsable (droit « evenements.manage ») et le créateur de l'événement voient tout.
 *  - Événement ouvert à tous (par défaut) : chacun selon ses droits habituels.
 *  - Événement « réservé à l'équipe » : seuls les membres désignés voient les listes qui leur sont confiées
 *    (exposants, sponsors, partenaires, clients), avec ou sans droit de modification et de programme.
 */
class EventAccess
{
    public const LISTS = ['exposant' => 'Exposants', 'sponsor' => 'Sponsors', 'partenaire' => 'Partenaires', 'client' => 'Clients'];

    /** Le responsable, le créateur de l'événement, ou le chef de projet (et ses adjoints) du projet lié. */
    public static function isLead(Event $e, ?User $u): bool
    {
        if (! $u) {
            return false;
        }
        if ($u->hasPermission('evenements.manage') || ($e->created_by && (int) $e->created_by === (int) $u->id)) {
            return true;
        }

        return in_array(\App\Support\ProjectAccess::member($u, $e->ct_project_id ?? null)['role'] ?? null, ['manager', 'co_manager'], true);
    }

    /**
     * Chef de projet sans le droit général « Gérer les événements » : il règle seulement les événements de ses projets
     * (plan, stands, offres, tarifs), et ne crée un événement que rattaché à l'un d'eux.
     */
    public static function assertLeadWrite(?Event $e, ?User $u, ?string $newProjectId = null): void
    {
        if (! $u || $u->hasPermission('evenements.manage') || Models\Booking::$systemWrite) {
            return;
        }
        $lead = fn (?string $pid) => in_array(\App\Support\ProjectAccess::member($u, $pid)['role'] ?? null, ['manager', 'co_manager'], true);
        if ($e && ! self::isLead($e, $u)) {
            throw new \DomainException('Seuls le chef de projet et les responsables des événements modifient « '.$e->name.' ».');
        }
        if ($newProjectId !== null && ! $lead($newProjectId)) {
            throw new \DomainException('Rattachez l\'événement à un projet dont vous êtes le chef de projet.');
        }
        if (! $e && $newProjectId === null) {
            throw new \DomainException('Créez l\'événement dans l\'un de vos projets (champ « Projet »).');
        }
    }

    /** Événement rattaché à un projet : réservé à l'équipe du projet (et aux responsables des événements). */
    public static function restricted(Event $e): bool
    {
        return (bool) $e->restricted || ! empty($e->ct_project_id);
    }

    public static function member(Event $e, ?User $u): ?array
    {
        if (! $u) {
            return null;
        }
        foreach ((array) ($e->team ?? []) as $m) {
            if ((int) ($m['user_id'] ?? 0) === (int) $u->id) {
                return $m + ['lists' => array_keys(self::LISTS), 'edit' => false, 'program' => false];
            }
        }
        // Membre de l'équipe du projet lié : stands → exposants, sponsors → sponsors, partenariats → partenaires
        if ($pm = \App\Support\ProjectAccess::member($u, $e->ct_project_id ?? null)) {
            $r = $pm['rights'];
            if ($pm['role'] === 'viewer') {
                return ['user_id' => $u->id, 'lists' => array_keys(self::LISTS), 'edit' => false, 'program' => false];
            }
            $lists = array_keys(array_filter(['exposant' => $r['stands'], 'sponsor' => $r['sponsors'], 'partenaire' => $r['partners']]));

            return ['user_id' => $u->id, 'lists' => $lists, 'edit' => (bool) $lists, 'program' => false];
        }

        return null;
    }

    /** Listes visibles par l'utilisateur : null = toutes. */
    public static function lists(Event $e, ?User $u): ?array
    {
        if (! self::restricted($e) || self::isLead($e, $u)) {
            return null;
        }

        return self::member($e, $u)['lists'] ?? [];
    }

    public static function canSee(Booking $b, ?User $u, ?Event $e = null): bool
    {
        $e ??= Event::withoutGlobalScopes()->find($b->event_id);
        if (! $e || ! $u) {
            return false;
        }
        if (! $u->hasPermission(Booking::$viewPermission)) {
            return false;
        }
        $lists = self::lists($e, $u);

        return $lists === null || in_array($b->category ?: 'exposant', $lists, true);
    }

    public static function canEdit(Booking $b, ?User $u, ?Event $e = null): bool
    {
        $e ??= Event::withoutGlobalScopes()->find($b->event_id);
        if (! $e || ! $u || ! $u->hasPermission(Booking::$managePermission)) {
            return false;
        }
        if (! self::restricted($e) || self::isLead($e, $u)) {
            return true;
        }
        $m = self::member($e, $u);

        return $m && ! empty($m['edit']) && in_array($b->category ?: 'exposant', $m['lists'], true);
    }

    /** Programme : le créateur, le responsable et les membres désignés. Sans équipe désignée : ceux qui gèrent les événements. */
    public static function canProgram(Event $e, ?User $u): bool
    {
        if (! $u) {
            return false;
        }
        if (self::isLead($e, $u)) {
            return true;
        }
        $m = self::member($e, $u);

        return $m ? ! empty($m['program']) : false;
    }

    /** Filtre de synchronisation des réservations selon les équipes des événements réservés. */
    public static function bookingVisibility(Builder $q, User $u): void
    {
        if ($u->hasPermission('evenements.manage')) {
            return;
        }
        $hidden = [];
        $partial = [];
        $hasProject = \Illuminate\Support\Facades\Schema::hasColumn('ev_events', 'ct_project_id');
        $events = Event::where(fn ($w) => $hasProject ? $w->where('restricted', true)->orWhereNotNull('ct_project_id') : $w->where('restricted', true))
            ->get(array_merge(['id', 'team', 'created_by', 'restricted'], $hasProject ? ['ct_project_id'] : []));
        foreach ($events as $e) {
            if (self::isLead($e, $u)) {
                continue;
            }
            $m = self::member($e, $u);
            if (! $m || ! $m['lists']) {
                $hidden[] = $e->id;
            } elseif (count(array_intersect(array_keys(self::LISTS), $m['lists'])) < count(self::LISTS)) {
                $partial[$e->id] = array_values($m['lists']);
            }
        }
        if ($hidden) {
            $q->whereNotIn('event_id', $hidden);
        }
        if ($partial) {
            $q->where(function ($w) use ($partial) {
                $w->whereNotIn('event_id', array_keys($partial));
                foreach ($partial as $id => $lists) {
                    $w->orWhere(fn ($x) => $x->where('event_id', $id)->whereIn('category', $lists));
                }
            });
        }
    }

    /** Utilisateurs actifs qui voient cette réservation (pour les notifications). */
    public static function audience(Booking $b, ?Event $e = null): array
    {
        $e ??= Event::withoutGlobalScopes()->find($b->event_id);
        if (! $e) {
            return [];
        }

        return User::where('company_id', $b->company_id)->where('is_active', true)->get()
            ->filter(fn ($u) => self::canSee($b, $u, $e))->pluck('id')->all();
    }

    /** Utilisateurs actifs qui voient l'événement et ses listes (au moins une). */
    public static function eventAudience(Event $e): array
    {
        return User::where('company_id', $e->company_id)->where('is_active', true)->get()
            ->filter(fn ($u) => $u->hasPermission(Booking::$viewPermission) && (self::lists($e, $u) === null || self::lists($e, $u)))->pluck('id')->all();
    }
}
