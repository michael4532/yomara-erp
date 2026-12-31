<?php

namespace App\Modules\Ventes;

use App\Http\Controllers\Controller;
use App\Models\ActivityLog;
use App\Modules\Ventes\Models\SalesDocument;
use App\Http\Controllers\Api\EntityController;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/**
 * Cachets et signatures : bibliothèque de la société, pose sur un devis / une facture au moment de la validation,
 * historique de chaque pose ; corbeille et duplication des documents de vente ; modèle préféré de chaque personne.
 */
class StampsController extends Controller
{
    public const KINDS = ['stamp' => 'Cachet', 'signature' => 'Signature'];

    protected function card(object $s, bool $image = true): array
    {
        return [
            'id' => (int) $s->id, 'name' => $s->name, 'kind' => $s->kind, 'kind_label' => self::KINDS[$s->kind] ?? $s->kind,
            'signer_name' => $s->signer_name, 'signer_title' => $s->signer_title, 'doc_types' => json_decode((string) $s->doc_types, true),
            'is_default' => (bool) $s->is_default, 'active' => (bool) $s->active, 'user_ids' => json_decode((string) $s->user_ids, true),
            'uses' => (int) ($s->uses ?? 0), 'created_at' => $s->created_at,
        ] + ($image ? ['image' => $s->image] : []);
    }

    protected function query()
    {
        return DB::table('sales_stamps')->where('company_id', app('tenant')->id);
    }

    /** Cachets et signatures disponibles (ceux que la personne peut apposer, ou tous pour qui les gère). */
    public function index(Request $r)
    {
        $u = $r->user();
        $manage = $u->hasPermission('ventes.stamps');
        $uses = DB::table('sales_stamp_uses')->where('company_id', app('tenant')->id)->where('action', 'applied')->selectRaw('stamp_id, count(*) n')->groupBy('stamp_id')->pluck('n', 'stamp_id');
        $rows = $this->query()->orderByDesc('is_default')->orderBy('kind')->orderBy('name')->get()
            ->filter(fn ($s) => $manage || ($s->active && (! $s->user_ids || in_array($u->id, json_decode($s->user_ids, true) ?: [], true))))
            ->map(function ($s) use ($uses) {
                $s->uses = $uses[$s->id] ?? 0;

                return $this->card($s);
            })->values();

        return ['data' => $rows, 'kinds' => self::KINDS, 'can_manage' => $manage, 'can_apply' => $u->hasPermission('ventes.validate')];
    }

    protected function rules(bool $creating): array
    {
        return [
            'name' => ($creating ? 'required' : 'sometimes').'|string|max:120',
            'kind' => ($creating ? 'required' : 'sometimes').'|in:stamp,signature',
            'image' => [$creating ? 'required' : 'sometimes', 'string', 'max:560000', 'regex:#^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$#'],
            'signer_name' => 'nullable|string|max:120', 'signer_title' => 'nullable|string|max:120',
            'doc_types' => 'nullable|array', 'doc_types.*' => 'in:'.implode(',', array_keys(SalesDocument::TYPES)),
            'is_default' => 'sometimes|boolean', 'active' => 'sometimes|boolean',
            'user_ids' => 'nullable|array|max:100', 'user_ids.*' => 'integer',
        ];
    }

    protected function pack(array $d): array
    {
        foreach (['doc_types', 'user_ids'] as $k) {
            if (array_key_exists($k, $d)) {
                $d[$k] = $d[$k] ? json_encode(array_values($d[$k])) : null;
            }
        }

        return $d;
    }

    public function store(Request $r)
    {
        $d = $r->validate($this->rules(true), ['image.regex' => 'Image PNG, JPEG ou WebP attendue.', 'image.max' => 'Image trop lourde (400 Ko au plus).']);
        $cid = app('tenant')->id;
        if (! empty($d['is_default'])) {
            $this->query()->where('kind', $d['kind'])->update(['is_default' => false]);
        }
        $id = DB::table('sales_stamps')->insertGetId($this->pack($d) + ['company_id' => $cid, 'created_by' => $r->user()->id, 'created_at' => now(), 'updated_at' => now()]);
        ActivityLog::record('ventes.stamp.created', null, ['stamp' => $id, 'name' => $d['name']]);

        return response()->json(['data' => $this->card($this->query()->find($id))], 201);
    }

    public function update(Request $r, int $id)
    {
        $s = $this->query()->find($id) ?? abort(404);
        $d = $r->validate($this->rules(false), ['image.regex' => 'Image PNG, JPEG ou WebP attendue.', 'image.max' => 'Image trop lourde (400 Ko au plus).']);
        if (! empty($d['is_default'])) {
            $this->query()->where('kind', $d['kind'] ?? $s->kind)->where('id', '!=', $id)->update(['is_default' => false]);
        }
        $this->query()->where('id', $id)->update($this->pack($d) + ['updated_at' => now()]);

        return ['data' => $this->card($this->query()->find($id))];
    }

    /** Suppression : les documents déjà cachetés gardent leur copie ; l'historique reste. */
    public function destroy(int $id)
    {
        $this->query()->where('id', $id)->delete() ?: abort(404);

        return response()->noContent();
    }

    /**
     * Appose des cachets / signatures sur un document (remplace la sélection précédente). Réservé aux personnes qui
     * valident ; chaque pose et chaque retrait est inscrit à l'historique.
     */
    public function apply(Request $r, string $id)
    {
        $d = $r->validate(['stamp_ids' => 'present|array|max:6', 'stamp_ids.*' => 'integer']);
        $u = $r->user();
        $doc = EntityController::visibleQuery(SalesDocument::class, $u)->whereKey($id)->firstOrFail();
        abort_if($doc->status === 'cancelled', 422, 'Document annulé : impossible de le cacheter.');
        $stamps = $this->query()->whereIn('id', $d['stamp_ids'])->where('active', true)->get();
        abort_if($stamps->count() !== count(array_unique($d['stamp_ids'])), 422, 'Cachet ou signature introuvable ou désactivé.');
        foreach ($stamps as $s) {
            $types = json_decode((string) $s->doc_types, true);
            abort_if($types && ! in_array($doc->type, $types, true), 422, '« '.$s->name.' » n\'est pas prévu pour ce type de document.');
            $users = json_decode((string) $s->user_ids, true);
            abort_if($users && ! in_array($u->id, $users, true), 403, 'Vous n\'êtes pas autorisé à apposer « '.$s->name.' ».');
        }
        $before = collect($doc->stamps ?? [])->pluck('stamp_id')->map(fn ($x) => (int) $x)->all();
        $now = now();
        $doc->stamps = $stamps->map(fn ($s) => [
            'stamp_id' => (int) $s->id, 'name' => $s->name, 'kind' => $s->kind, 'image_sha' => $this->snapshot($s), 'signer_name' => $s->signer_name, 'signer_title' => $s->signer_title,
            'applied_by' => $u->id, 'applied_by_name' => $u->name, 'applied_at' => $now->toIso8601String(),
        ])->values()->all() ?: null;
        SalesDocument::$systemWrite = true;
        try {
            $doc->save();
        } finally {
            SalesDocument::$systemWrite = false;
        }
        $after = $stamps->pluck('id')->map(fn ($x) => (int) $x)->all();
        $log = fn ($sid, $action) => DB::table('sales_stamp_uses')->insert(['company_id' => $doc->company_id, 'stamp_id' => $sid, 'document_id' => $doc->id, 'document_ref' => $doc->reference,
            'action' => $action, 'user_id' => $u->id, 'user_name' => $u->name, 'ip' => $r->ip(), 'created_at' => $now]);
        foreach (array_diff($after, $before) as $sid) {
            $log($sid, 'applied');
        }
        foreach (array_diff($before, $after) as $sid) {
            $log($sid, 'removed');
        }

        return ['data' => $doc->fresh()->toSyncArray()];
    }

    /** Image du cachet au moment de la pose, conservée une fois par empreinte (le cachet peut changer ensuite). */
    protected function snapshot(object $s): string
    {
        $sha = sha1($s->image);
        DB::table('sales_stamp_images')->insertOrIgnore(['sha' => $sha, 'company_id' => app('tenant')->id, 'image' => $s->image, 'created_at' => now()]);

        return $sha;
    }

    /** Images figées demandées par l'appli pour le PDF (mises en cache sur l'appareil). */
    public function images(Request $r)
    {
        $shas = array_slice(array_filter((array) $r->query('sha', []), fn ($x) => is_string($x) && preg_match('/^[a-f0-9]{40}$/', $x)), 0, 20);

        return ['data' => DB::table('sales_stamp_images')->where('company_id', app('tenant')->id)->whereIn('sha', $shas)->pluck('image', 'sha')];
    }

    /** Historique des poses (tout, d'un cachet, ou d'un document). */
    public function history(Request $r)
    {
        $q = DB::table('sales_stamp_uses as u')->leftJoin('sales_stamps as s', 's.id', '=', 'u.stamp_id')->where('u.company_id', app('tenant')->id)
            ->when($r->query('stamp_id'), fn ($w, $v) => $w->where('u.stamp_id', $v))
            ->when($r->query('document_id'), fn ($w, $v) => $w->where('u.document_id', $v))
            ->orderByDesc('u.id')->limit(300)
            ->get(['u.id', 'u.stamp_id', 's.name as stamp_name', 's.kind', 'u.document_id', 'u.document_ref', 'u.action', 'u.user_name', 'u.created_at']);

        return ['data' => $q];
    }

    // ---------------------------------------------------------------- corbeille et duplication

    /** Devis, proformas et factures supprimés (restaurables par qui peut supprimer). */
    public function trash(Request $r)
    {
        $rows = EntityController::visibleQuery(SalesDocument::class, $r->user(), true)->onlyTrashed()->latest('deleted_at')->limit(300)->get(['id', 'type', 'reference', 'partner_name', 'partner_id', 'total', 'currency', 'status', 'date', 'deleted_at']);

        return ['data' => $rows->map(fn ($d) => $d->only(['id', 'type', 'reference', 'partner_name', 'partner_id', 'total', 'currency', 'status', 'date', 'deleted_at'])
            + ['type_label' => SalesDocument::TYPES[$d->type][0] ?? $d->type])->values()];
    }

    public function restore(Request $r, string $id)
    {
        $d = EntityController::visibleQuery(SalesDocument::class, $r->user(), true)->onlyTrashed()->whereKey($id)->firstOrFail();
        $d->restore();
        ActivityLog::record('ventes.document.restored', $d, ['reference' => $d->reference]);

        return ['data' => $d->fresh()->toSyncArray()];
    }

    /**
     * Copie d'un devis / proforma / facture (validé ou non) en nouveau brouillon, éventuellement pour un autre client.
     * Lignes, conditions et modèle repris ; numéro, statut, paiements, cachets et signatures remis à zéro.
     */
    public function duplicate(Request $r, string $id)
    {
        $v = $r->validate(['partner_id' => ['nullable', 'uuid', \App\Support\TenantRef::of('partners')], 'type' => 'nullable|in:quote,proforma,order,invoice']);
        $u = $r->user();
        $src = EntityController::visibleQuery(SalesDocument::class, $u)->with('lines')->whereKey($id)->firstOrFail();
        $type = $v['type'] ?? $src->type;
        abort_if(! $u->hasPermission('ventes.manage') && ! in_array($type, ['quote', 'proforma'], true), 403, 'Votre rôle permet seulement de créer des devis et proformas.');
        $keep = array_intersect_key($src->toArray(), array_flip(['direction', 'currency', 'notes', 'terms', 'template', 'discount_global', 'discount_type', 'payment_term_id', 'ct_project_id', 'project_id', 'validity_days', 'subject', 'analytic']));
        $data = $keep + ['type' => $type, 'status' => 'draft', 'date' => now()->toDateString(), 'partner_id' => $v['partner_id'] ?? $src->partner_id,
            'lines' => $src->lines->map(fn ($l) => array_diff_key($l->toArray(), array_flip(['id', 'document_id', 'company_id', 'created_at', 'updated_at', 'deleted_at', 'version'])))->values()->all()];
        if (empty($v['partner_id']) || $v['partner_id'] === $src->partner_id) {
            $data['partner_name'] = $src->partner_name;
        }
        $res = app(\App\Services\EntityWriter::class)->upsert(SalesDocument::class, (string) \Illuminate\Support\Str::uuid(), $data);
        abort_unless($res['status'] === \App\Services\EntityWriter::APPLIED, 422, $res['message'] ?: 'Copie impossible.');

        return response()->json(['data' => $res['record']->toSyncArray()], 201);
    }

    /** Modèle préféré de la personne pour un type de document (prioritaire sur celui de la société). */
    public function myTemplate(Request $r)
    {
        $v = $r->validate(['key' => 'required|string|max:60', 'template' => 'nullable|string|max:60']);
        $c = app('tenant');
        $s = $c->settings ?? [];
        $all = $s['doc_template_user_defaults'] ?? [];
        $mine = $all[(string) $r->user()->id] ?? [];
        if ($v['template']) {
            $mine[$v['key']] = $v['template'];
        } else {
            unset($mine[$v['key']]);
        }
        $all[(string) $r->user()->id] = $mine;
        $s['doc_template_user_defaults'] = $all;
        $c->forceFill(['settings' => $s])->save();

        return ['data' => $mine];
    }
}
