<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\ActivityLog;
use App\Models\User;
use App\Modules\Core\Models\ContactProject;
use App\Modules\Core\Models\ContactProjectMember;
use App\Support\ProjectAccess;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/** Équipe d'un projet : le chef de projet (ou son adjoint, ou l'administrateur) invite ses collaborateurs et règle leurs droits. */
class ContactProjectController extends Controller
{
    public function team(Request $r, string $id)
    {
        $p = ContactProject::findOrFail($id);
        $u = $r->user();
        abort_unless(ProjectAccess::member($u, $p->id) || ProjectAccess::canManage($u, $p->id) || \App\Support\ContactScope::for($u) === null, 403, 'Vous ne faites pas partie de ce projet.');

        return ['data' => ['project_id' => $p->id, 'owner_id' => $p->owner_id, 'can_manage' => ProjectAccess::canManage($u, $p->id),
            'members' => ProjectAccess::team($p->id), 'roles' => ProjectAccess::ROLES, 'presets' => ProjectAccess::PRESETS]];
    }

    public function saveTeam(Request $r, string $id)
    {
        $p = ContactProject::findOrFail($id);
        $u = $r->user();
        abort_unless(ProjectAccess::canManage($u, $p->id), 403, 'Seuls le chef de projet, ses adjoints et l\'administrateur règlent l\'équipe.');
        $d = $r->validate([
            'members' => 'present|array|max:200',
            'members.*.user_id' => 'required|integer',
            'members.*.role' => 'required|in:'.implode(',', array_keys(ProjectAccess::ROLES)),
            'members.*.rights' => 'nullable|array',
        ]);
        $company = app('tenant');
        $valid = User::where('company_id', $company->id)->pluck('id')->map(fn ($x) => (int) $x)->all();
        $isAdmin = \App\Support\ContactScope::for($u) === null;
        $me = ProjectAccess::member($u, $p->id);
        $want = [];
        foreach ($d['members'] as $m) {
            $uid = (int) $m['user_id'];
            if (! in_array($uid, $valid, true)) {
                abort(422, 'Personne inconnue dans votre société.');
            }
            $want[$uid] = ['role' => $m['role'], 'rights' => ProjectAccess::rights($m['role'], $m['rights'] ?? [])];
        }
        // Le chef de projet (créateur) reste chef de projet, sauf décision de l'administrateur
        if ($p->owner_id && ! $isAdmin) {
            $want[(int) $p->owner_id] = ['role' => 'manager', 'rights' => ProjectAccess::PRESETS['manager']];
        }
        // Seuls le chef de projet et l'administrateur nomment ou retirent un chef de projet
        $current = ContactProjectMember::where('project_id', $p->id)->get()->keyBy('user_id');
        if (! $isAdmin && ($me['role'] ?? '') !== 'manager') {
            foreach ($current as $uid => $c) {
                if ($c->role === 'manager' && (($want[$uid]['role'] ?? null) !== 'manager')) {
                    abort(403, 'Seul le chef de projet peut retirer ou changer un chef de projet.');
                }
            }
            foreach ($want as $uid => $w) {
                if ($w['role'] === 'manager' && (($current[$uid]->role ?? null) !== 'manager')) {
                    abort(403, 'Seul le chef de projet peut nommer un autre chef de projet.');
                }
            }
        }
        if (! array_filter($want, fn ($w) => $w['role'] === 'manager')) {
            abort(422, 'Le projet doit garder au moins un chef de projet.');
        }

        DB::transaction(function () use ($p, $want, $current, $u) {
            foreach ($current as $uid => $c) {
                if (! isset($want[$uid])) {
                    $c->forceDelete();
                }
            }
            foreach ($want as $uid => $w) {
                $m = $current[$uid] ?? new ContactProjectMember(['project_id' => $p->id, 'user_id' => $uid]);
                $preset = ProjectAccess::PRESETS[$w['role']];
                $m->role = $w['role'];
                // On garde seulement ce qui diffère du préréglage du rôle
                $m->rights = array_diff_assoc($w['rights'], $preset) ?: null;
                if (! $m->exists) {
                    $m->added_by = $u->id;
                }
                $m->save();
            }
        });
        ProjectAccess::flush();
        // Nouveaux membres : prévenus (application, téléphone, e-mail) avec ce qui reste à vendre
        $added = [];
        foreach ($want as $uid => $w) {
            if (! isset($current[$uid]) && $uid !== (int) $u->id) {
                $added[$uid] = $w['role'];
            }
        }
        if ($added && class_exists(\App\Modules\Evenements\ProjectSales::class) && \Illuminate\Support\Facades\Schema::hasTable('ev_events')) {
            try {
                app(\App\Modules\Evenements\ProjectSales::class)->welcome($p, $added, $u);
            } catch (\Throwable $e) {
                \Illuminate\Support\Facades\Log::warning('Équipe projet : notification impossible', ['error' => $e->getMessage()]);
            }
        } elseif ($added) {
            \App\Models\AppNotification::send(app('tenant')->id, array_keys($added), 'project_team', 'Vous avez rejoint le projet « '.$p->name.' »', null, 'contacts', (string) $p->id);
        }
        // Les appareils revoient ce qui est visible : contacts, ventes et réservations du projet
        $this->resync($p);
        ActivityLog::record('project.team', $p, ['members' => count($want)]);

        return ['data' => ProjectAccess::team($p->id), 'message' => 'Équipe du projet enregistrée.'];
    }

    protected function resync(ContactProject $p): void
    {
        $now = now();
        $rows = [];
        foreach (DB::table('partners')->where('company_id', $p->company_id)->whereJsonContains('project_ids', $p->id)->pluck('id') as $id) {
            $rows[] = ['company_id' => $p->company_id, 'entity' => 'partners', 'record_id' => $id, 'op' => 'upsert', 'created_at' => $now];
        }
        foreach (DB::table('trade_documents')->where('company_id', $p->company_id)->where('ct_project_id', $p->id)->pluck('id') as $id) {
            $rows[] = ['company_id' => $p->company_id, 'entity' => 'sales_documents', 'record_id' => $id, 'op' => 'upsert', 'created_at' => $now];
        }
        if (\Illuminate\Support\Facades\Schema::hasColumn('ev_events', 'ct_project_id')) {
            foreach (DB::table('ev_events')->where('company_id', $p->company_id)->where('ct_project_id', $p->id)->pluck('id') as $eid) {
                $rows[] = ['company_id' => $p->company_id, 'entity' => 'ev_events', 'record_id' => $eid, 'op' => 'upsert', 'created_at' => $now];
                foreach (DB::table('ev_bookings')->where('event_id', $eid)->pluck('id') as $id) {
                    $rows[] = ['company_id' => $p->company_id, 'entity' => 'ev_bookings', 'record_id' => $id, 'op' => 'upsert', 'created_at' => $now];
                }
            }
        }
        foreach (array_chunk($rows, 500) as $chunk) {
            DB::table('sync_changes')->insert($chunk);
        }
    }
}
