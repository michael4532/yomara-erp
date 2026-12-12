<?php

namespace App\Http\Controllers\Api\Licensing;

use App\Http\Controllers\Controller;
use App\Licensing\LicenseAuth;
use App\Models\ActivityLog;
use App\Models\License;
use App\Models\ModuleOrder;
use App\Models\PaymentGateway;
use App\Models\PaymentTransaction;
use App\Models\PlatformSetting;
use App\Models\User;
use App\Payments\PaymentException;
use App\Payments\PaymentService;
use App\Store\ModuleStore;
use Illuminate\Http\Request;

/**
 * Plateforme Yomara : boutique de modules pour une installation chez le client, identifiée par sa licence
 * (clé + empreinte de l'appareil), sans compte en ligne. Mêmes prix, moyens de paiement et validations que la boutique.
 */
class HubStoreController extends Controller
{
    public function __construct(protected ModuleStore $store, protected PaymentService $payments) {}

    protected function license(Request $r): License
    {
        abort_unless(config('erp.mode') === 'saas', 404);
        [$l, $why] = LicenseAuth::resolve($r, 'Boutique réservée aux installations sous licence : enregistrez ou reliez d\'abord cette installation.');
        abort_unless($l && $l->company, 403, (string) $why);
        $l->forceFill(['last_seen_at' => now(), 'last_ip' => $r->ip()])->save();

        return $l;
    }

    protected function orderArray(ModuleOrder $o): array
    {
        $o->loadMissing('module:key,name', 'gateway');

        return [
            'id' => $o->id, 'module_key' => $o->module_key, 'module_name' => $o->label(), 'billing' => $o->billing,
            'billing_label' => ModuleOrder::BILLINGS[$o->billing] ?? $o->billing, 'amount' => (float) $o->amount, 'currency' => $o->currency,
            'status' => $o->status, 'status_label' => ModuleOrder::STATUSES[$o->status] ?? $o->status, 'payer_reference' => $o->payer_reference,
            'gateway_label' => $o->gateway?->label, 'gateway_online' => (bool) $o->gateway?->isOnline(),
            'instructions' => $o->gateway && ! $o->gateway->isOnline() ? $o->gateway->instructions : null,
            'created_at' => $o->created_at?->toIso8601String(), 'paid_at' => $o->paid_at?->toIso8601String(),
            'rejection_reason' => $o->status === 'failed' && preg_match('/Refus : (.+)$/m', (string) $o->notes, $m) ? $m[1] : null,
        ];
    }

    protected function mine(License $l, int $id): ModuleOrder
    {
        return ModuleOrder::where('company_id', $l->company_id)->findOrFail($id);
    }

    /** Catalogue, moyens de paiement et commandes de l'installation. */
    public function catalog(Request $r)
    {
        $l = $this->license($r);
        $catalog = $this->store->catalog($l->company);

        return [
            'license' => ['company_name' => $l->company_name, 'masked_key' => $l->maskedKey(), 'status' => $l->status],
            'modules' => $catalog,
            'packs' => $this->store->packs($l->company, $catalog),
            'contact' => ModuleStore::contact(),
            'payment_methods' => PaymentGateway::store()->where('enabled', true)->orderBy('sort')->orderBy('id')->get()->map->toPublic()->values(),
            'bank_accounts' => (array) PlatformSetting::get('store.bank_accounts', []),
            'orders' => ModuleOrder::where('company_id', $l->company_id)->latest('id')->limit(30)->get()->map(fn ($o) => $this->orderArray($o))->values(),
        ];
    }

    public function order(Request $r)
    {
        $l = $this->license($r);
        $d = $r->validate([
            'module' => 'required|string|max:60', 'billing' => 'required|in:one_time,monthly,yearly', 'gateway_id' => 'nullable|integer',
            'promo_code' => 'nullable|string|max:40', 'buyer' => 'nullable|array', 'buyer.name' => 'nullable|string|max:160',
            'buyer.email' => 'nullable|email|max:190', 'buyer.phone' => 'nullable|string|max:40',
        ]);
        if (str_starts_with($d['module'], 'minutes:') || str_starts_with($d['module'], 'plan:')) {
            abort(422, 'Pour une installation, achetez les modules un par un ou en pack.');
        }
        // Acheteur : la personne de l'installation (jamais un compte de la plateforme)
        $c = $l->company;
        $buyer = new User([
            'name' => (string) ($d['buyer']['name'] ?? data_get($c->settings, 'contact_name') ?: $l->company_name),
            'email' => (string) ($d['buyer']['email'] ?? $c->email), 'phone' => $d['buyer']['phone'] ?? $c->phone,
        ]);
        try {
            $res = $this->store->order($c, $buyer, $d['module'], $d['billing'], (int) ($d['gateway_id'] ?? 0), $d['promo_code'] ?? null, false);
        } catch (\DomainException|PaymentException $e) {
            abort(422, $e->getMessage());
        }
        ActivityLog::record('store.order.license', $res['order'] ?? $l, ['license' => $l->id, 'module' => $d['module']]);

        return response()->json([
            'activated' => (bool) ($res['activated'] ?? false), 'order' => ! empty($res['order']) ? $this->orderArray($res['order']) : null,
            'payment_url' => $res['payment_url'] ?? null, 'instructions' => $res['instructions'] ?? null,
        ], 201);
    }

    /** Paiement hors ligne effectué : référence saisie par le client, validation par l'éditeur. */
    public function declare(Request $r, int $id)
    {
        $l = $this->license($r);
        $o = $this->mine($l, $id);
        $d = $r->validate(['reference' => 'required|string|max:120', 'notes' => 'nullable|string|max:1000']);
        abort_unless(in_array($o->status, ['pending', 'awaiting_validation'], true), 422, 'Cette commande ne peut plus être modifiée.');
        abort_if((bool) $o->gateway?->isOnline(), 422, 'Cette commande se règle en ligne : elle s\'active d\'elle-même dès que le paiement est confirmé.');
        $o->update(['status' => 'awaiting_validation', 'payer_reference' => $d['reference'], 'notes' => $d['notes'] ?? null]);
        ActivityLog::record('store.order.declared', $o, ['reference' => $d['reference'], 'license' => $l->id]);
        rescue(fn () => \App\Platform\PlatformNotifier::paymentDeclared($o->fresh()), null, false);

        return ['order' => $this->orderArray($o->fresh())];
    }

    /** Paiement en ligne : vérifie auprès du prestataire (au retour du client). */
    public function verify(Request $r, int $id)
    {
        $l = $this->license($r);
        $o = $this->mine($l, $id);
        foreach (PaymentTransaction::where(['purpose' => 'module_order', 'purpose_id' => (string) $o->id, 'status' => 'pending'])->get() as $tx) {
            $this->payments->check($tx);
        }

        return ['order' => $this->orderArray($o->fresh())];
    }

    public function cancel(Request $r, int $id)
    {
        $l = $this->license($r);
        $o = $this->mine($l, $id);
        abort_if($o->status === 'paid', 422, 'Une commande payée ne peut pas être annulée.');
        $o->update(['status' => 'cancelled']);

        return ['order' => $this->orderArray($o->fresh())];
    }
}
