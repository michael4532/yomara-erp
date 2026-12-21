<?php

namespace Tests\Feature;

use App\Models\PaymentGateway;
use App\Models\PaymentTransaction;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

/** FeexPay : choix du réseau sur notre page, demande envoyée par le serveur, statut revérifié (montant compris). */
class FeexPayTest extends TestCase
{
    public function test_parcours_mobile_money_redirection_et_carte(): void
    {
        $this->withoutMiddleware(\Illuminate\Foundation\Http\Middleware\VerifyCsrfToken::class);
        $this->withoutMiddleware(\Illuminate\Foundation\Http\Middleware\ValidateCsrfToken::class);
        Http::fake([
            'api-v2.feexpay.me/api/transactions/public/requesttopay/mtn_ci' => Http::response(['reference' => 'fx-mtn-1', 'message' => 'Accepted', 'status' => 'PENDING']),
            'api-v2.feexpay.me/api/transactions/public/requesttopay/wave_ci' => Http::response(['reference' => 'fx-wave-1', 'payment_url' => 'https://pay.wave.com/c/cos-1']),
            'api-v2.feexpay.me/api/transactions/public/requesttopay/init' => Http::response(['reference' => 'fx-card-1', 'payment_url' => 'https://checkout.feexpay.me/checkout/card-details?ref=fx-card-1', 'status' => 'PENDING']),
            'api-v2.feexpay.me/api/transactions/public/single/status/fx-mtn-1' => Http::response(['reference' => 'fx-mtn-1', 'amount' => 5000, 'status' => 'PENDING']),
            'api-v2.feexpay.me/api/transactions/public/single/status/fx-wave-1' => Http::sequence()
                ->push(['reference' => 'fx-wave-1', 'status' => 'PENDING'])
                ->push(['reference' => 'fx-wave-1', 'amount' => 5000, 'status' => 'SUCCESSFUL', 'callback_info' => 'TXID']),
            'api-v2.feexpay.me/api/balance/public/getByShop/*' => Http::response(['balance' => []]),
        ]);
        $gw = PaymentGateway::create(['driver' => 'feexpay', 'label' => 'FeexPay', 'mode' => 'live', 'enabled' => true,
            'credentials' => ['shop_id' => 'shop123', 'api_key' => 'fp_live_key', 'country' => 'CI', 'cards' => 'oui']]);
        $ctx = new \App\Payments\PaymentContext('Pack RH (Yomara)', 'https://erp.ci/r', 'https://erp.ci/n', 'https://erp.ci/c', 'Awa Koné', 'awa@test.ci', '07 07 00 00 01');
        $t = PaymentTransaction::create(['gateway_id' => $gw->id, 'purpose' => 'x', 'purpose_id' => '1', 'amount' => 5000, 'currency' => 'XOF', 'status' => 'pending']);
        $g = \App\Payments\GatewayRegistry::make($gw);
        $this->assertStringContainsString('Clé et boutique FeexPay valides', $g->check());
        $r = $g->initiate($t, $ctx);
        $t->update(['reference' => $r['reference'], 'meta' => $r['meta']]);

        // Notre page : réseaux de Côte d'Ivoire, carte, numéro prérempli ; la clé API n'apparaît jamais
        $this->get($r['url'])->assertOk()->assertSee('Wave')->assertSee('Carte bancaire')->assertSee('07 07 00 00 01', false)->assertDontSee('fp_live_key');

        // 1. MTN : demande sur le téléphone, puis page d'attente
        $this->post('/payments/'.$t->id.'/feexpay', ['country' => 'CI', 'network' => 'mtn_ci', 'phone' => '07 07 00 00 01'])->assertRedirect('/payments/'.$t->id.'/return?attente=1');
        Http::assertSent(fn ($q) => str_ends_with($q->url(), '/mtn_ci') && $q['phoneNumber'] === '2250707000001' && $q['shop'] === 'shop123' && $q['amount'] === 5000
            && $q['callback_info'] === $t->id && $q['first_name'] === 'Awa' && $q['last_name'] === 'Koné' && $q['description'] === 'Pack RH Yomara' && $q->hasHeader('Authorization', 'Bearer fp_live_key'));
        $this->get('/payments/'.$t->id.'/return?attente=1')->assertOk()->assertSee('Validez la demande de paiement sur votre téléphone', false);
        $this->assertSame(['pending', 'fx-mtn-1'], [$t->fresh()->status, $t->fresh()->reference]);

        // 2. Rien reçu : le client passe à Wave (page de l'opérateur) ; le premier essai reste suivi
        $this->post('/payments/'.$t->id.'/feexpay', ['country' => 'CI', 'network' => 'wave_ci', 'phone' => '0707000001'])->assertRedirect('https://pay.wave.com/c/cos-1');
        $this->assertSame(['fx-mtn-1'], $t->fresh()->meta['refs']);

        // Notification FeexPay : retrouvée par la référence, puis revérifiée (callback_info d'un autre achat refusé)
        $this->postJson('/api/payments/webhook/feexpay', ['reference' => 'fx-wave-1', 'status' => 'SUCCESSFUL'])->assertOk();
        $this->assertSame('pending', $t->fresh()->status);

        // 3. Carte bancaire : page de checkout FeexPay
        $t2 = PaymentTransaction::create(['gateway_id' => $gw->id, 'purpose' => 'x', 'purpose_id' => '2', 'amount' => 12000, 'currency' => 'XOF', 'status' => 'pending', 'meta' => ['description' => 'Facture 12']]);
        $this->post('/payments/'.$t2->id.'/feexpay', ['country' => 'CI', 'network' => 'card', 'phone' => '0707000001'])->assertRedirect('/payments/'.$t2->id.'/feexpay');
        $this->post('/payments/'.$t2->id.'/feexpay', ['country' => 'CI', 'network' => 'card', 'phone' => '0707000001', 'name' => 'Awa Koné', 'email' => 'awa@test.ci', 'city' => 'Abidjan'])
            ->assertRedirect('https://checkout.feexpay.me/checkout/card-details?ref=fx-card-1');
        Http::assertSent(fn ($q) => str_ends_with($q->url(), '/init') && $q['amount'] === '12000' && $q['currency'] === 'XOF' && $q['country'] === 'CI' && $q['city'] === 'Abidjan');

        // Francs CFA uniquement
        $t3 = PaymentTransaction::create(['gateway_id' => $gw->id, 'purpose' => 'x', 'purpose_id' => '3', 'amount' => 50, 'currency' => 'EUR', 'status' => 'pending']);
        $this->expectException(\App\Payments\PaymentException::class);
        $g->initiate($t3, $ctx);
    }

    public function test_paiement_valide_et_essai_precedent_rattrape(): void
    {
        Http::fake([
            'api-v2.feexpay.me/api/transactions/public/single/status/new-ref' => Http::response(['status' => 'PENDING']),
            'api-v2.feexpay.me/api/transactions/public/single/status/old-ref' => Http::response(['status' => 'SUCCESSFUL', 'amount' => 5000]),
        ]);
        $gw = PaymentGateway::create(['driver' => 'feexpay', 'label' => 'FeexPay', 'mode' => 'live', 'enabled' => true, 'credentials' => ['shop_id' => 's', 'api_key' => 'k']]);
        $t = PaymentTransaction::create(['gateway_id' => $gw->id, 'purpose' => 'x', 'purpose_id' => '1', 'amount' => 5000, 'currency' => 'XOF', 'status' => 'pending',
            'reference' => 'new-ref', 'meta' => ['refs' => ['old-ref']]]);
        $this->assertSame('paid', \App\Payments\GatewayRegistry::make($gw)->verify($t));
    }
}
