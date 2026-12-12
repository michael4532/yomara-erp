<?php

namespace Tests\Feature;

use App\Models\Role;
use App\Models\User;
use Tests\TestCase;

/** Messagerie entre entreprises : l'administrateur choisit ses employés joignables, messages privés via le relais Yomara. */
class MessagerieEntreEntreprisesTest extends TestCase
{
    public function test_messages_prives_entre_societes_de_la_plateforme_et_installations(): void
    {
        config(['erp.mode' => 'saas']);
        [$selab, $adminS, $TS] = $this->makeCompany('Selab');
        [$nsi, $adminN, $TN] = $this->makeCompany('NSI');
        $role = Role::create(['company_id' => $selab->id, 'name' => 'Équipe', 'permissions' => ['ventes.view']]);
        $awa = User::create(['company_id' => $selab->id, 'name' => 'Awa Koné', 'email' => 'awa@selab.ci', 'password' => 'secret123', 'role_id' => $role->id, 'job_title' => 'Commerciale']);
        $awa->forceFill(['must_change_password' => false])->save();
        $TA = $awa->createToken('t')->plainTextToken;

        // Pas ouvert par l'administrateur : refusé
        $this->api($TA)->getJson('/api/discussions/external/status')->assertOk()->assertJson(['available' => true, 'enabled' => false, 'admin' => false]);
        $this->api($TA)->getJson('/api/discussions/external/people')->assertForbidden();
        $this->api($TA)->getJson('/api/discussions/external/settings')->assertForbidden();

        // Les administrateurs ouvrent la messagerie à certains employés
        $list = $this->api($TS)->getJson('/api/discussions/external/settings')->assertOk()->json('data');
        $this->assertContains('Awa Koné', array_column($list, 'name'));
        $this->api($TS)->putJson('/api/discussions/external/settings', ['user_ids' => [$awa->id, $adminN->id]])->assertOk()->assertJson(['enabled' => 1]); // pas les employés d'une autre société
        $this->api($TN)->putJson('/api/discussions/external/settings', ['user_ids' => [$adminN->id]])->assertOk();
        $this->assertFalse((bool) $adminS->fresh()->xchat);

        // Annuaire : seulement les autres entreprises
        $people = $this->api($TA)->getJson('/api/discussions/external/people')->assertOk()->json('data');
        $this->assertSame(['Admin NSI'], array_column($people, 'name'));
        $this->assertSame('NSI', $people[0]['company']);
        $this->assertSame([], $this->api($TA)->getJson('/api/discussions/external/people?q=selab')->json('data'));

        // Conversation privée, messages, non lus, lecture
        $c = $this->api($TA)->postJson('/api/discussions/external/conversations', ['member_id' => $people[0]['member_id']])->assertOk()->json('data');
        $this->assertSame($c['id'], $this->api($TA)->postJson('/api/discussions/external/conversations', ['member_id' => $people[0]['member_id']])->json('data.id'));
        $this->api($TA)->postJson("/api/discussions/external/conversations/{$c['id']}/messages", ['body' => 'Bonjour, votre devis est prêt ?'])->assertCreated();
        $this->api($TA)->postJson("/api/discussions/external/conversations/{$c['id']}/messages", ['body' => '  '])->assertStatus(422);
        $this->assertSame(1, $this->api($TN)->getJson('/api/discussions/external/status')->json('unread'));
        $nl = $this->api($TN)->getJson('/api/discussions/external/conversations')->assertOk()->json('data');
        $this->assertSame(['Awa Koné', 'Selab', 1], [$nl[0]['with']['name'], $nl[0]['with']['company'], $nl[0]['unread']]);
        $m = $this->api($TN)->getJson("/api/discussions/external/conversations/{$c['id']}/messages")->assertOk()->json('data');
        $this->assertSame([false, 'Bonjour, votre devis est prêt ?'], [$m[0]['mine'], $m[0]['body']]);
        $this->api($TN)->postJson("/api/discussions/external/conversations/{$c['id']}/messages", ['body' => 'Oui, envoyé ce matin.'])->assertCreated();
        $after = $this->api($TA)->getJson("/api/discussions/external/conversations/{$c['id']}/messages?after={$m[0]['id']}")->json('data');
        $this->assertSame(['Oui, envoyé ce matin.'], array_column($after, 'body'));
        $this->assertTrue($this->api($TA)->getJson("/api/discussions/external/conversations/{$c['id']}/messages")->json('data.0.read'));

        // Conversation d'autrui : introuvable
        $this->api($TS)->putJson('/api/discussions/external/settings', ['user_ids' => [$awa->id, $adminS->id]])->assertOk();
        $this->api($TS)->getJson("/api/discussions/external/conversations/{$c['id']}/messages")->assertStatus(422);

        // Installation chez un client (licence) : passe par le relais avec sa clé et son empreinte
        $lic = app(\App\Licensing\LicenseIssuer::class)->create($nsi, $adminN, 'Garage Akwaba', 'server');
        $fp = str_repeat('c', 64);
        $lic->forceFill(['status' => 'active', 'fingerprint' => $fp, 'activated_at' => now()])->save();
        $this->flushHeaders();
        $hub = fn (array $b, ?string $f = null) => $this->withHeaders(['X-License-Key' => $lic->key, 'X-License-Fingerprint' => $f ?? $fp])->postJson('/api/hub/xchat', $b + ['company' => 'Garage Akwaba']);
        $hub(['op' => 'list', 'me' => ['id' => 7, 'name' => 'Koffi']], str_repeat('d', 64))->assertForbidden();
        $this->postJson('/api/hub/xchat', ['op' => 'list', 'me' => ['id' => 7, 'name' => 'Koffi']])->assertForbidden();
        $hub(['op' => 'sync', 'members' => [['id' => 7, 'name' => 'Koffi Yao', 'job_title' => 'Gérant']]])->assertOk()->assertJson(['synced' => 1]);
        $dir = $hub(['op' => 'directory', 'me' => ['id' => 7, 'name' => 'Koffi Yao'], 'q' => 'awa'])->assertOk()->json('data');
        $this->assertSame([['Awa Koné', 'Selab']], array_map(fn ($p) => [$p['name'], $p['company']], $dir));
        $conv = $hub(['op' => 'open', 'me' => ['id' => 7, 'name' => 'Koffi Yao'], 'member_id' => $dir[0]['member_id']])->assertOk()->json('data');
        $hub(['op' => 'send', 'me' => ['id' => 7, 'name' => 'Koffi Yao'], 'conversation_id' => $conv['id'], 'body' => 'Bonjour Awa, ici le garage.'])->assertOk();
        $al = $this->api($TA)->getJson('/api/discussions/external/conversations')->json('data');
        $g = collect($al)->firstWhere('with.company', 'Garage Akwaba');
        $this->assertSame(['Koffi Yao', 'Bonjour Awa, ici le garage.', 1], [$g['with']['name'], $g['last_text'], $g['unread']]);

        // L'administrateur ferme l'accès : Awa n'est plus joignable
        $this->api($TS)->putJson('/api/discussions/external/settings', ['user_ids' => []])->assertOk();
        $hub(['op' => 'send', 'me' => ['id' => 7, 'name' => 'Koffi Yao'], 'conversation_id' => $conv['id'], 'body' => 'Encore là ?'])->assertStatus(422);
        $this->api($TA)->getJson('/api/discussions/external/conversations')->assertForbidden();
    }

    public function test_installation_non_reliee(): void
    {
        config(['erp.mode' => 'single']);
        [, $admin, $T] = $this->makeCompany('Solo');
        $s = $this->api($T)->getJson('/api/discussions/external/status')->assertOk()->json();
        $this->assertFalse($s['available']);
        $this->assertStringContainsString('Reliez', $s['reason']);
        $this->api($T)->putJson('/api/discussions/external/settings', ['user_ids' => [$admin->id]])->assertStatus(422);
        $this->assertFalse((bool) $admin->fresh()->xchat);
    }
}
