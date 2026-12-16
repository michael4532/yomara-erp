<?php

namespace App\Modules\Audiovisuel;

use App\Models\AppNotification;
use App\Models\Company;
use App\Models\Sequence;
use App\Models\User;
use App\Modules\Audiovisuel\Models\Production;
use App\Modules\Audiovisuel\Models\Shoot;
use App\Modules\Audiovisuel\Models\Task;
use App\Modules\Audiovisuel\Models\Version;
use App\Messaging\Message;
use App\Messaging\MessagingService;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/** Productions audiovisuelles : du brief à la livraison, tournages, post-production et validation du client. */
class AvService
{
    public const KINDS = [
        'reportage' => 'Reportage', 'emission' => 'Émission / épisode', 'spot' => 'Spot publicitaire', 'event' => 'Captation d\'événement',
        'interview' => 'Interview', 'institutional' => 'Film institutionnel', 'clip' => 'Clip', 'social' => 'Vidéo réseaux sociaux',
        'motion' => 'Motion design / animation', 'photo' => 'Reportage photo', 'other' => 'Autre',
    ];

    public const STATUSES = [
        'brief' => 'Brief', 'preparation' => 'Préparation', 'shooting' => 'Tournage', 'post' => 'Post-production',
        'review' => 'Validation client', 'delivered' => 'Livré', 'cancelled' => 'Annulé',
    ];

    public const STEPS = [
        'derush' => 'Dérushage', 'edit' => 'Montage', 'grade' => 'Étalonnage', 'sound' => 'Son / mixage',
        'motion2d' => 'Infographie 2D', 'motion3d' => 'Infographie 3D', 'subtitles' => 'Sous-titres', 'export' => 'Export et livraison', 'other' => 'Autre',
    ];

    public const TASK_STATUSES = ['todo' => 'À faire', 'doing' => 'En cours', 'review' => 'À vérifier', 'done' => 'Terminé'];

    public const ROLES = ['Réalisateur', 'Chef opérateur', 'Cadreur', 'Éclairagiste', 'Électricien', 'Preneur de son', 'Journaliste', 'Présentateur', 'Photographe', 'Drone', 'Assistant', 'Chauffeur'];

    /** Chaîne de post-production proposée par défaut. */
    public const DEFAULT_STEPS = ['derush', 'edit', 'grade', 'sound', 'motion2d', 'export'];

    public function __construct(private MessagingService $messaging) {}

    public function canManage(User $u): bool
    {
        return $u->hasPermission('audiovisuel.manage');
    }

    public function canViewAll(User $u): bool
    {
        return $u->hasPermission('audiovisuel.manage') || $u->hasPermission('audiovisuel.view');
    }

    /** Productions visibles : toutes pour la direction ; pour l'équipe, celles où l'on est responsable, au tournage ou en post-production. */
    public function visible(User $u)
    {
        $q = Production::query();
        if ($this->canViewAll($u)) {
            return $q;
        }
        $shoots = Shoot::get(['production_id', 'crew'])->filter(fn ($s) => collect($s->crew ?? [])->contains(fn ($c) => (int) ($c['user_id'] ?? 0) === $u->id))->pluck('production_id');
        $tasks = Task::where('assignee_id', $u->id)->pluck('production_id');

        return $q->where(fn ($w) => $w->where('manager_id', $u->id)->orWhere('created_by', $u->id)->orWhereIn('id', $shoots->merge($tasks)->unique()->values()));
    }

    public function names(): Collection
    {
        return User::where('company_id', app('tenant')->id)->pluck('name', 'id');
    }

    public function toApi(Production $p, User $u, bool $full = false): array
    {
        $names = $this->names();
        $tasks = $p->relationLoaded('tasks') ? $p->tasks : $p->tasks()->get();
        $done = $tasks->where('status', 'done')->count();
        $next = $p->shoots()->where('status', 'planned')->whereDate('date', '>=', now()->toDateString())->orderBy('date')->first();
        $last = $p->versions()->orderByDesc('number')->first();
        $out = [
            'id' => $p->id, 'number' => $p->number, 'title' => $p->title, 'kind' => $p->kind, 'kind_label' => self::KINDS[$p->kind] ?? $p->kind,
            'program' => $p->program, 'partner_id' => $p->partner_id, 'client_name' => $p->client_name, 'client_email' => $p->client_email,
            'status' => $p->status, 'status_label' => self::STATUSES[$p->status] ?? $p->status, 'priority' => $p->priority,
            'due_date' => $p->due_date?->toDateString(), 'late' => $p->due_date && $p->due_date->isPast() && ! in_array($p->status, ['delivered', 'cancelled'], true),
            'manager_id' => $p->manager_id, 'manager_name' => $names[$p->manager_id] ?? null, 'budget' => $p->budget, 'duration' => $p->duration,
            'deliverables' => $p->deliverables ?? [], 'rushes_location' => $p->rushes_location, 'brief' => $p->brief,
            'delivered_at' => $p->delivered_at?->toIso8601String(), 'created_at' => $p->created_at?->toIso8601String(),
            'tasks_total' => $tasks->count(), 'tasks_done' => $done, 'progress' => $tasks->count() ? (int) round($done * 100 / $tasks->count()) : 0,
            'next_shoot' => $next ? ['date' => $next->date->toDateString(), 'start' => $next->start, 'location' => $next->location] : null,
            'last_version' => $last ? ['number' => $last->number, 'status' => $last->status] : null,
            'can' => ['manage' => $this->canManage($u)],
        ];
        if ($full) {
            $out['shoots'] = $p->shoots()->get()->map(fn ($s) => $this->shootApi($s))->values();
            $out['tasks'] = $tasks->map(fn ($t) => $this->taskApi($t, $names, $u))->values();
            $out['versions'] = $p->versions()->get()->map(fn ($v) => $this->versionApi($v))->values();
        }

        return $out;
    }

    public function shootApi(Shoot $s, bool $withProduction = false): array
    {
        return [
            'id' => $s->id, 'production_id' => $s->production_id, 'date' => $s->date->toDateString(), 'start' => $s->start, 'end' => $s->end,
            'call_time' => $s->call_time, 'location' => $s->location, 'crew' => $s->crew ?? [], 'equipment' => $s->equipment ?? [],
            'shot_list' => $s->shot_list, 'contact' => $s->contact, 'status' => $s->status, 'rushes' => $s->rushes, 'notes' => $s->notes,
            'conflicts' => $this->conflicts($s),
            'production' => $withProduction ? ['id' => $s->production?->id, 'title' => $s->production?->title, 'number' => $s->production?->number] : null,
        ];
    }

    public function taskApi(Task $t, Collection $names, User $u): array
    {
        return [
            'id' => $t->id, 'production_id' => $t->production_id, 'step' => $t->step, 'step_label' => self::STEPS[$t->step] ?? $t->step,
            'title' => $t->title, 'assignee_id' => $t->assignee_id, 'assignee_name' => $names[$t->assignee_id] ?? null,
            'status' => $t->status, 'due_date' => $t->due_date?->toDateString(), 'hours' => $t->hours, 'notes' => $t->notes,
            'late' => $t->due_date && $t->due_date->isPast() && $t->status !== 'done', 'done_at' => $t->done_at?->toIso8601String(),
            'can_update' => $this->canManage($u) || $t->assignee_id === $u->id,
        ];
    }

    public function versionApi(Version $v): array
    {
        return [
            'id' => $v->id, 'number' => $v->number, 'label' => $v->label, 'url' => $v->url, 'message' => $v->message, 'status' => $v->status,
            'sent_to' => $v->sent_to, 'sent_at' => $v->sent_at?->toIso8601String(), 'decided_by' => $v->decided_by, 'decided_at' => $v->decided_at?->toIso8601String(),
            'client_comment' => $v->client_comment, 'review_url' => url('/video/'.$v->token),
        ];
    }

    // ---------------------------------------------------------------- Productions

    public function rules(): array
    {
        return [
            'title' => 'required|string|max:200', 'kind' => 'nullable|in:'.implode(',', array_keys(self::KINDS)), 'program' => 'nullable|string|max:120',
            'partner_id' => 'nullable|string|max:40', 'client_name' => 'nullable|string|max:160', 'client_email' => 'nullable|email|max:160',
            'brief' => 'nullable|string|max:20000', 'status' => 'nullable|in:'.implode(',', array_keys(self::STATUSES)), 'priority' => 'nullable|integer|min:0|max:3',
            'due_date' => 'nullable|date', 'manager_id' => 'nullable|integer', 'budget' => 'nullable|numeric|min:0', 'duration' => 'nullable|string|max:40',
            'deliverables' => 'nullable|array|max:20', 'deliverables.*.label' => 'required|string|max:120', 'deliverables.*.format' => 'nullable|string|max:60',
            'rushes_location' => 'nullable|string|max:255', 'steps' => 'nullable|array', 'steps.*' => 'in:'.implode(',', array_keys(self::STEPS)),
        ];
    }

    public function save(?Production $p, array $v, User $u): Production
    {
        $c = app('tenant');
        if (! empty($v['manager_id']) && ! User::where('company_id', $c->id)->whereKey($v['manager_id'])->exists()) {
            throw new \DomainException('Responsable inconnu.');
        }
        if (! empty($v['partner_id']) && Schema::hasTable('partners')) {
            $partner = DB::table('partners')->where('company_id', $c->id)->where('id', $v['partner_id'])->first(['name', 'email']);
            $v['client_name'] ??= $partner?->name;
            $v['client_email'] ??= $partner?->email;
        }
        $steps = $v['steps'] ?? null;
        unset($v['steps']);
        $creating = ! $p;
        $p ??= new Production(['created_by' => $u->id, 'status' => 'brief', 'kind' => 'reportage']);
        $before = $p->manager_id;
        $p->fill(array_filter($v, fn ($x, $k) => array_key_exists($k, $v), ARRAY_FILTER_USE_BOTH));
        $p->kind ??= 'reportage';
        $p->manager_id ??= $u->id;
        if ($creating) {
            $p->number = Sequence::next($c->id, 'av_production', 'PROD');
        }
        if ($p->isDirty('status') && $p->status === 'delivered') {
            $p->delivered_at = now();
        }
        $p->save();
        if ($creating) {
            foreach (array_values($steps ?? self::DEFAULT_STEPS) as $i => $step) {
                Task::create(['production_id' => $p->id, 'step' => $step, 'sort' => ($i + 1) * 10, 'status' => 'todo']);
            }
        }
        if ($p->manager_id && $p->manager_id !== $u->id && $p->manager_id !== $before) {
            AppNotification::send($c->id, [$p->manager_id], 'audiovisuel', 'Production confiée : '.$p->title, $p->number.' · '.(self::KINDS[$p->kind] ?? ''), 'audiovisuel', 'av:'.$p->id, $u->id);
        }

        return $p->fresh();
    }

    // ---------------------------------------------------------------- Tournages

    public function shootRules(): array
    {
        return [
            'date' => 'required|date', 'start' => 'nullable|date_format:H:i', 'end' => 'nullable|date_format:H:i', 'call_time' => 'nullable|date_format:H:i',
            'location' => 'nullable|string|max:200', 'crew' => 'nullable|array|max:40', 'crew.*.user_id' => 'nullable|integer', 'crew.*.name' => 'nullable|string|max:120',
            'crew.*.role' => 'nullable|string|max:60', 'equipment' => 'nullable|array|max:80', 'equipment.*.item_id' => 'nullable|string|max:40',
            'equipment.*.name' => 'required|string|max:160', 'shot_list' => 'nullable|string|max:20000', 'contact' => 'nullable|string|max:160',
            'status' => 'nullable|in:planned,done,cancelled', 'rushes' => 'nullable|string|max:255', 'notes' => 'nullable|string|max:5000',
        ];
    }

    public function saveShoot(Production $p, ?Shoot $s, array $v, User $u): Shoot
    {
        $c = app('tenant');
        $names = $this->names();
        if (isset($v['crew'])) {
            $v['crew'] = collect($v['crew'])->map(function ($m) use ($names) {
                $id = isset($m['user_id']) ? (int) $m['user_id'] : null;
                if ($id && ! $names->has($id)) {
                    throw new \DomainException('Membre de l\'équipe inconnu.');
                }

                return ['user_id' => $id, 'name' => $id ? $names[$id] : trim((string) ($m['name'] ?? '')), 'role' => $m['role'] ?? null];
            })->filter(fn ($m) => $m['user_id'] || $m['name'] !== '')->values()->all();
        }
        $before = collect($s?->crew ?? [])->pluck('user_id')->filter()->all();
        $s ??= new Shoot(['production_id' => $p->id, 'status' => 'planned']);
        $s->fill($v);
        $s->save();
        if ($s->wasRecentlyCreated && in_array($p->status, ['brief', 'preparation'], true)) {
            $p->update(['status' => 'preparation']);
        }
        if ($s->status === 'done' && in_array($p->status, ['brief', 'preparation', 'shooting'], true)
            && ! $p->shoots()->where('status', 'planned')->exists()) {
            $p->update(['status' => 'post']);
        }
        $new = array_diff(collect($s->crew ?? [])->pluck('user_id')->filter()->all(), $before);
        if ($new && $s->status === 'planned') {
            AppNotification::send($c->id, $new, 'audiovisuel', 'Tournage le '.$s->date->format('d/m/Y').' : '.$p->title,
                trim(($s->call_time ? 'RDV '.$s->call_time.' · ' : '').($s->location ?? '')), 'audiovisuel', 'av:'.$p->id, $u->id);
        }

        return $s->fresh();
    }

    /** Membres ou matériel déjà pris par un autre tournage le même jour. */
    public function conflicts(Shoot $s): array
    {
        if ($s->status === 'cancelled') {
            return [];
        }
        $others = Shoot::with('production:id,title')->whereDate('date', $s->date)->where('id', '!=', $s->id ?? 0)->where('status', '!=', 'cancelled')->get();
        $out = [];
        $crew = collect($s->crew ?? [])->pluck('user_id')->filter()->all();
        $items = collect($s->equipment ?? [])->map(fn ($e) => $e['item_id'] ?? null ?: mb_strtolower(trim($e['name'] ?? '')))->filter()->all();
        foreach ($others as $o) {
            if (! $this->overlap($s, $o)) {
                continue;
            }
            foreach ($o->crew ?? [] as $m) {
                if (! empty($m['user_id']) && in_array((int) $m['user_id'], $crew, true)) {
                    $out[] = $m['name'].' est aussi au tournage « '.($o->production?->title ?? '?').' »'.($o->start ? ' à '.$o->start : '');
                }
            }
            foreach ($o->equipment ?? [] as $e) {
                $k = $e['item_id'] ?? null ?: mb_strtolower(trim($e['name'] ?? ''));
                if ($k && in_array($k, $items, true)) {
                    $out[] = $e['name'].' est aussi réservé pour « '.($o->production?->title ?? '?').' »';
                }
            }
        }

        return array_values(array_unique($out));
    }

    protected function overlap(Shoot $a, Shoot $b): bool
    {
        if (! $a->start || ! $b->start) {
            return true;
        }
        $ae = $a->end ?: '23:59';
        $be = $b->end ?: '23:59';

        return $a->start < $be && $b->start < $ae;
    }

    // ---------------------------------------------------------------- Post-production

    public function taskRules(): array
    {
        return [
            'step' => 'sometimes|in:'.implode(',', array_keys(self::STEPS)), 'title' => 'nullable|string|max:160', 'assignee_id' => 'nullable|integer',
            'status' => 'nullable|in:'.implode(',', array_keys(self::TASK_STATUSES)), 'due_date' => 'nullable|date', 'hours' => 'nullable|numeric|min:0|max:2000',
            'notes' => 'nullable|string|max:5000', 'sort' => 'nullable|integer|min:0|max:9999',
        ];
    }

    public function saveTask(Production $p, ?Task $t, array $v, User $u): Task
    {
        $c = app('tenant');
        $manage = $this->canManage($u);
        if ($t && ! $manage) {
            if ($t->assignee_id !== $u->id) {
                throw new \DomainException('Seul le responsable de la production ou la personne chargée de la tâche peut la modifier.');
            }
            $v = array_intersect_key($v, array_flip(['status', 'hours', 'notes']));
        }
        if (! empty($v['assignee_id']) && ! User::where('company_id', $c->id)->whereKey($v['assignee_id'])->exists()) {
            throw new \DomainException('Personne inconnue.');
        }
        $before = $t?->assignee_id;
        $t ??= new Task(['production_id' => $p->id, 'status' => 'todo', 'sort' => ((int) $p->tasks()->max('sort')) + 10]);
        $t->fill($v);
        $t->step ??= 'other';
        if ($t->isDirty('status')) {
            $t->done_at = $t->status === 'done' ? now() : null;
        }
        $t->save();
        if ($t->assignee_id && $t->assignee_id !== $before && $t->assignee_id !== $u->id) {
            AppNotification::send($c->id, [$t->assignee_id], 'audiovisuel', (self::STEPS[$t->step] ?? 'Tâche').' : '.$p->title,
                $t->due_date ? 'À rendre le '.$t->due_date->format('d/m/Y') : null, 'audiovisuel', 'av:'.$p->id, $u->id);
        }
        if ($t->wasChanged('status') && $t->status === 'review' && $p->manager_id && $p->manager_id !== $u->id) {
            AppNotification::send($c->id, [$p->manager_id], 'audiovisuel', 'À vérifier : '.(self::STEPS[$t->step] ?? '').' — '.$p->title, $u->name, 'audiovisuel', 'av:'.$p->id, $u->id);
        }
        if (in_array($t->status, ['doing', 'review', 'done'], true) && in_array($p->status, ['brief', 'preparation', 'shooting'], true)) {
            $p->update(['status' => 'post']);
        }

        return $t->fresh();
    }

    // ---------------------------------------------------------------- Versions et validation du client

    public function addVersion(Production $p, array $v, User $u): Version
    {
        return Version::create([
            'production_id' => $p->id, 'number' => ((int) $p->versions()->max('number')) + 1, 'label' => $v['label'] ?? null,
            'url' => $v['url'], 'message' => $v['message'] ?? null, 'token' => Str::random(48), 'status' => 'draft', 'created_by' => $u->id,
        ]);
    }

    /** Envoie le lien de visionnage au client (e-mail) ; la production passe en validation. */
    public function send(Version $v, ?string $email, User $u): array
    {
        $c = app('tenant');
        $p = $v->production;
        $email = $email ?: $p->client_email;
        if ($v->status === 'approved') {
            throw new \DomainException('Cette version est déjà validée par le client.');
        }
        $v->forceFill(['status' => 'sent', 'sent_at' => now(), 'sent_to' => $email, 'decided_by' => null, 'decided_at' => null, 'client_comment' => null])->save();
        $p->update(['status' => 'review']);
        $link = url('/video/'.$v->token);
        if (! $email) {
            return [true, null, $link];
        }
        $e = fn ($s) => htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
        $subject = $p->title.' — version '.$v->number.' à valider';
        $html = '<div style="font-family:Arial,sans-serif;font-size:14px;color:#1d2433;line-height:1.5"><p>Bonjour'.($p->client_name ? ' '.$e($p->client_name) : '').',</p>'
            .'<p>La version '.$v->number.($v->label ? ' ('.$e($v->label).')' : '').' de « '.$e($p->title).' » est prête.</p>'
            .($v->message ? '<p style="white-space:pre-line">'.$e($v->message).'</p>' : '')
            .'<p><a href="'.$e($link).'" style="display:inline-block;background:#1F6FEB;color:#fff;padding:11px 20px;border-radius:8px;text-decoration:none;font-weight:bold">Voir la vidéo et donner mon avis</a></p>'
            .'<p style="color:#667085">Vous pourrez la valider ou demander des modifications en un clic.</p><p>'.$e($u->name).'<br>'.$e($c->name).'</p></div>';
        $text = "La version {$v->number} de « {$p->title} » est prête : $link";
        try {
            $r = $this->messaging->send($c, 'email', new Message($email, $subject, $html, $text, [], $p->client_name, [], $u->email ?: null), 'audiovisuel', $u->id);
            if ($r->ok) {
                return [true, null, $link];
            }
            throw new \RuntimeException($r->error ?: 'Envoi refusé.');
        } catch (\Throwable $ex) {
            try {
                \Illuminate\Support\Facades\Mail::html($html, function ($m) use ($email, $subject, $u) {
                    $m->to($email)->subject($subject);
                    if ($u->email) {
                        $m->replyTo($u->email, $u->name);
                    }
                });

                return [true, null, $link];
            } catch (\Throwable $ex2) {
                return [false, 'E-mail non envoyé ('.Str::limit($ex2->getMessage(), 120, '').'). Copiez le lien et envoyez-le par WhatsApp.', $link];
            }
        }
    }

    /** Réponse du client depuis la page de visionnage. */
    public function decide(Version $v, bool $approve, string $name, ?string $comment): void
    {
        if ($v->status !== 'sent') {
            throw new \DomainException('Cette version a déjà reçu une réponse.');
        }
        if (! $approve && trim((string) $comment) === '') {
            throw new \DomainException('Décrivez les modifications souhaitées.');
        }
        $p = $v->production;
        $v->forceFill(['status' => $approve ? 'approved' : 'changes', 'decided_by' => $name, 'decided_at' => now(), 'client_comment' => $comment])->save();
        $p->update(['status' => $approve ? 'review' : 'post']);
        $to = collect([$p->manager_id, $v->created_by])->merge($p->tasks()->where('step', 'edit')->pluck('assignee_id'))->filter()->unique()->values();
        AppNotification::send($p->company_id, $to, 'audiovisuel',
            ($approve ? 'Version validée par le client : ' : 'Modifications demandées : ').$p->title,
            'V'.$v->number.' · '.$name.($comment ? ' : '.Str::limit($comment, 140) : ''), 'audiovisuel', 'av:'.$p->id);
    }

    // ---------------------------------------------------------------- Planning et charge

    public function planning(string $from, string $to, User $u): array
    {
        $visible = $this->visible($u)->pluck('id');
        $shoots = Shoot::with('production:id,title,number')->whereIn('production_id', $visible)->whereBetween('date', [$from, $to])->orderBy('date')->orderBy('start')->get();
        $names = $this->names();
        $tasks = Task::with('production:id,title,number')->whereIn('production_id', $visible)->whereNotNull('due_date')->whereBetween('due_date', [$from, $to])->where('status', '!=', 'done')->orderBy('due_date')->get();

        return [
            'shoots' => $shoots->map(fn ($s) => $this->shootApi($s, true))->values(),
            'tasks' => $tasks->map(fn ($t) => $this->taskApi($t, $names, $u) + ['production' => ['id' => $t->production?->id, 'title' => $t->production?->title]])->values(),
        ];
    }

    /** Charge de l'équipe : tâches ouvertes, heures prévues, retards et tournages des 14 prochains jours. */
    public function workload(): array
    {
        $names = $this->names();
        $open = Task::whereHas('production', fn ($q) => $q->whereNotIn('status', ['delivered', 'cancelled']))->where('status', '!=', 'done')->whereNotNull('assignee_id')->get();
        $shoots = Shoot::where('status', 'planned')->whereBetween('date', [now()->toDateString(), now()->addDays(14)->toDateString()])->get();
        $rows = [];
        foreach ($open->groupBy('assignee_id') as $id => $ts) {
            $rows[$id] = ['user_id' => (int) $id, 'name' => $names[$id] ?? '?', 'tasks' => $ts->count(), 'doing' => $ts->where('status', 'doing')->count(),
                'late' => $ts->filter(fn ($t) => $t->due_date && $t->due_date->isPast())->count(), 'hours' => round((float) $ts->sum('hours'), 1), 'shoots' => 0,
                'steps' => $ts->groupBy('step')->map->count()];
        }
        foreach ($shoots as $s) {
            foreach ($s->crew ?? [] as $m) {
                if ($id = (int) ($m['user_id'] ?? 0)) {
                    $rows[$id] ??= ['user_id' => $id, 'name' => $names[$id] ?? '?', 'tasks' => 0, 'doing' => 0, 'late' => 0, 'hours' => 0, 'shoots' => 0, 'steps' => []];
                    $rows[$id]['shoots']++;
                }
            }
        }

        return array_values(collect($rows)->sortByDesc(fn ($r) => $r['tasks'] + $r['shoots'])->all());
    }

    public function stats(): array
    {
        $all = Production::get(['id', 'status', 'due_date', 'delivered_at']);
        $active = $all->whereNotIn('status', ['delivered', 'cancelled']);

        return [
            'active' => $active->count(),
            'late' => $active->filter(fn ($p) => $p->due_date && $p->due_date->isPast())->count(),
            'review' => $active->where('status', 'review')->count(),
            'delivered_month' => $all->filter(fn ($p) => $p->delivered_at && $p->delivered_at->isSameMonth(now()))->count(),
            'shoots_week' => Shoot::where('status', 'planned')->whereBetween('date', [now()->toDateString(), now()->addDays(7)->toDateString()])->count(),
            'by_status' => collect(self::STATUSES)->map(fn ($l, $k) => $all->where('status', $k)->count()),
        ];
    }

    public function company(): Company
    {
        return app('tenant');
    }
}
