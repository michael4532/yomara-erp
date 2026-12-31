<?php

namespace App\Modules\Ventes\Models;

use App\Modules\Core\Models\TradeDocument;

class SalesDocument extends TradeDocument
{
    public const DIRECTION = 'sale';

    public const TYPES = [
        'quote' => ['Devis', 'quote_prefix', 'DEV'],
        'proforma' => ['Facture proforma', 'proforma_prefix', 'PRO'],
        'order' => ['Commande client', 'order_prefix', 'CMD'],
        'invoice' => ['Facture', 'invoice_prefix', 'FAC'],
        'deposit' => ['Facture d\'acompte', 'deposit_prefix', 'ACP'],
        'credit_note' => ['Avoir', 'credit_prefix', 'AV'],
        'receipt' => ['Ticket de caisse', 'receipt_prefix', 'TK'], // module Caisse (POS)
    ];

    public const PAYABLE_TYPES = ['invoice', 'receipt', 'deposit'];

    public static string $syncEntity = 'sales_documents';

    public static string $viewPermission = 'ventes.view';

    /** Un caissier (pos.use) ne peut écrire que des tickets de caisse. */
    public static string $managePermission = 'ventes.manage|ventes.quotes|pos.use';

    /** Brouillon préparé par un autre module (intervention…) pour un utilisateur sans droit de vente. */
    public static bool $systemWrite = false;

    /** Suppression d'un document de vente (distincte de la modification ; les tickets de caisse suivent la caisse). */
    public static string $deletePermission = 'ventes.delete|pos.manage';

    /**
     * Ventes visibles selon l'accès aux contacts : une personne limitée à ses projets voit les ventes de ses projets,
     * les siennes et celles de ses clients ; un projet exclu pour quelqu'un lui cache aussi ses ventes.
     */
    public static function syncVisibility(\Illuminate\Database\Eloquent\Builder $q, $user): void
    {
        $s = \App\Support\ContactScope::for($user);
        if (! $s || ! \Illuminate\Support\Facades\Schema::hasColumn('trade_documents', 'ct_project_id')) {
            return;
        }
        $t = $q->getModel()->getTable();
        // Projets dont la personne voit tout le chiffre d'affaires (chef, adjoint, observateur, ou réglage)
        $revenue = \App\Support\ProjectAccess::projectsWith($user, 'revenue', 'all');
        if ($s['all']) {
            if ($s['exclude']) {
                $q->where(fn ($w) => $w->whereNull("$t.ct_project_id")->orWhereNotIn("$t.ct_project_id", $s['exclude'])->orWhere("$t.user_id", $s['own']));
            }

            return;
        }
        $q->where(function ($w) use ($s, $t, $revenue) {
            $w->where("$t.user_id", $s['own'])
                ->orWhereIn("$t.partner_id", fn ($p) => $p->select('id')->from('partners')->where('salesperson_id', $s['own']));
            if ($revenue) {
                $w->orWhereIn("$t.ct_project_id", $revenue);
            }
            if ($s['standard']) {
                $w->orWhereNull("$t.ct_project_id");
            }
        });
    }

    public static function syncRules(): array
    {
        return parent::syncRules() + ['ct_project_id' => ['nullable', 'uuid', \App\Support\TenantRef::of('ct_projects')]];
    }

    public function getFillable(): array
    {
        return [...parent::getFillable(), 'ct_project_id'];
    }

    public function beforeEntityWrite(array &$data, bool $creating): void
    {
        $user = auth()->user();
        // Projet de la vente (SELAB Livestock Show, Parlons Élevage…) : chiffre d'affaires séparé par projet.
        // Par défaut : le projet du document d'origine, sinon celui du client s'il n'en a qu'un, sinon celui de la personne.
        if ($creating && ! array_key_exists('ct_project_id', $data) && \Illuminate\Support\Facades\Schema::hasColumn('trade_documents', 'ct_project_id')) {
            $pid = null;
            if (! empty($data['source_id'])) {
                $pid = \Illuminate\Support\Facades\DB::table('trade_documents')->where('id', $data['source_id'])->value('ct_project_id');
            }
            if (! $pid && ! empty($data['partner_id'])) {
                $ids = (array) json_decode((string) \Illuminate\Support\Facades\DB::table('partners')->where('id', $data['partner_id'])->value('project_ids'), true);
                $pid = count($ids) === 1 ? $ids[0] : null;
            }
            // Projet terminé : la vente n'y est plus rangée
            if ($pid && ! \Illuminate\Support\Facades\DB::table('ct_projects')->where('id', $pid)->where('active', true)->exists()) {
                $pid = null;
            }
            if ($pid) {
                $data['ct_project_id'] = $pid;
            }
        }
        // Projet choisi à la main : un projet en cours, parmi ceux de la personne
        if (! empty($data['ct_project_id']) && $data['ct_project_id'] !== $this->ct_project_id && \Illuminate\Support\Facades\Schema::hasColumn('trade_documents', 'ct_project_id')) {
            if (! \Illuminate\Support\Facades\DB::table('ct_projects')->where('id', $data['ct_project_id'])->where('active', true)->exists()) {
                throw new \DomainException('Ce projet est terminé : il n\'accepte plus de nouvelles ventes.');
            }
            $allowed = $user ? \App\Support\ContactScope::projectsFor($user) : null;
            if ($allowed !== null && ! in_array($data['ct_project_id'], $allowed, true) && ! self::$systemWrite) {
                throw new \DomainException('Vous ne pouvez ranger une vente que dans vos projets.');
            }
        }
        $type = $data['type'] ?? $this->type;
        // Rôle « devis » : seulement des devis et proformas (pas de factures, commandes ni avoirs)
        if ($user && ! static::$systemWrite && ! $user->hasPermission('ventes.manage') && $type !== 'receipt'
            && ! (in_array($type, ['quote', 'proforma'], true) && $user->hasPermission('ventes.quotes'))) {
            throw new \DomainException($user->hasPermission('ventes.quotes')
                ? 'Votre rôle permet seulement de créer des devis et des proformas.'
                : 'Votre rôle permet seulement d\'enregistrer des tickets de caisse.');
        }
        // Validation réservée aux personnes désignées (droit « Valider les devis, commandes et factures »)
        $status = $data['status'] ?? null;
        if ($user && ! static::$systemWrite && $type !== 'receipt' && $status === 'validated' && ($creating || $this->status !== 'validated') && ! $user->hasPermission('ventes.validate')) {
            throw new \DomainException('Vous n\'avez pas le droit de valider ce document : enregistrez-le en brouillon, une personne habilitée le validera.');
        }
        if ($type === 'receipt' && ! app('tenant')->hasModule('pos')) {
            throw new \DomainException('Le module Caisse n\'est pas activé.');
        }

        parent::beforeEntityWrite($data, $creating);
    }
}
