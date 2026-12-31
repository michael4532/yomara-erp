<?php

namespace Tests\Feature;

use App\Models\Role;
use App\Models\User;
use Tests\TestCase;

class SalesStampsTest extends TestCase
{
    public function test_devis_cachets_signatures_corbeille_duplication_et_role_devis(): void
    {
        [$company, , $token] = $this->makeCompany('Atin Devis');
        $api = fn () => $this->api($token);
        $client = $api()->postJson('/api/core/partners', ['name' => 'SELAB', 'type' => 'customer'])->json('data.id');
        $autre = $api()->postJson('/api/core/partners', ['name' => 'NSI', 'type' => 'customer'])->json('data.id');
        $png = 'data:image/png;base64,'.base64_encode(base64_decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII='));

        // Rôle « devis » : crée devis et proformas, pas de factures ; ne valide pas
        $role = Role::withoutGlobalScopes()->create(['company_id' => $company->id, 'name' => 'Commercial devis', 'permissions' => ['ventes.view', 'ventes.quotes']]);
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@atin.ci', 'password' => 'secret123', 'role_id' => $role->id]);
        $A = fn () => $this->api($awa->createToken('t')->plainTextToken);
        $line = [['description' => 'Stand 9 m²', 'quantity' => 1, 'unit_price' => 500000, 'tax_rate' => 18]];
        $q = $A()->postJson('/api/ventes/documents', ['type' => 'quote', 'partner_id' => $client, 'date' => now()->toDateString(), 'lines' => $line])->assertCreated()->json('data.id');
        $A()->postJson('/api/ventes/documents', ['type' => 'invoice', 'partner_id' => $client, 'date' => now()->toDateString(), 'lines' => $line])->assertStatus(422);
        $A()->postJson('/api/ventes/stamps', ['name' => 'X', 'kind' => 'stamp', 'image' => $png])->assertForbidden();

        // Bibliothèque : cachet commercial et signature du directeur
        $stamp = $api()->postJson('/api/ventes/stamps', ['name' => 'Cachet commercial', 'kind' => 'stamp', 'image' => $png, 'doc_types' => ['quote', 'proforma'], 'is_default' => true])->assertCreated()->json('data.id');
        $sign = $api()->postJson('/api/ventes/stamps', ['name' => 'Signature DG', 'kind' => 'signature', 'image' => $png, 'signer_name' => 'M. Tanon', 'signer_title' => 'Directeur général'])->assertCreated()->json('data.id');
        $api()->postJson('/api/ventes/stamps', ['name' => 'Mauvais', 'kind' => 'stamp', 'image' => 'data:text/html;base64,PGI+'])->assertStatus(422);
        $this->assertCount(2, $A()->getJson('/api/ventes/stamps')->assertOk()->json('data'));
        $A()->postJson("/api/ventes/documents/$q/stamps", ['stamp_ids' => [$stamp]])->assertForbidden();

        // Validation puis cachet + signature : copie figée sur le document, historique
        $api()->postJson("/api/ventes/documents/$q/validate")->assertOk();
        $d = $api()->postJson("/api/ventes/documents/$q/stamps", ['stamp_ids' => [$stamp, $sign]])->assertOk()->json('data');
        $this->assertSame(['Cachet commercial', 'Signature DG'], array_column($d['stamps'], 'name'));
        $this->assertSame('M. Tanon', $d['stamps'][1]['signer_name']);
        $this->assertArrayNotHasKey('image', $d['stamps'][0]); // référence seulement : synchronisation légère
        $imgs = $A()->getJson('/api/ventes/stamps/images?sha[]='.$d['stamps'][0]['image_sha'])->assertOk()->json('data');
        $this->assertSame($png, $imgs[$d['stamps'][0]['image_sha']]);
        $api()->postJson("/api/ventes/documents/$q/stamps", ['stamp_ids' => [$sign]])->assertOk();
        $h = $api()->getJson('/api/ventes/stamps/history?document_id='.$q)->assertOk()->json('data');
        $this->assertSame(['removed', 'applied', 'applied'], array_column($h, 'action'));
        // Cachet réservé aux devis : refusé sur une facture
        $inv = $api()->postJson('/api/ventes/documents', ['type' => 'invoice', 'partner_id' => $client, 'date' => now()->toDateString(), 'lines' => $line])->json('data.id');
        $api()->postJson("/api/ventes/documents/$inv/stamps", ['stamp_ids' => [$stamp]])->assertStatus(422);

        // Duplication du devis validé pour une autre entreprise : nouveau brouillon, sans cachet
        $copy = $A()->postJson("/api/ventes/documents/$q/duplicate", ['partner_id' => $autre])->assertCreated()->json('data');
        $this->assertSame(['quote', 'draft', $autre, null], [$copy['type'], $copy['status'], $copy['partner_id'], $copy['stamps']]);
        $this->assertNotSame($d['reference'], $copy['reference']);
        $this->assertCount(1, $api()->getJson('/api/ventes/documents/'.$copy['id'])->json('data.lines'));
        $A()->postJson("/api/ventes/documents/$q/duplicate", ['type' => 'invoice'])->assertForbidden();

        // Corbeille : suppression d'un brouillon, puis restauration (droit de supprimer)
        $api()->deleteJson('/api/ventes/documents/'.$copy['id'])->assertOk();
        $this->assertSame([$copy['id']], array_column($api()->getJson('/api/ventes/documents-trash')->assertOk()->json('data'), 'id'));
        $A()->getJson('/api/ventes/documents-trash')->assertForbidden();
        $api()->postJson('/api/ventes/documents/'.$copy['id'].'/restore')->assertOk();
        $this->assertCount(0, $api()->getJson('/api/ventes/documents-trash')->json('data'));

        // Modèle préféré de la personne
        $this->assertSame(['sales.quote' => 'ambre'], $A()->putJson('/api/ventes/my-template', ['key' => 'sales.quote', 'template' => 'ambre'])->assertOk()->json('data'));
    }
}
