<?php

namespace Tests\Feature;

use App\Models\CompanyModule;
use App\Models\ModuleOrder;
use Tests\TestCase;

/** Super admin : plusieurs modules cochés activés en une fois pour une durée, échéances et compteurs. */
class BulkGrantTest extends TestCase
{
    public function test_activation_groupee_avec_duree(): void
    {
        [, , $sa] = $this->makeCompany('Yomara Technologies', 'entreprise', true);
        [$c] = $this->makeCompany('NSI', 'starter');
        config(['mail.default' => 'array']);
        $api = fn () => $this->api($sa);

        $r = $api()->postJson('/api/admin/companies/'.$c->id.'/grant', [
            'type' => 'module', 'keys' => ['crm', 'agenda', 'archives'], 'months' => 1, 'payment_method' => 'free', 'send_receipt' => false,
        ])->assertOk()->json();
        $this->assertEqualsCanonicalizing(['crm', 'agenda', 'archives'], $r['activated']);
        $this->assertStringContainsString('3 modules', $r['message']);
        $this->assertCount(3, $r['orders']);
        // « Notification seulement » : aucun e-mail, mais la notification dans l'application
        $this->assertCount(0, \Illuminate\Support\Facades\Mail::mailer('array')->getSymfonyTransport()->messages());
        $this->assertTrue(\App\Models\AppNotification::withoutGlobalScopes()->where('company_id', $c->id)->exists());
        $this->assertSame(3, ModuleOrder::where('company_id', $c->id)->where('amount', 0)->count());
        $exp = CompanyModule::where('company_id', $c->id)->where('module_key', 'agenda')->value('expires_at');
        $this->assertSame(now()->addMonthNoOverflow()->toDateString(), $exp->toDateString());

        // Renouvellement : la durée s'ajoute à l'échéance en cours ; montants par module
        $api()->postJson('/api/admin/companies/'.$c->id.'/grant', [
            'type' => 'module', 'keys' => ['agenda', 'archives'], 'months' => 3, 'amount' => 35000, 'amounts' => ['agenda' => 5000, 'archives' => 30000], 'payment_method' => 'cash',
        ])->assertOk();
        $this->assertSame(now()->addMonthNoOverflow()->addMonthsNoOverflow(3)->toDateString(), CompanyModule::where('company_id', $c->id)->where('module_key', 'agenda')->value('expires_at')->toDateString());
        $this->assertSame(30000.0, ModuleOrder::where('company_id', $c->id)->where('module_key', 'archives')->latest('id')->value('amount'));
        // Avec e-mail : un seul message récapitulatif (pas un reçu par module)
        $this->assertCount(1, \Illuminate\Support\Facades\Mail::mailer('array')->getSymfonyTransport()->messages());

        // Liste des sociétés : modules activés au cas par cas et échéances proches
        $row = collect($api()->getJson('/api/admin/companies')->assertOk()->json('data'))->firstWhere('id', $c->id);
        $this->assertSame(3, $row['manual_modules']);
        $this->assertSame(0, $row['expiring_modules']); // un mois : pas encore « bientôt »
        $mods = collect($api()->getJson('/api/admin/companies/'.$c->id.'/modules')->json('data'))->keyBy('key');
        $this->assertArrayHasKey('description', $mods['crm']);

        // Module inconnu : refusé
        $api()->postJson('/api/admin/companies/'.$c->id.'/grant', ['type' => 'module', 'keys' => ['nope'], 'months' => 1])->assertStatus(422);
    }
}
