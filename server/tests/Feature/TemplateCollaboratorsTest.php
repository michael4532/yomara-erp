<?php

namespace Tests\Feature;

use App\Models\AppNotification;
use App\Models\Role;
use App\Models\User;
use Illuminate\Support\Facades\Cache;
use Tests\TestCase;

class TemplateCollaboratorsTest extends TestCase
{
    public function test_collegue_ajoute_au_modele_est_prevenu_et_peut_le_modifier(): void
    {
        [$company, , $token] = $this->makeCompany('Atin Modeles');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/bootstrap')->assertOk();
        $role = Role::withoutGlobalScopes()->where('company_id', $company->id)->where('name', 'Magasinier')->value('id');
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@atin.ci', 'password' => 'secret123', 'role_id' => $role]);
        $A = fn () => $this->api($awa->createToken('t')->plainTextToken);
        $t = $api()->postJson('/api/marketing/templates', ['name' => 'Relance WhatsApp', 'channel' => 'whatsapp', 'text' => 'Bonjour'])->assertCreated()->json('id');

        // Pas encore ajoutée : ni lecture ni modification
        $A()->getJson("/api/marketing/templates/$t")->assertForbidden();
        $A()->putJson("/api/marketing/templates/$t", ['text' => 'Salut'])->assertForbidden();

        $c = $api()->getJson("/api/marketing/templates/$t/collaborators")->assertOk()->json('data');
        $this->assertContains($awa->id, array_column($c['colleagues'], 'id'));
        $rev = (int) Cache::get('notif:rev:'.$awa->id, 0);
        $api()->putJson("/api/marketing/templates/$t/collaborators", ['user_ids' => [$awa->id]])->assertOk()->assertJsonPath('data.members.0.id', $awa->id);

        // Notification immédiate, qui ouvre le modèle
        $n = AppNotification::where('user_id', $awa->id)->latest('id')->first();
        $this->assertSame('template:'.$t, $n->ref);
        $this->assertSame('marketing', $n->module);
        $this->assertGreaterThan($rev, (int) Cache::get('notif:rev:'.$awa->id));
        $this->assertSame((int) Cache::get('notif:rev:'.$awa->id), $A()->getJson('/api/discussions/live?wait=0')->assertOk()->json('notif'));

        // Elle l'ouvre et le modifie, sans droit sur le marketing
        $A()->getJson("/api/marketing/templates/$t")->assertOk()->assertJsonPath('can_manage', false);
        $A()->putJson("/api/marketing/templates/$t", ['text' => 'Bonjour {{prenom}}'])->assertOk();
        $this->assertSame([$t], array_column($A()->getJson('/api/marketing/templates/shared')->assertOk()->json('data'), 'id'));
        $A()->putJson("/api/marketing/templates/$t/collaborators", ['user_ids' => []])->assertForbidden();
        $A()->deleteJson("/api/marketing/templates/$t")->assertForbidden();

        // Ajout une seconde fois : pas de nouvelle notification ; retirée : plus d'accès
        $count = AppNotification::where('user_id', $awa->id)->count();
        $api()->putJson("/api/marketing/templates/$t/collaborators", ['user_ids' => [$awa->id]])->assertOk();
        $this->assertSame($count, AppNotification::where('user_id', $awa->id)->count());
        $api()->putJson("/api/marketing/templates/$t/collaborators", ['user_ids' => []])->assertOk();
        $A()->putJson("/api/marketing/templates/$t", ['text' => 'X'])->assertForbidden();
    }

    public function test_classement_duplication_campagne_liee_et_modeles_premium_payants(): void
    {
        [$company, , $token] = $this->makeCompany('Atin Premium');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/bootstrap')->assertOk();
        $a = $api()->postJson('/api/marketing/templates', ['name' => 'Ancien', 'channel' => 'sms', 'text' => 'A'])->assertCreated()->json('id');
        $this->travel(1)->minutes();
        $b = $api()->postJson('/api/marketing/templates', ['name' => 'Récent', 'channel' => 'sms', 'text' => 'B'])->assertCreated()->json('id');
        // Récents en premier ; renommage et catégorie
        $this->assertSame([$b, $a], array_slice(array_column($api()->getJson('/api/marketing/overview')->json('templates'), 'id'), 0, 2));
        $this->travel(1)->minutes();
        $api()->putJson("/api/marketing/templates/$a", ['name' => 'Relance', 'category' => 'Fidélisation'])->assertOk();
        $o = $api()->getJson('/api/marketing/overview')->json();
        $this->assertSame(['Relance', 'Fidélisation'], [$o['templates'][0]['name'], $o['templates'][0]['category']]);
        $this->assertContains('Fidélisation', $o['template_categories']);
        // Duplication
        $copy = $api()->postJson("/api/marketing/templates/$a/duplicate")->assertCreated()->json();
        $this->assertSame(['Relance (copie)', 'Fidélisation', 'A'], [$copy['name'], $copy['category'], $copy['text']]);

        // Campagne créée depuis le modèle : suit ses modifications tant qu'elle n'est pas envoyée
        $c = $api()->postJson('/api/marketing/campaigns', ['name' => 'Relance janvier', 'template_id' => $a])->assertCreated()->json('id');
        $this->assertSame(1, $api()->putJson("/api/marketing/templates/$a", ['text' => 'Bonjour {{prenom}} !'])->assertOk()->json('campaigns_updated'));
        $this->assertSame('Bonjour {{prenom}} !', \App\Modules\Marketing\Models\Campaign::find($c)->text);
        // Retouchée à la main : elle ne suit plus le modèle
        $api()->putJson("/api/marketing/campaigns/$c", ['text' => 'Texte à part'])->assertOk();
        $this->assertSame(0, $api()->putJson("/api/marketing/templates/$a", ['text' => 'Encore'])->json('campaigns_updated'));

        // Premium : 50 modèles, aperçu gratuit, achat à 5 000 F, copie dans les modèles une fois payé
        $cat = $api()->getJson('/api/marketing/premium')->assertOk()->json();
        $this->assertCount(50, $cat['data']);
        $this->assertSame(5000.0, (float) $cat['price']);
        $this->assertStringContainsString('APERÇU', $api()->getJson('/api/marketing/premium/p_soldes/preview')->assertOk()->json('html'));
        $api()->postJson('/api/marketing/premium/p_soldes/install')->assertStatus(402);
        [, , $superToken] = $this->makeCompany('Plateforme', 'entreprise', superAdmin: true);
        $bank = $this->api($superToken)->postJson('/api/admin/payment-gateways', ['driver' => 'bank_transfer', 'label' => 'Virement'])->assertCreated()->json('id');
        $order = $api()->postJson('/api/store/orders', ['module' => 'mktpl:p_soldes', 'billing' => 'one_time', 'gateway_id' => $bank])->assertCreated()->json('order');
        $this->assertSame(5000.0, (float) $order['amount']);
        $this->assertStringContainsString('Grandes soldes', $order['module_name']);
        $this->api($superToken)->postJson('/api/admin/store/orders/'.$order['id'].'/approve')->assertOk();
        $p = collect($this->api($token)->getJson('/api/marketing/premium')->json('data'))->firstWhere('key', 'p_soldes');
        $this->assertTrue($p['owned']);
        $tpl = \App\Modules\Marketing\Models\Template::withoutGlobalScopes()->find($p['template_id']);
        $this->assertSame(['email', 'Vente', $company->id], [$tpl->channel, $tpl->category, $tpl->company_id]);
        $this->api($token)->postJson('/api/store/orders', ['module' => 'mktpl:p_soldes', 'billing' => 'one_time', 'gateway_id' => $bank])->assertStatus(422);
    }
}
