<?php

namespace App\Modules\Core\Models;

use App\Models\Concerns\Syncable;
use Illuminate\Database\Eloquent\Model;

class Partner extends Model
{
    use \App\Models\Concerns\HasCustomFields, Syncable;

    public static string $syncEntity = 'partners';

    public static array $searchable = ['name', 'email', 'phone', 'code'];

    protected $fillable = [
        'type', 'is_company', 'name', 'code', 'email', 'phone', 'address', 'city',
        'country', 'tax_id', 'credit_limit', 'notes', 'active', 'currency', 'dunning_paused',
        'price_list_id', 'payment_term_id', 'supplier_payment_term_id',
        'prospect_status', 'prospect_level', 'source', 'salesperson_id', 'website', 'contacts', 'project_ids', 'hidden_user_ids',
    ];

    /** Statut de prospection (comme Dolibarr) : suivi des prospects jusqu'à leur première facture. */
    public const PROSPECT_STATUSES = ['never' => 'Jamais contacté', 'to_contact' => 'À contacter', 'in_progress' => 'Contact en cours', 'contacted' => 'Contacté', 'do_not_contact' => 'Ne pas contacter'];

    /** Potentiel du prospect. */
    public const PROSPECT_LEVELS = ['none' => 'Aucun', 'low' => 'Faible', 'medium' => 'Moyen', 'high' => 'Élevé'];

    protected static function booted(): void
    {
        static::creating(function (self $p) {
            if (trim((string) $p->code) === '') {
                $p->code = self::nextCode($p->company_id, $p->type ?: 'customer');
            }
            if ($p->type === 'prospect' && ! $p->prospect_status) {
                $p->prospect_status = 'never';
            }
        });
    }

    /** Code automatique à la création, comme Dolibarr : C2611-0001 (client ou prospect), F2611-0001 (fournisseur). */
    public static function nextCode(?int $companyId, string $type): string
    {
        $prefix = ($type === 'supplier' ? 'F' : 'C').now()->format('ym').'-';
        $last = static::withoutGlobalScopes()->withTrashed()->where('company_id', $companyId)->where('code', 'like', $prefix.'%')
            ->pluck('code')->map(fn ($c) => (int) substr((string) $c, strlen($prefix)))->max() ?? 0;

        return $prefix.str_pad((string) ($last + 1), 4, '0', STR_PAD_LEFT);
    }

    /** Une action commerciale faite (appel, rendez-vous…) fait passer un prospect pas encore contacté à « Contact en cours ». */
    public static function markContacted(?string $partnerId): void
    {
        if (! $partnerId) {
            return;
        }
        $p = static::find($partnerId);
        if ($p && $p->type === 'prospect' && in_array($p->prospect_status, [null, 'never', 'to_contact'], true)) {
            $p->prospect_status = 'in_progress';
            $p->save();
        }
    }

    protected function casts(): array
    {
        return ['is_company' => 'boolean', 'active' => 'boolean', 'credit_limit' => 'float', 'version' => 'integer', 'dunning_paused' => 'boolean',
            'salesperson_id' => 'integer', 'contacts' => 'array', 'project_ids' => 'array', 'hidden_user_ids' => 'array'];
    }

    public static function syncRules(): array
    {
        return [
            'type' => 'sometimes|in:prospect,customer,supplier,both',
            'is_company' => 'sometimes|boolean',
            'name' => 'required|string|max:255',
            'code' => 'nullable|string|max:50',
            'email' => 'nullable|email|max:255',
            'phone' => 'nullable|string|max:50',
            'address' => 'nullable|string|max:255',
            'city' => 'nullable|string|max:100',
            'country' => 'nullable|string|size:2',
            'tax_id' => 'nullable|string|max:100',
            'credit_limit' => 'nullable|numeric|min:0',
            'notes' => 'nullable|string',
            'active' => 'sometimes|boolean',
            'currency' => ['nullable', 'string', 'size:3', 'regex:/^[A-Z]{3}$/'],
            'dunning_paused' => 'sometimes|boolean',
            'prospect_status' => 'nullable|in:'.implode(',', array_keys(self::PROSPECT_STATUSES)),
            'prospect_level' => 'nullable|in:'.implode(',', array_keys(self::PROSPECT_LEVELS)),
            'source' => 'nullable|in:'.implode(',', array_keys(\App\Modules\Crm\Models\Lead::SOURCES)),
            'salesperson_id' => ['nullable', 'integer', \Illuminate\Validation\Rule::exists('users', 'id')->where('company_id', app('tenant')->id)],
            'website' => 'nullable|string|max:255',
            'project_ids' => 'nullable|array|max:20',
            'project_ids.*' => ['uuid', \App\Support\TenantRef::of('ct_projects')],
            'hidden_user_ids' => 'nullable|array|max:100',
            'hidden_user_ids.*' => 'integer',
            'contacts' => 'nullable|array|max:30',
            'contacts.*.name' => 'required|string|max:160',
            'contacts.*.role' => 'nullable|string|max:120',
            'contacts.*.phone' => 'nullable|string|max:50',
            'contacts.*.email' => 'nullable|email|max:255',
            'price_list_id' => ['nullable', 'uuid', \App\Support\TenantRef::of('pl_lists')],
            'payment_term_id' => ['nullable', 'uuid', \Illuminate\Validation\Rule::exists('payment_terms', 'id')->where('company_id', app('tenant')->id)->whereNull('deleted_at')],
            'supplier_payment_term_id' => ['nullable', 'uuid', \Illuminate\Validation\Rule::exists('payment_terms', 'id')->where('company_id', app('tenant')->id)->whereNull('deleted_at')],
        ];
    }

    /** Contacts visibles selon le périmètre de l'utilisateur (tous, ses projets, les siens). */
    public static function syncVisibility(\Illuminate\Database\Eloquent\Builder $q, $user): void
    {
        \App\Support\ContactScope::apply($q, $user);
    }

    public function beforeEntityWrite(array &$data, bool $creating): void
    {
        $user = auth()->user();
        // Projet terminé : plus aucun nouveau contact n'y est rangé (y compris par un administrateur)
        if (array_key_exists('project_ids', $data) && ($added = array_diff((array) $data['project_ids'], (array) $this->project_ids))
            && \Illuminate\Support\Facades\DB::table('ct_projects')->whereIn('id', $added)->where('active', false)->exists()) {
            throw new \DomainException('Ce projet est terminé : il n\'accepte plus de nouveaux contacts.');
        }
        if (! $s = \App\Support\ContactScope::for($user)) {
            return;
        }
        // Masquer un contact à des personnes : réservé aux administrateurs
        unset($data['hidden_user_ids']);
        if (! $creating && ! \App\Support\ContactScope::canEdit($user, $this)) {
            throw new \DomainException(\App\Support\ContactScope::allows($user, $this)
                ? 'Vous pouvez consulter ce contact, pas le modifier (observateur du projet).'
                : 'Ce contact n\'est pas dans votre portefeuille.');
        }
        if ($creating && ! $s['all']) {
            // Nouveau contact : il est à la personne qui l'enregistre (sauf commercial choisi)
            $data['salesperson_id'] = ($data['salesperson_id'] ?? null) ?: $s['own'];
        }
        // Sans projet choisi, le contact va dans la base standard. On ne range (ou retire) un contact que dans ses projets en cours.
        $allowed = \App\Support\ContactScope::projectsFor($user);
        if ($allowed !== null && array_key_exists('project_ids', $data)) {
            $new = (array) $data['project_ids'];
            $old = $creating ? [] : (array) $this->project_ids;
            if (array_diff(array_merge(array_diff($new, $old), array_diff($old, $new)), $allowed)) {
                throw new \DomainException('Vous ne pouvez ranger un contact que dans vos projets en cours.');
            }
        }
    }

    /** Client rangé dans un seul projet : ses ventes sans projet y sont rangées aussi (chiffre d'affaires par projet). */
    public function afterEntityWrite(array $data, bool $creating): void
    {
        $ids = (array) ($this->project_ids ?? []);
        if (! array_key_exists('project_ids', $data) || count($ids) !== 1 || ! \Illuminate\Support\Facades\Schema::hasColumn('trade_documents', 'ct_project_id')) {
            return;
        }
        $q = \Illuminate\Support\Facades\DB::table('trade_documents')->where('company_id', $this->company_id)->where('partner_id', $this->id)->where('direction', 'sale')->whereNull('ct_project_id')->whereNull('deleted_at');
        $docs = (clone $q)->limit(5000)->pluck('id');
        if ($docs->isEmpty()) {
            return;
        }
        $q->update(['ct_project_id' => $ids[0]]);
        $now = now();
        foreach ($docs->chunk(500) as $chunk) {
            \Illuminate\Support\Facades\DB::table('sync_changes')->insert($chunk->map(fn ($id) => ['company_id' => $this->company_id,
                'entity' => 'sales_documents', 'record_id' => $id, 'op' => 'upsert', 'created_at' => $now])->values()->all());
        }
    }

    public function beforeEntityDelete(): void
    {
        if (! \App\Support\ContactScope::canEdit(auth()->user(), $this)) {
            throw new \DomainException('Ce contact n\'est pas dans votre portefeuille.');
        }
    }

    public static string $viewPermission = 'core.contacts.view';

    public static string $managePermission = 'core.contacts.manage';

    /** Droit de suppression (distinct de la modification). */
    public static string $deletePermission = 'core.contacts.delete';
}
