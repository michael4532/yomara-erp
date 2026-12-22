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

        // Périmètres : Jv = Livestock, Fatim = ses contacts seulement, DGA = tout (par défaut)
        $this->api($T)->putJson("/api/users/{$jv->id}/contacts-access", ['scope' => 'projects', 'project_ids' => [$livestock]])->assertOk()->assertJsonPath('data.contact_scope', 'projects');
        $this->api($T)->putJson("/api/users/{$fatim->id}/contacts-access", ['scope' => 'own', 'project_ids' => []])->assertOk();
        $this->api($T)->putJson("/api/users/{$jv->id}/contacts-access", ['scope' => 'projects', 'project_ids' => []])->assertStatus(422);
        $this->api($tok($jv))->putJson("/api/users/{$fatim->id}/contacts-access", ['scope' => 'all', 'project_ids' => []])->assertForbidden();

        // Contacts
        $push($T, 'partners', $this->uuid(), ['name' => 'Ferme Moderne', 'type' => 'prospect', 'project_ids' => [$livestock]]);
        $push($T, 'partners', $this->uuid(), ['name' => 'Pêcherie Sassandra', 'type' => 'prospect', 'project_ids' => [$fisheries]]);
        $push($T, 'partners', $this->uuid(), ['name' => 'Ancien client', 'type' => 'customer']);
        $fat = $this->uuid();
        $this->assertSame('applied', $push($tok($fatim), 'partners', $fat, ['name' => 'Contact de Fatim', 'type' => 'prospect'])['status']);
        $this->assertSame($fatim->id, \App\Modules\Core\Models\Partner::find($fat)->salesperson_id); // le contact créé est à elle

        $this->assertSame(['Ferme Moderne'], $names($tok($jv)));
        $this->assertSame(['Contact de Fatim'], $names($tok($fatim)));
        $this->assertCount(4, $names($tok($dga)));
        $this->assertCount(4, $names($T));

        // Jv crée un contact : rangé d'office dans Livestock ; il ne peut ni toucher aux contacts de Fatim, ni ranger dans Fisheries
        $new = $this->uuid();
        $push($tok($jv), 'partners', $new, ['name' => 'Élevage Kanga', 'type' => 'prospect']);
        $this->assertSame([$livestock], \App\Modules\Core\Models\Partner::find($new)->project_ids);
        $this->assertNotSame('applied', $push($tok($jv), 'partners', $fat, ['name' => 'Modifié'])['status']);
        $this->assertNotSame('applied', $push($tok($jv), 'partners', $new, ['project_ids' => [$livestock, $fisheries]])['status']);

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

        // Un contact précis masqué à Jv
        $ferme = \App\Modules\Core\Models\Partner::where('name', 'Ferme Moderne')->value('id');
        $this->assertSame('applied', $push($T, 'partners', $ferme, ['hidden_user_ids' => [$jv->id]])['status']);
        $this->assertNotContains('Ferme Moderne', $names($tok($jv)));
        $this->assertContains('Élevage Kanga', $names($tok($jv)));
    }
}
