<?php

namespace App\Integrations;

/** Catalogue des événements diffusés par webhook. */
class Events
{
    /** Données suivies : {entité}.created / .updated / .deleted */
    public const ENTITIES = [
        'partners' => 'Clients & fournisseurs',
        'products' => 'Articles',
        'sales_documents' => 'Documents de vente (devis, commandes, factures, tickets)',
        'sales_payments' => 'Encaissements clients',
        'purchase_documents' => 'Documents d\'achat',
        'purchase_payments' => 'Règlements fournisseurs',
        'stock_moves' => 'Mouvements de stock',
        'crm_leads' => 'Opportunités CRM',
        'ag_events' => 'Événements d\'agenda',
        'rdv_appointments' => 'Rendez-vous',
        'hd_tickets' => 'Tickets du service client',
        'prj_tasks' => 'Tâches de projet',
        'rh_employees' => 'Salariés',
        'tr_operations' => 'Opérations de trésorerie',
        'lg_deliveries' => 'Livraisons',
        'it_interventions' => 'Interventions',
        'rs_orders' => 'Commandes restaurant',
    ];

    /** Événements métier */
    public const BUSINESS = [
        'invoice.validated' => 'Facture validée',
        'invoice.paid' => 'Facture entièrement payée',
        'quote.created' => 'Devis créé',
        'order.created' => 'Commande client créée (dont boutique en ligne)',
        'order.validated' => 'Commande client confirmée',
        'order.cancelled' => 'Commande client annulée',
        'receipt.created' => 'Vente en caisse',
        'payment.received' => 'Encaissement reçu',
        'payment.online' => 'Paiement en ligne confirmé (Mobile Money, carte)',
        'supplier_invoice.validated' => 'Facture fournisseur validée',
        'lead.won' => 'Opportunité gagnée',
        'lead.lost' => 'Opportunité perdue',
        'appointment.booked' => 'Rendez-vous pris',
        'ticket.created' => 'Ticket ouvert par un client',
        'ticket.resolved' => 'Ticket résolu ou fermé',
        'appointment.completed' => 'Rendez-vous honoré',
        'meeting.report_ready' => 'Compte rendu de réunion prêt',
        'webinar.registration' => 'Inscription à un webinaire',
        'lead.updated' => 'Prospect avec référence externe : changement d\'étape',
        'payment.updated' => 'Acompte ou solde reçu (facture liée à une référence externe)',
        'ticket.checked_in' => 'Billet ou badge scanné à l\'entrée',
        'ticket.cancelled' => 'Billet ou badge annulé',
        'ping' => 'Test de connexion',
    ];

    public static function catalog(): array
    {
        $out = [];
        foreach (self::BUSINESS as $k => $l) {
            if ($k !== 'ping') {
                $out[] = ['key' => $k, 'label' => $l, 'group' => 'Événements métier'];
            }
        }
        foreach (self::ENTITIES as $e => $l) {
            foreach (['created' => 'création', 'updated' => 'modification', 'deleted' => 'suppression'] as $op => $ol) {
                $out[] = ['key' => "$e.$op", 'label' => "$l : $ol", 'group' => $l];
            }
        }

        return $out;
    }

    /** L'abonnement couvre-t-il l'événement ? (« * », « partners.* », clé exacte) */
    public static function matches(array $subscribed, string $event): bool
    {
        foreach ($subscribed as $s) {
            if ($s === '*' || $s === $event || (str_ends_with($s, '.*') && str_starts_with($event, substr($s, 0, -1)))) {
                return true;
            }
        }

        return false;
    }

    /** Événements métier déduits d'une écriture (entité, création, champs modifiés, valeurs). */
    /** @var callable[] écouteurs internes des événements métier (avis Google, automatisations…) */
    protected static array $listeners = [];

    /** Abonne un module aux événements métier : fn (int $companyId, string $event, Model $model). */
    public static function listen(callable $fn): void
    {
        self::$listeners[] = $fn;
    }

    /** Appelé après chaque écriture d'une entité synchronisée : transmet les événements métier dérivés aux écouteurs. */
    public static function fire(\Illuminate\Database\Eloquent\Model $m, string $op): void
    {
        if (! self::$listeners || $op === 'deleted' || ! $m->company_id || ! property_exists($m, 'syncEntity')) {
            return;
        }
        foreach (self::derive($m::$syncEntity, $op === 'created', $m->getChanges(), $m->getAttributes()) as $ev) {
            foreach (self::$listeners as $fn) {
                try {
                    $fn((int) $m->company_id, $ev, $m);
                } catch (\Throwable $e) {
                    \Illuminate\Support\Facades\Log::warning('Événement '.$ev.' : '.$e->getMessage());
                }
            }
        }
    }

    public static function derive(string $entity, bool $created, array $changes, array $attrs): array
    {
        $ev = [];
        $type = $attrs['type'] ?? null;
        $became = fn (string $f, $v) => array_key_exists($f, $changes) && $changes[$f] === $v || ($created && ($attrs[$f] ?? null) === $v);
        if ($entity === 'sales_documents') {
            if ($type === 'invoice' && $became('status', 'validated')) {
                $ev[] = 'invoice.validated';
            }
            if (in_array($type, ['invoice', 'receipt'], true) && $became('payment_status', 'paid') && ! $created) {
                $ev[] = 'invoice.paid';
            }
            if ($type === 'invoice' && ! $created && array_key_exists('payment_status', $changes)) {
                $ev[] = 'payment.updated';
            }
            if ($created && $type === 'quote') {
                $ev[] = 'quote.created';
            }
            if ($created && $type === 'order') {
                $ev[] = 'order.created';
            }
            if ($type === 'order' && ! $created && $became('status', 'validated')) {
                $ev[] = 'order.validated';
            }
            if ($type === 'order' && ! $created && $became('status', 'cancelled')) {
                $ev[] = 'order.cancelled';
            }
            if ($created && $type === 'receipt') {
                $ev[] = 'receipt.created';
            }
        } elseif ($entity === 'sales_payments' && $created) {
            $ev[] = 'payment.received';
        } elseif ($entity === 'purchase_documents' && $type === 'supplier_invoice' && $became('status', 'validated')) {
            $ev[] = 'supplier_invoice.validated';
        } elseif ($entity === 'ev_checkins') {
            if ($created && ($attrs['result'] ?? null) === 'ok' && ($attrs['purpose'] ?? 'entry') === 'entry' && ! empty($attrs['ticket_id'])) {
                $ev[] = 'ticket.checked_in';
            }
        } elseif ($entity === 'ev_tickets') {
            if (! $created && $became('status', 'cancelled')) {
                $ev[] = 'ticket.cancelled';
            }
        } elseif ($entity === 'crm_leads') {
            if (! $created && array_key_exists('stage_id', $changes) && ! empty($attrs['external_ref'])) {
                $ev[] = 'lead.updated';
            }
            if ($became('status', 'won') && ! $created) {
                $ev[] = 'lead.won';
            }
            if ($became('status', 'lost') && ! $created) {
                $ev[] = 'lead.lost';
            }
        } elseif ($entity === 'rdv_appointments') {
            if ($created) {
                $ev[] = 'appointment.booked';
            }
            if ($became('status', 'done') && ! $created) {
                $ev[] = 'appointment.completed';
            }
        } elseif ($entity === 'hd_tickets') {
            if ($created) {
                $ev[] = 'ticket.created';
            }
            if (($became('status', 'resolved') || $became('status', 'closed')) && ! $created) {
                $ev[] = 'ticket.resolved';
            }
        }

        return $ev;
    }

    /**
     * Données propres à certains événements (format attendu par les sites reliés) ; null : la fiche complète.
     * Un événement qui ne concerne aucune référence externe n'est pas envoyé (renvoie false).
     */
    public static function payload(string $event, \Illuminate\Database\Eloquent\Model $m, array $data): array|false
    {
        switch ($event) {
            case 'lead.updated':
                $stage = $m->stage_id ? \App\Modules\Crm\Models\Stage::withoutGlobalScopes()->find($m->stage_id) : null;

                return ['external_ref' => $m->external_ref, 'status' => self::leadStatus($m->status, $stage), 'stage' => $stage?->name, 'lead_id' => $m->id];
            case 'invoice.paid':
                return $data + ['external_ref' => self::invoiceRef($m)];
            case 'payment.updated':
                $ref = self::invoiceRef($m);
                if (! $ref) {
                    return false;
                }

                return ['external_ref' => $ref, 'payment_status' => ['paid' => 'paid', 'partial' => 'deposit'][$m->payment_status] ?? 'none',
                    'invoice_id' => $m->id, 'number' => $m->number, 'total' => (float) $m->total, 'amount_paid' => (float) $m->amount_paid];
            case 'ticket.checked_in':
                $t = \App\Modules\Billetterie\Models\Ticket::withoutGlobalScopes()->find($m->ticket_id);

                return $t ? ['token' => $t->token, 'code' => $t->code, 'event_id' => $t->event_id, 'gate' => $m->gate, 'scanned_at' => $m->scanned_at ? \Illuminate\Support\Carbon::parse($m->scanned_at)->toIso8601String() : null] : false;
            case 'ticket.cancelled':
                return ['token' => $m->token, 'code' => $m->code, 'event_id' => $m->event_id, 'order_id' => $m->order_id];
        }

        return $data;
    }

    /** Étape du pipeline → new | contacted | interested | proposal | negotiation | won | lost. */
    public static function leadStatus(?string $status, ?object $stage): string
    {
        if (in_array($status, ['won', 'lost'], true)) {
            return $status;
        }
        $n = mb_strtolower((string) ($stage->name ?? ''));
        foreach (['negotiation' => '/n[ée]go/u', 'proposal' => '/propos|devis|offre/u', 'interested' => '/qualif|int[ée]ress/u', 'contacted' => '/contact|appel|relanc/u', 'new' => '/nouveau|new|entrant/u'] as $k => $re) {
            if (preg_match($re, $n)) {
                return $k;
            }
        }
        $p = (int) ($stage->probability ?? 0);

        return match (true) {
            $p >= 70 => 'negotiation',
            $p >= 45 => 'proposal',
            $p >= 25 => 'interested',
            $p >= 15 => 'contacted',
            default => 'new',
        };
    }

    /** Référence externe d'une facture : prospect lié par la chaîne devis → commande → facture, ou référence de la facture. */
    public static function invoiceRef(\Illuminate\Database\Eloquent\Model $doc): ?string
    {
        if (! \Illuminate\Support\Facades\Schema::hasColumn('crm_leads', 'external_ref')) {
            return null;
        }
        $ids = [$doc->id];
        $cur = $doc;
        for ($i = 0; $i < 5 && $cur && $cur->source_id; $i++) {
            $ids[] = $cur->source_id;
            $cur = $cur::withoutGlobalScopes()->find($cur->source_id);
        }
        $q = \Illuminate\Support\Facades\DB::table('crm_leads')->where('company_id', $doc->company_id)->whereNull('deleted_at')->whereNotNull('external_ref');
        $ref = (clone $q)->whereIn('quote_id', $ids)->value('external_ref');
        if (! $ref && $doc->reference) {
            $ref = (clone $q)->where('external_ref', trim((string) $doc->reference))->value('external_ref');
        }

        return $ref;
    }
}
