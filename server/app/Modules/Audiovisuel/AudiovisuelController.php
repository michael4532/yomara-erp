<?php

namespace App\Modules\Audiovisuel;

use App\Http\Controllers\Controller;
use App\Modules\Audiovisuel\Models\Production;
use App\Modules\Audiovisuel\Models\Shoot;
use App\Modules\Audiovisuel\Models\Task;
use App\Modules\Audiovisuel\Models\Version;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Schema;

class AudiovisuelController extends Controller
{
    public function __construct(private AvService $svc) {}

    protected function run(callable $fn)
    {
        try {
            return $fn();
        } catch (\DomainException $e) {
            return response()->json(['message' => $e->getMessage()], 422);
        }
    }

    protected function find(Request $r, int $id): Production
    {
        return $this->svc->visible($r->user())->findOrFail($id);
    }

    protected function manage(Request $r): void
    {
        abort_unless($this->svc->canManage($r->user()), 403, 'Réservé au responsable de la production audiovisuelle.');
    }

    public function meta(Request $r)
    {
        $c = app('tenant');
        $items = $c->hasModule('materiel') && Schema::hasTable('mat_items')
            ? \Illuminate\Support\Facades\DB::table('mat_items')->where('company_id', $c->id)->whereNull('deleted_at')->whereNotIn('status', ['lost', 'retired'])
                ->orderBy('category')->orderBy('name')->get(['id', 'name', 'category', 'status'])
            : [];

        return ['data' => [
            'kinds' => AvService::KINDS, 'statuses' => AvService::STATUSES, 'steps' => AvService::STEPS, 'task_statuses' => AvService::TASK_STATUSES,
            'roles' => AvService::ROLES, 'default_steps' => AvService::DEFAULT_STEPS,
            'users' => $this->svc->names()->map(fn ($n, $id) => ['id' => $id, 'name' => $n])->values(),
            'equipment' => $items, 'can_manage' => $this->svc->canManage($r->user()),
            'programs' => Production::whereNotNull('program')->distinct()->orderBy('program')->pluck('program'),
        ]];
    }

    public function index(Request $r)
    {
        $u = $r->user();
        $q = $this->svc->visible($u)->with('tasks')
            ->when($r->query('status') === 'active', fn ($w) => $w->whereNotIn('status', ['delivered', 'cancelled']))
            ->when($r->query('status') && $r->query('status') !== 'active', fn ($w) => $w->where('status', $r->query('status')))
            ->when($r->query('program'), fn ($w, $p) => $w->where('program', $p))
            ->when($r->query('q'), fn ($w, $s) => $w->where(fn ($x) => $x->where('title', 'like', "%$s%")->orWhere('number', 'like', "%$s%")->orWhere('client_name', 'like', "%$s%")->orWhere('program', 'like', "%$s%")))
            ->orderByRaw("CASE WHEN status IN ('delivered','cancelled') THEN 1 ELSE 0 END")->orderByRaw('due_date IS NULL')->orderBy('due_date')->orderByDesc('id')->limit(300)->get();

        return ['data' => $q->map(fn ($p) => $this->svc->toApi($p, $u))->values(), 'stats' => $this->svc->stats()];
    }

    public function show(Request $r, int $id)
    {
        return ['data' => $this->svc->toApi($this->find($r, $id), $r->user(), true)];
    }

    public function store(Request $r)
    {
        $this->manage($r);
        $v = $r->validate($this->svc->rules());

        return $this->run(fn () => response()->json(['data' => $this->svc->toApi($this->svc->save(null, $v, $r->user()), $r->user(), true)], 201));
    }

    public function update(Request $r, int $id)
    {
        $this->manage($r);
        $p = $this->find($r, $id);
        $v = $r->validate(['title' => 'sometimes|required|string|max:200'] + $this->svc->rules());

        return $this->run(fn () => ['data' => $this->svc->toApi($this->svc->save($p, $v, $r->user()), $r->user(), true)]);
    }

    public function destroy(Request $r, int $id)
    {
        $this->manage($r);
        $this->find($r, $id)->delete();

        return ['ok' => true];
    }

    // Tournages

    public function storeShoot(Request $r, int $id)
    {
        $this->manage($r);
        $p = $this->find($r, $id);

        return $this->run(fn () => response()->json(['data' => $this->svc->shootApi($this->svc->saveShoot($p, null, $r->validate($this->svc->shootRules()), $r->user()))], 201));
    }

    public function updateShoot(Request $r, int $shoot)
    {
        $s = Shoot::findOrFail($shoot);
        $p = $this->find($r, $s->production_id);
        $u = $r->user();
        $rules = $this->svc->shootRules();
        if (! $this->svc->canManage($u)) {
            // L'équipe de tournage note le déroulé et l'emplacement des rushes
            abort_unless(collect($s->crew ?? [])->contains(fn ($m) => (int) ($m['user_id'] ?? 0) === $u->id), 403, 'Vous ne faites pas partie de ce tournage.');
            $rules = array_intersect_key($rules, array_flip(['status', 'rushes', 'notes']));
        } else {
            $rules['date'] = 'sometimes|required|date';
        }

        return $this->run(fn () => ['data' => $this->svc->shootApi($this->svc->saveShoot($p, $s, $r->validate($rules), $u))]);
    }

    public function destroyShoot(Request $r, int $shoot)
    {
        $this->manage($r);
        $s = Shoot::findOrFail($shoot);
        $this->find($r, $s->production_id);
        $s->delete();

        return ['ok' => true];
    }

    // Post-production

    public function storeTask(Request $r, int $id)
    {
        $this->manage($r);
        $p = $this->find($r, $id);
        $v = $r->validate(['step' => 'required|in:'.implode(',', array_keys(AvService::STEPS))] + $this->svc->taskRules());

        return $this->run(fn () => response()->json(['data' => $this->svc->taskApi($this->svc->saveTask($p, null, $v, $r->user()), $this->svc->names(), $r->user())], 201));
    }

    public function updateTask(Request $r, int $task)
    {
        $t = Task::findOrFail($task);
        $p = $this->find($r, $t->production_id);

        return $this->run(fn () => ['data' => $this->svc->taskApi($this->svc->saveTask($p, $t, $r->validate($this->svc->taskRules()), $r->user()), $this->svc->names(), $r->user())]);
    }

    public function destroyTask(Request $r, int $task)
    {
        $this->manage($r);
        $t = Task::findOrFail($task);
        $this->find($r, $t->production_id);
        $t->delete();

        return ['ok' => true];
    }

    /** Mes tâches de post-production (monteurs, infographistes). */
    public function myTasks(Request $r)
    {
        $u = $r->user();
        $tasks = Task::with('production:id,title,number,status,due_date')->where('assignee_id', $u->id)
            ->whereHas('production', fn ($q) => $q->whereNotIn('status', ['delivered', 'cancelled']))
            ->orderByRaw("CASE status WHEN 'doing' THEN 0 WHEN 'todo' THEN 1 WHEN 'review' THEN 2 ELSE 3 END")->orderByRaw('due_date IS NULL')->orderBy('due_date')->limit(200)->get();
        $names = $this->svc->names();

        return ['data' => $tasks->map(fn ($t) => $this->svc->taskApi($t, $names, $u) + ['production' => ['id' => $t->production?->id, 'title' => $t->production?->title, 'number' => $t->production?->number]])->values()];
    }

    // Versions

    public function storeVersion(Request $r, int $id)
    {
        $this->manage($r);
        $p = $this->find($r, $id);
        $v = $r->validate(['url' => 'required|url|max:500', 'label' => 'nullable|string|max:160', 'message' => 'nullable|string|max:3000']);

        return response()->json(['data' => $this->svc->versionApi($this->svc->addVersion($p, $v, $r->user()))], 201);
    }

    public function sendVersion(Request $r, int $version)
    {
        $this->manage($r);
        $v = Version::findOrFail($version);
        $this->find($r, $v->production_id);
        $email = $r->validate(['email' => 'nullable|email|max:160'])['email'] ?? null;

        return $this->run(function () use ($v, $email, $r) {
            [$ok, $err, $link] = $this->svc->send($v, $email, $r->user());

            return ['data' => $this->svc->versionApi($v->fresh()), 'mailed' => $ok && ($email || $v->production->client_email), 'warning' => $err, 'link' => $link];
        });
    }

    public function destroyVersion(Request $r, int $version)
    {
        $this->manage($r);
        $v = Version::findOrFail($version);
        $this->find($r, $v->production_id);
        abort_if($v->status === 'approved', 422, 'Une version validée par le client se garde.');
        $v->delete();

        return ['ok' => true];
    }

    // Planning

    public function planning(Request $r)
    {
        $from = $r->query('from', now()->startOfWeek()->toDateString());
        $to = $r->query('to', now()->addWeeks(4)->toDateString());

        return ['data' => $this->svc->planning($from, $to, $r->user())];
    }

    public function workload(Request $r)
    {
        abort_unless($this->svc->canViewAll($r->user()), 403);

        return ['data' => $this->svc->workload()];
    }
}
