<?php

namespace App\Modules\Evenements;

use App\Modules\Evenements\Models\Booking;
use App\Modules\Ventes\Models\SalesDocument;
use Illuminate\Support\ServiceProvider;

class EvenementsModuleProvider extends ServiceProvider
{
    public function boot(): void
    {
        // Fiche client modifiée par quelqu'un : les équipes des événements où il expose sont prévenues
        \App\Modules\Core\Models\Partner::updated(function ($p) {
            if (! auth()->id() || ! app()->bound('tenant') || ! app('tenant')->hasModule('evenements')) {
                return;
            }
            $labels = ['name' => 'nom', 'email' => 'e-mail', 'phone' => 'téléphone', 'address' => 'adresse', 'city' => 'ville', 'notes' => 'notes', 'tax_id' => 'identifiant fiscal', 'contact_name' => 'contact'];
            $fields = array_values(array_intersect_key($labels, $p->getChanges()));
            if ($fields) {
                rescue(fn () => app(EventService::class)->partnerChanged($p, $fields), null, false);
            }
        });
        // Exposant / sponsor d'un événement rattaché à un projet : le contact est rangé dans ce projet
        Booking::saved(function (Booking $b) {
            if ($b->partner_id && ($pid = \Illuminate\Support\Facades\DB::table('ev_events')->where('id', $b->event_id)->value('ct_project_id'))) {
                \App\Support\ContactScope::attachToProject($b->partner_id, $pid);
            }
        });
        // Paiement ou annulation d'une facture : la réservation est resynchronisée (montant payé à jour)
        SalesDocument::updated(function (SalesDocument $doc) {
            if (! $doc->wasChanged(['amount_paid', 'payment_status', 'status', 'number'])) {
                return;
            }
            foreach (Booking::withoutGlobalScopes()->where('company_id', $doc->company_id)->where(fn ($q) => $q->where('deposit_invoice_id', $doc->id)->orWhere('balance_invoice_id', $doc->id))->get() as $b) {
                if ($doc->wasChanged('status') && $doc->status === 'cancelled' && $b->balance_invoice_id === $doc->id && $b->status === 'confirmed') {
                    $b->balance_invoice_id = null; // solde annulé : il pourra être refacturé
                }
                $b->save();
                if ($doc->payment_status === 'paid' && in_array($b->status, ['option', 'expired'], true)) {
                    app()->instance('tenant', \App\Models\Company::find($doc->company_id));
                    app(EventService::class)->onDepositPaid($b->fresh());
                }
            }
        });
    }
}
