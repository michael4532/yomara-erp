<?php

namespace Tests\Feature;

use App\Models\Role;
use App\Models\User;
use Tests\TestCase;

/** Contacts séparés par projet et par commercial : chacun voit tous les contacts, ceux de ses projets, ou les siens. */
class ContactProjectsTest extends TestCase
{
    public function test_contacts_par_projet_et_par_commercial(): void
    {
        [$company, $admin, $T] = $this->makeCompany('Nsi');
        $this->api($T)->getJson('/api/sync/pull?cursor=0')->assertOk();
        $role = Role::withoutGlobalScopes()->where('company_id', $company->id)->where('name', 'Commercial')->value('id');
        $mk = fn (string $n) => User::create(['company_id' => $company->id, 'name' => $n, 'email' => strtolower($n).'@nsi.ci', 'password' => 'secret123', 'role_id' => $role]);
        [$jv, $fatim, $dga] = [$mk('Jv'), $mk('Fatim'), $mk('Dga')];
        $tok = fn ($u) => $u->createToken('t')->plainTextToken;
        $push = fn ($t, $entity, $id, $data) => $this->api($t)->postJson('/api/sync/push', ['mutations' => [['id' => $this->uuid(), 'op' => 'upsert', 'entity' => $entity, 'record_id' => $id, 'data' => $data]]])->json('results.0');
        $names = fn ($t) => collect($this->api($t)->getJson('/api/sync/pull?cursor=0&limit=2000')->json('changes.partners.upserts') ?? [])->pluck('name')->sort()->values()->all();

        // Les projets (créés par l'administrateur ; un commercial ne peut pas en créer)
        [$livestock, $fisheries] = [$this->uuid(), $this->uuid()];
        $this->assertSame('applied', $push($T, 'ct_projects', $livestock, ['name' => 'SELAB Livestock Show', 'color' => '#16A34A'])['status']);
        $push($T, 'ct_projects', $fisheries, ['name' => 'SELAB Fisheries']);
        $this->assertNotSame('applied', $push($tok($jv), 'ct_projects', $this->uuid(), ['name' => 'Pirate'])['status'] ?? null);

        // Équipes : Ama cheffe de projet Livestock, Jv commercial projet Livestock (ses contacts), Kof observateur.
        // Accès général : Jv, Ama, Kof et Fatim = leurs contacts (+ projets) ; Std = base standard ; DGA = tout (par défaut)
        [$ama, $kof, $std] = [$mk('Ama'), $mk('Kof'), $mk('Std')];
        foreach ([$jv, $fatim, $ama, $kof] as $u) {
            $this->api($T)->putJson("/api/users/{$u->id}/contacts-access", ['scope' => 'own'])->assertOk();
        }
        $this->api($T)->putJson("/api/users/{$std->id}/contacts-access", ['scope' => 'standard'])->assertOk();
        $this->api($tok($jv))->putJson("/api/users/{$fatim->id}/contacts-access", ['scope' => 'all'])->assertForbidden();
        $team = fn ($t, $pid, $members) => $this->api($t)->putJson("/api/contact-projects/$pid/team", ['members' => $members]);
        $team($T, $livestock, [['user_id' => $admin->id, 'role' => 'manager'], ['user_id' => $ama->id, 'role' => 'manager'],
            ['user_id' => $jv->id, 'role' => 'sales'], ['user_id' => $kof->id, 'role' => 'viewer']])->assertOk();
        $this->assertCount(4, $this->api($tok($ama))->getJson("/api/contact-projects/$livestock/team")->assertOk()->json('data.members'));
        $team($tok($jv), $livestock, [])->assertForbidden(); // un commercial ne règle pas l'équipe
        $team($tok($fatim), $livestock, [])->assertForbidden();
        $this->api($tok($fatim))->getJson("/api/contact-projects/$livestock/team")->assertForbidden();

        // Contacts
        $push($T, 'partners', $this->uuid(), ['name' => 'Ferme Moderne', 'type' => 'prospect', 'project_ids' => [$livestock]]);
        $push($T, 'partners', $this->uuid(), ['name' => 'Pêcherie Sassandra', 'type' => 'prospect', 'project_ids' => [$fisheries]]);
        $push($T, 'partners', $this->uuid(), ['name' => 'Ancien client', 'type' => 'customer']);
        $fat = $this->uuid();
        $this->assertSame('applied', $push($tok($fatim), 'partners', $fat, ['name' => 'Contact de Fatim', 'type' => 'prospect'])['status']);
        $this->assertSame($fatim->id, \App\Modules\Core\Models\Partner::find($fat)->salesperson_id); // le contact créé est à elle
        $this->assertSame([], (array) \App\Modules\Core\Models\Partner::find($fat)->project_ids); // sans projet : base standard

        $this->assertSame(['Ferme Moderne'], $names($tok($ama)));   // cheffe de projet : tous les contacts du projet
        $this->assertSame(['Ferme Moderne'], $names($tok($kof)));   // observateur : idem, en lecture
        $this->assertSame([], $names($tok($jv)));                   // commercial projet : ses contacts seulement
        $this->assertSame(['Contact de Fatim'], $names($tok($fatim)));
        $this->assertSame(['Ancien client', 'Contact de Fatim'], $names($tok($std))); // base standard
        $this->assertCount(4, $names($tok($dga)));
        $this->assertCount(4, $names($T));

        // Jv enregistre un client lié au projet ; un autre sans projet va dans la base standard
        $new = $this->uuid();
        $this->assertSame('applied', $push($tok($jv), 'partners', $new, ['name' => 'Élevage Kanga', 'type' => 'prospect', 'project_ids' => [$livestock]])['status']);
        $push($tok($jv), 'partners', $this->uuid(), ['name' => 'Boucherie Jv', 'type' => 'prospect']);
        $this->assertSame(['Boucherie Jv', 'Élevage Kanga'], $names($tok($jv)));
        $this->assertContains('Élevage Kanga', $names($tok($ama)));   // la cheffe voit le client du commercial
        $this->assertNotContains('Boucherie Jv', $names($tok($ama)));
        $this->assertNotSame('applied', $push($tok($jv), 'partners', $fat, ['name' => 'Modifié'])['status']);
        $this->assertNotSame('applied', $push($tok($jv), 'partners', $new, ['project_ids' => [$livestock, $fisheries]])['status']);
        // L'observateur ne modifie pas
        $fermeId = \App\Modules\Core\Models\Partner::where('name', 'Ferme Moderne')->value('id');
        $this->assertStringContainsString('observateur', $push($tok($kof), 'partners', $fermeId, ['name' => 'X'])['message'] ?? '');
        // Les droits du projet ouvrent les écrans utiles, limités au projet
        $this->assertTrue(User::find($kof->id)->hasPermission('evenements.view'));
        $this->assertTrue(User::find($ama->id)->hasPermission('evenements.lead'));

        // Ventes : rangées dans le projet du client (chiffre d'affaires séparé par projet)
        $sale = $this->uuid();
        $r = $push($T, 'sales_documents', $sale, ['type' => 'invoice', 'partner_id' => $new, 'date' => now()->toDateString(),
            'lines' => [['description' => 'Stand Livestock', 'quantity' => 1, 'unit_price' => 250000]]]);
        $this->assertSame('applied', $r['status'], json_encode($r));
        $this->assertSame($livestock, \Illuminate\Support\Facades\DB::table('trade_documents')->where('id', $sale)->value('ct_project_id'));
        // Choix explicite conservé, et modifiable
        $this->assertSame('applied', $push($T, 'sales_documents', $sale, ['ct_project_id' => $fisheries])['status']);
        $this->assertSame($fisheries, \Illuminate\Support\Facades\DB::table('trade_documents')->where('id', $sale)->value('ct_project_id'));
        // Client rangé plus tard dans un projet : ses ventes sans projet suivent
        $old = \App\Modules\Core\Models\Partner::where('name', 'Ancien client')->value('id');
        $sale2 = $this->uuid();
        $push($T, 'sales_documents', $sale2, ['type' => 'invoice', 'partner_id' => $old, 'date' => now()->toDateString(), 'lines' => [['description' => 'X', 'quantity' => 1, 'unit_price' => 1000]]]);
        $this->assertNull(\Illuminate\Support\Facades\DB::table('trade_documents')->where('id', $sale2)->value('ct_project_id'));
        $push($T, 'partners', $old, ['project_ids' => [$fisheries]]);
        $this->assertSame($fisheries, \Illuminate\Support\Facades\DB::table('trade_documents')->where('id', $sale2)->value('ct_project_id'));

        // Ventes visibles : Jv (projet Livestock) ne voit pas la vente rangée dans Fisheries ; la DGA voit tout
        $saleIds = fn ($t) => collect($this->api($t)->getJson('/api/sync/pull?cursor=0&limit=2000')->json('changes.sales_documents.upserts') ?? [])->pluck('id')->all();
        $s3 = $this->uuid();
        $push($T, 'sales_documents', $s3, ['type' => 'invoice', 'partner_id' => $new, 'date' => now()->toDateString(), 'lines' => [['description' => 'Sponsor', 'quantity' => 1, 'unit_price' => 500000]]]);
        $this->assertContains($s3, $saleIds($tok($jv)));
        $this->assertContains($sale, $saleIds($tok($jv))); // vente rangée dans Fisheries, mais c'est son client
        $peche = $this->uuid();
        $push($T, 'sales_documents', $peche, ['type' => 'invoice', 'partner_id' => \App\Modules\Core\Models\Partner::where('name', 'Pêcherie Sassandra')->value('id'),
            'date' => now()->toDateString(), 'lines' => [['description' => 'Stand pêche', 'quantity' => 1, 'unit_price' => 300000]]]);
        $this->assertNotContains($peche, $saleIds($tok($jv)));
        $this->assertContains($peche, $saleIds($tok($dga)));

        // DGA : tous les contacts sauf ceux de Fisheries
        $this->api($T)->putJson("/api/users/{$dga->id}/contacts-access", ['scope' => 'all', 'project_ids' => [], 'excluded_project_ids' => [$fisheries]])->assertOk();
        $this->assertNotContains('Pêcherie Sassandra', $names($tok($dga)));
        $this->assertContains('Ferme Moderne', $names($tok($dga)));
        $this->assertNotContains($peche, $saleIds($tok($dga)));

        // La cheffe de projet voit tout le chiffre d'affaires de Livestock (vente de Jv comprise), pas celui de Fisheries
        $this->assertContains($s3, $saleIds($tok($ama)));
        $this->assertNotContains($peche, $saleIds($tok($ama)));

        // Projet terminé : plus de nouveaux contacts ni de ventes dedans
        $push($T, 'ct_projects', $fisheries, ['active' => false]);
        $this->assertStringContainsString('terminé', $push($T, 'partners', $this->uuid(), ['name' => 'Tard', 'project_ids' => [$fisheries]])['message'] ?? '');

        // Un contact précis masqué à Jv
        $ferme = \App\Modules\Core\Models\Partner::where('name', 'Ferme Moderne')->value('id');
        $this->assertSame('applied', $push($T, 'partners', $ferme, ['hidden_user_ids' => [$jv->id]])['status']);
        $this->assertNotContains('Ferme Moderne', $names($tok($jv)));
        $this->assertContains('Élevage Kanga', $names($tok($jv)));
    }
}
