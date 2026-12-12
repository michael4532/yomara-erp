<?php

namespace Tests\Feature;

use App\Licensing\LicenseClient;
use App\Licensing\LicensePoke;
use App\Models\AppNotification;
use App\Models\CompanyModule;
use App\Models\License;
use App\Models\Module;
use Illuminate\Support\Facades\File;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

/** Installation enregistrée d'elle-même, achat de modules par licence (sans compte en ligne), activation immédiate. */
class LicenceEnregistrementBoutiqueTest extends TestCase
{
    protected function setUp(): void
    {
        parent::setUp();
        File::delete(LicenseClient::statePath());
    }

    protected function tearDown(): void
    {
        File::delete(LicenseClient::statePath());
        parent::tearDown();
    }

    public function test_enregistrement_boutique_par_licence_et_activation_immediate(): void
    {
        config(['erp.mode' => 'saas']);
        \App\Models\Plan::where('code', 'gratuit')->get()->each->update(['modules' => ['ventes']]);
        [$yomara, $superU, $admin] = $this->makeCompany('Yomara', 'entreprise', superAdmin: true);
        [$awa, $awaU, $client] = $this->makeCompany('Groupe Awa', 'starter');
        Module::where('key', 'crm')->update(['billing_mode' => 'both', 'price_monthly' => 7500, 'price_yearly' => 75000, 'price_one_time' => 150000]);
        Http::fake(['93.184.216.34/*' => Http::response(['ok' => true])]); // serveur de l'installation (simulé)
        $fp = str_repeat('a', 64);
        $dev = ['name' => 'srv-nsi', 'os' => 'Linux', 'url' => 'https://93.184.216.34', 'version' => '0.99.112'];

        // Enregistrement : accord obligatoire
        $this->postJson('/api/license/register', ['company_name' => 'NSI', 'email' => 'dg@nsi.ci', 'fingerprint' => $fp, 'device' => $dev])->assertStatus(422);
        $key = $this->postJson('/api/license/register', ['company_name' => 'NSI', 'admin_name' => 'Michael', 'email' => 'DG@nsi.ci', 'fingerprint' => $fp, 'device' => $dev, 'consent' => true])
            ->assertOk()->json('key');
        $l = License::where('key', $key)->firstOrFail();
        $this->assertSame([$yomara->id, 'active', 'NSI', 'https://93.184.216.34'], [$l->owner_company_id, $l->status, $l->company_name, $l->install_url]);
        $this->assertSame('dg@nsi.ci', $l->company->email);
        $this->assertTrue(AppNotification::where('user_id', $superU->id)->where('title', 'Nouvelle installation : NSI')->exists());
        // Réinstallation sur le même serveur : même licence, pas de nouvelle alerte
        $this->assertSame($key, $this->postJson('/api/license/register', ['company_name' => 'NSI', 'email' => 'dg@nsi.ci', 'fingerprint' => $fp, 'device' => $dev, 'consent' => true])->json('key'));
        $this->assertSame(1, AppNotification::where('user_id', $superU->id)->where('title', 'Nouvelle installation : NSI')->count());

        // Boutique par licence : clé + empreinte obligatoires
        $this->postJson('/api/hub/store/catalog')->assertForbidden();
        $this->withHeaders(['X-License-Key' => $key, 'X-License-Fingerprint' => str_repeat('b', 64)])->postJson('/api/hub/store/catalog')->assertForbidden();
        $h = ['X-License-Key' => $key, 'X-License-Fingerprint' => $fp];
        $bank = $this->api($admin)->postJson('/api/admin/payment-gateways', ['driver' => 'bank_transfer', 'label' => 'Wave', 'instructions' => 'Wave : 07 00 00 00 00'])->assertCreated()->json('id');
        $this->flushHeaders();
        $cat = $this->withHeaders($h)->postJson('/api/hub/store/catalog')->assertOk()->json();
        $this->assertContains('crm', array_column($cat['modules'], 'key'));
        $this->assertContains('Wave', array_column($cat['payment_methods'], 'label'));
        $this->assertSame('NSI', $cat['license']['company_name']);

        // Paiement manuel : instructions, référence déclarée, validation par l'éditeur
        $r = $this->withHeaders($h)->postJson('/api/hub/store/orders', ['module' => 'crm', 'billing' => 'monthly', 'gateway_id' => $bank, 'buyer' => ['name' => 'Michael', 'email' => 'dg@nsi.ci']])->assertCreated()->json();
        $this->assertStringContainsString('07 00 00 00 00', $r['instructions']);
        $oid = $r['order']['id'];
        $this->withHeaders($h)->postJson("/api/hub/store/orders/{$oid}/declare", ['reference' => 'WAVE-123'])->assertOk()->assertJsonPath('order.status', 'awaiting_validation');
        $this->assertNull(\App\Models\ModuleOrder::find($oid)->user_id);
        // Une autre installation ne voit pas cette commande
        $other = $this->postJson('/api/license/register', ['company_name' => 'Autre', 'email' => 'x@y.ci', 'fingerprint' => str_repeat('c', 64), 'device' => $dev, 'consent' => true])->json('key');
        $this->withHeaders(['X-License-Key' => $other, 'X-License-Fingerprint' => str_repeat('c', 64)])->postJson("/api/hub/store/orders/{$oid}/declare", ['reference' => 'X'])->assertNotFound();

        // Validation par l'éditeur → module actif sur la licence → l'installation est prévenue
        $this->api($admin)->postJson("/api/admin/store/orders/{$oid}/approve")->assertOk();
        $this->assertTrue(CompanyModule::where('company_id', $l->company_id)->where('module_key', 'crm')->where('enabled', true)->exists());
        LicensePoke::flush();
        Http::assertSent(fn ($req) => $req->url() === 'https://93.184.216.34/api/license/poke');
        $this->flushHeaders();
        $this->assertSame('paid', collect($this->withHeaders($h)->postJson('/api/hub/store/catalog')->json('orders'))->firstWhere('id', $oid)['status']);
        $this->assertContains('crm', app(\App\Licensing\LicenseIssuer::class)->modules($l->fresh())['enabled']);

        // Le client relie plus tard son compte en ligne : l'installation passe sur ce compte, avec ses modules
        $this->postJson('/api/license/link', ['email' => $awaU->email, 'password' => 'secret123', 'fingerprint' => $fp, 'device' => $dev])->assertOk()->assertJsonPath('key', $key);
        $this->assertSame($awa->id, $l->fresh()->owner_company_id);
        $this->assertContains('crm', app(\App\Licensing\LicenseIssuer::class)->modules($l->fresh())['enabled']);
    }

    public function test_cote_installation_prevenue_et_boutique_sans_licence(): void
    {
        config(['erp.mode' => 'single']);
        [, , $t] = $this->makeCompany('Solo');
        // Pas encore enregistrée : la boutique le dit
        $this->api($t)->getJson('/api/license/store')->assertStatus(422)->assertJsonFragment(['message' => 'Cette installation n\'est pas encore enregistrée : activez d\'abord sa licence gratuite.']);
        $this->api($t)->postJson('/api/license/register-local', [])->assertStatus(422); // accord requis
        // Signal de la plateforme : accepté, sans effet sans licence
        $this->flushHeaders();
        $this->postJson('/api/license/poke')->assertOk();
        File::put(LicenseClient::statePath(), json_encode(['key' => 'YMR-AAAAA-AAAAA-AAAAA-AAAAA']));
        Http::fake(['*' => Http::response(['message' => 'x'], 500)]);
        \Illuminate\Support\Facades\Cache::forget('license-poke');
        $this->postJson('/api/license/poke')->assertOk();
        $this->assertTrue(\Illuminate\Support\Facades\Cache::has('license-poke')); // un seul rafraîchissement par 15 s
    }
}
