<?php

namespace App\Modules\SitesConnectes;

use App\Http\Controllers\Controller;
use App\Modules\SitesConnectes\Models\ConnectedSite;
use App\Modules\SitesConnectes\Models\SiteForm;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Illuminate\Support\Str;

class SitesConnectesController extends Controller
{
    public function __construct(private SiteTracker $tracker) {}

    protected function present(ConnectedSite $s, bool $secrets): array
    {
        $base = rtrim(url('/'), '/');

        return $s->toArray() + [
            'snippet' => '<script async src="'.$base.'/sc.js" data-key="'.$s->public_key.'"></script>',
            'api_url' => $base.'/api/sc/v1', 'public_key' => $s->public_key,
            'secret' => $secrets ? $s->secret : null,
            'views_7d' => (int) \DB::table('sc_hits')->where('site_id', $s->id)->where('day', '>=', now()->subDays(6)->toDateString())->count(),
            'forms_new' => SiteForm::where('site_id', $s->id)->where('status', 'new')->count(),
            'connected' => $s->last_hit_at !== null,
        ];
    }

    public function index(Request $r)
    {
        $secrets = $r->user()->hasPermission('sites_connectes.manage');

        return ['data' => ConnectedSite::orderBy('name')->get()->map(fn ($s) => $this->present($s, $secrets))->values()];
    }

    public function store(Request $r)
    {
        $v = $r->validate(['name' => 'required|string|max:160', 'domain' => 'required|string|max:190', 'capture_forms' => 'boolean', 'forms_to_crm' => 'boolean']);
        $domain = SiteTracker::normalizeDomain($v['domain']);
        if (! preg_match('/^([a-z0-9-]+\.)+[a-z]{2,}$/', $domain) && $domain !== 'localhost') {
            return response()->json(['message' => 'Adresse du site invalide (ex. : www.monsite.com).'], 422);
        }
        if (ConnectedSite::where('domain', $domain)->exists()) {
            return response()->json(['message' => 'Ce site est déjà connecté.'], 422);
        }
        $s = new ConnectedSite(['name' => $v['name'], 'domain' => $domain, 'capture_forms' => $v['capture_forms'] ?? true, 'forms_to_crm' => $v['forms_to_crm'] ?? true]);
        $s->public_key = 'ys_'.Str::lower(Str::random(28));
        $s->secret = Str::random(48);
        $s->save();

        return response()->json(['data' => $this->present($s->fresh(), true)], 201);
    }

    public function update(Request $r, int $id)
    {
        $s = ConnectedSite::findOrFail($id);
        $v = $r->validate(['name' => 'sometimes|string|max:160', 'domain' => 'sometimes|string|max:190', 'active' => 'boolean', 'capture_forms' => 'boolean', 'forms_to_crm' => 'boolean']);
        if (isset($v['domain'])) {
            $v['domain'] = SiteTracker::normalizeDomain($v['domain']);
        }
        $s->fill($v)->save();

        return ['data' => $this->present($s, true)];
    }

    public function rotate(int $id)
    {
        $s = ConnectedSite::findOrFail($id);
        $s->forceFill(['secret' => Str::random(48)])->save();

        return ['data' => $this->present($s, true)];
    }

    public function destroy(int $id)
    {
        $s = ConnectedSite::findOrFail($id);
        \DB::table('sc_hits')->where('site_id', $s->id)->delete();
        SiteForm::where('site_id', $s->id)->delete();
        $s->delete();

        return response()->noContent();
    }

    public function stats(Request $r)
    {
        $v = $r->validate(['site_id' => 'nullable|integer', 'from' => 'nullable|date', 'to' => 'nullable|date']);
        $to = isset($v['to']) ? Carbon::parse($v['to'])->toDateString() : now()->toDateString();
        $from = isset($v['from']) ? Carbon::parse($v['from'])->toDateString() : Carbon::parse($to)->subDays(29)->toDateString();
        if (Carbon::parse($from)->diffInDays(Carbon::parse($to)) > 400) {
            $from = Carbon::parse($to)->subDays(400)->toDateString();
        }
        $s = isset($v['site_id']) ? ConnectedSite::findOrFail($v['site_id']) : null;

        return ['data' => $this->tracker->stats($s, $from, $to) + ['from' => $from, 'to' => $to]];
    }

    public function forms(Request $r)
    {
        $v = $r->validate(['site_id' => 'nullable|integer', 'status' => 'nullable|in:new,handled,spam', 'q' => 'nullable|string|max:100']);
        $q = SiteForm::query()->orderByDesc('id')
            ->when($v['site_id'] ?? null, fn ($q, $id) => $q->where('site_id', $id))
            ->when($v['status'] ?? null, fn ($q, $st) => $q->where('status', $st))
            ->when($v['q'] ?? null, fn ($q, $t) => $q->where(fn ($w) => $w->where('name', 'like', "%$t%")->orWhere('email', 'like', "%$t%")->orWhere('phone', 'like', "%$t%")->orWhere('message', 'like', "%$t%")));
        $sites = ConnectedSite::pluck('name', 'id');

        return ['data' => $q->limit(500)->get()->map(fn ($f) => $f->toArray() + ['site' => $sites[$f->site_id] ?? null])->values()];
    }

    public function updateForm(Request $r, int $id)
    {
        $f = SiteForm::findOrFail($id);
        $v = $r->validate(['status' => 'required|in:new,handled,spam']);
        $f->forceFill(['status' => $v['status'], 'handled_by' => $v['status'] === 'new' ? null : $r->user()->id, 'handled_at' => $v['status'] === 'new' ? null : now()])->save();

        return ['data' => $f];
    }

    /** Routage des formulaires d'un site : étape de départ, commercial, segment Marketing par nom de formulaire. */
    public function routing(int $id)
    {
        $s = ConnectedSite::findOrFail($id);
        $known = SiteForm::where('site_id', $s->id)->whereNotNull('form')->where('form', '!=', '')->distinct()->pluck('form')->all();
        $names = array_values(array_unique(array_merge(array_keys((array) $s->routing), $known, $s->routing ? [] : array_keys(FormRouter::DEFAULT_SEGMENTS))));
        $crm = app('tenant')->hasModule('crm');
        $pipes = $crm ? \App\Modules\Crm\Models\Pipeline::orderBy('sequence')->pluck('name', 'id') : collect();
        $stages = $crm ? \App\Modules\Crm\Models\Stage::orderBy('sequence')->get(['id', 'name', 'kind', 'pipeline_id'])
            ->sortBy(fn ($x) => array_search($x->pipeline_id, $pipes->keys()->all(), true))->map(fn ($x) => ['id' => $x->id, 'kind' => $x->kind,
                'name' => $pipes->count() > 1 ? ($pipes[$x->pipeline_id] ?? '?').' › '.$x->name : $x->name])->values() : [];
        $users = \App\Models\User::where('is_active', true)->orderBy('name')->get(['id', 'name'])->filter(fn ($u) => $u->hasPermission('crm.view|crm.manage'))->map(fn ($u) => ['id' => $u->id, 'name' => $u->name])->values();
        $default = $crm ? \App\Modules\Crm\Models\Stage::defaultOpenId() : null;

        return ['data' => [
            'forms' => array_map(fn ($n) => ['form' => $n] + FormRouter::route($s, $n), $names),
            'stages' => $stages, 'users' => $users, 'default_stage_id' => $default,
            'segments' => array_values(array_unique(array_values(FormRouter::DEFAULT_SEGMENTS))),
        ]];
    }

    public function saveRouting(Request $r, int $id)
    {
        $s = ConnectedSite::findOrFail($id);
        $v = $r->validate(['forms' => 'present|array|max:100', 'forms.*.form' => 'required|string|max:120', 'forms.*.stage_id' => 'nullable|uuid',
            'forms.*.owner_id' => 'nullable|integer', 'forms.*.segment' => 'nullable|string|max:120']);
        $out = [];
        foreach ($v['forms'] as $f) {
            if (! empty($f['stage_id']) && ! \App\Modules\Crm\Models\Stage::where('id', $f['stage_id'])->exists()) {
                return response()->json(['message' => 'Étape inconnue pour « '.$f['form'].' ».'], 422);
            }
            if (! empty($f['owner_id']) && ! \App\Models\User::where('id', $f['owner_id'])->exists()) {
                return response()->json(['message' => 'Commercial inconnu pour « '.$f['form'].' ».'], 422);
            }
            $out[trim($f['form'])] = ['stage_id' => $f['stage_id'] ?? null, 'owner_id' => $f['owner_id'] ?? null, 'segment' => isset($f['segment']) ? (trim($f['segment']) ?: '') : ''];
        }
        $s->forceFill(['routing' => $out])->save();

        return $this->routing($id);
    }

    /** Journal des appels de l'API serveur (formulaires) : date, formulaire, statut, erreur. */
    public function calls(Request $r)
    {
        $v = $r->validate(['site_id' => 'nullable|integer', 'errors' => 'nullable|boolean']);
        $sites = ConnectedSite::pluck('name', 'id');
        $rows = \DB::table('sc_api_calls')->where('company_id', app('tenant')->id)
            ->when($v['site_id'] ?? null, fn ($q, $id) => $q->where('site_id', $id))
            ->when($v['errors'] ?? false, fn ($q) => $q->where(fn ($w) => $w->where('status', '>=', 400)->where('result', '!=', 'test')->orWhereNotNull('error')->where('result', '!=', 'test')))
            ->orderByDesc('id')->limit(500)->get();

        return ['data' => $rows->map(fn ($x) => (array) $x + ['site' => $sites[$x->site_id] ?? null])->values()];
    }
}
