<?php

namespace Tests\Feature;

use App\Models\User;
use App\Platform\CompanyTransfer;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

/** Déménagement d'une société de la plateforme vers le serveur du client : données, fichiers, secrets, comptes. */
class TransfertSocieteTest extends TestCase
{
    public function test_export_sur_la_plateforme_puis_import_chez_le_client(): void
    {
        config(['erp.mode' => 'saas']);
        Storage::fake('public');
        Storage::fake('local');
        [$nsi, $adminN, $TN] = $this->makeCompany('NSI');
        [, , $TP] = $this->makeCompany('Autre client');
        $superP = User::create(['company_id' => DB::table('companies')->where('name', 'Autre client')->value('id'), 'name' => 'Michael', 'email' => 'michael@install.ci', 'password' => 'secret123']);
        $superP->forceFill(['is_super_admin' => true, 'must_change_password' => false])->save();
        $TS = $superP->createToken('t')->plainTextToken;

        // Données de NSI : employé, produit, facture et ses lignes, discussion, logo, secret chiffré
        $emp = User::create(['company_id' => $nsi->id, 'name' => 'Awa', 'email' => 'awa@nsi.ci', 'password' => 'secret123']);
        $pid = (string) \Illuminate\Support\Str::uuid();
        DB::table('products')->insert(['id' => $pid, 'company_id' => $nsi->id, 'name' => 'Stand SELAB', 'type' => 'service', 'unit' => 'u', 'sale_price' => 250000, 'created_at' => now(), 'updated_at' => now()]);
        $doc = (string) \Illuminate\Support\Str::uuid();
        DB::table('trade_documents')->insert(['id' => $doc, 'company_id' => $nsi->id, 'direction' => 'sale', 'type' => 'invoice', 'number' => 'FAC-001', 'date' => '2026-12-01', 'status' => 'validated', 'currency' => 'XOF', 'total' => 250000, 'created_at' => now(), 'updated_at' => now()]);
        DB::table('trade_document_lines')->insert(['id' => (string) \Illuminate\Support\Str::uuid(), 'document_id' => $doc, 'product_id' => $pid, 'description' => 'Stand SELAB', 'quantity' => 1, 'unit_price' => 250000, 'subtotal' => 250000, 'total' => 250000]);
        $conv = (string) \Illuminate\Support\Str::uuid();
        DB::table('chat_conversations')->insert(['id' => $conv, 'company_id' => $nsi->id, 'type' => 'group', 'name' => 'SELAB 2026', 'created_at' => now(), 'updated_at' => now()]);
        DB::table('chat_members')->insert(['conversation_id' => $conv, 'user_id' => $emp->id, 'role' => 'member']);
        Storage::disk('public')->put('logos/nsi.png', 'PNG-NSI');
        DB::table('companies')->where('id', $nsi->id)->update(['logo' => 'logos/nsi.png']);
        DB::table('ia_settings')->insert(['company_id' => $nsi->id, 'provider' => 'openai', 'api_key' => Crypt::encryptString('sk-secret-nsi'), 'enabled' => true]);

        // Export : super admin uniquement
        $this->api($TN)->postJson("/api/admin/companies/{$nsi->id}/export")->assertForbidden();
        $ex = $this->api($TS)->postJson("/api/admin/companies/{$nsi->id}/export")->assertOk()->json();
        $this->assertMatchesRegularExpression('#/transfer/[A-Za-z0-9]{48}$#', $ex['url']);
        $this->assertSame(1, $ex['files']);
        $token = substr($ex['url'], -48);
        $this->flushHeaders();
        $this->get('/transfer/'.$token)->assertOk();
        $this->get('/transfer/'.str_repeat('a', 48))->assertNotFound();
        $zip = CompanyTransfer::packagePath($token);
        $copy = sys_get_temp_dir().'/transfert-test.zip';
        copy($zip, $copy);
        // Le secret n'est pas lisible dans le paquet
        $this->assertStringNotContainsString('sk-secret-nsi', (string) file_get_contents($copy));

        // Serveur du client : installation neuve (une société et son administrateur), fichiers absents
        Storage::disk('public')->delete('logos/nsi.png');
        config(['erp.mode' => 'single']);
        $installId = DB::table('companies')->where('name', 'Autre client')->value('id');
        $installer = $superP->fresh();
        $mk = function () use ($copy) { $p = sys_get_temp_dir().'/t-'.uniqid().'.zip'; copy($copy, $p); return new \Illuminate\Http\UploadedFile($p, 'transfert.zip', 'application/zip', null, true); };
        $this->api($TS)->post('/api/admin/company-import', ['file' => $mk(), 'key' => base64_encode(random_bytes(32)), 'confirm' => 'REMPLACER', 'dry_run' => 1], ['Accept' => 'application/json'])
            ->assertStatus(422)->assertJsonFragment(['message' => 'Code de transfert incorrect : copiez celui affiché sur la plateforme au moment de l\'export.']);
        $man = $this->api($TS)->post('/api/admin/company-import', ['file' => $mk(), 'key' => $ex['key'], 'confirm' => 'REMPLACER', 'dry_run' => 1], ['Accept' => 'application/json'])->assertOk()->json('manifest');
        $this->assertSame(['NSI', 1], [$man['company_name'], $man['files']]);
        $this->assertArrayNotHasKey('check', $man);
        $this->api($TN)->post('/api/admin/company-import', ['file' => $mk(), 'key' => $ex['key'], 'confirm' => 'REMPLACER'], ['Accept' => 'application/json'])->assertForbidden();
        $this->assertSame(2, DB::table('companies')->count()); // rien d'importé pendant la vérification
        $t = app(CompanyTransfer::class);
        try {
            $t->import($copy, base64_encode(random_bytes(32)), $installer->id);
            $this->fail('Code de transfert faux accepté');
        } catch (\DomainException $e) {
            $this->assertStringContainsString('Code de transfert incorrect', $e->getMessage());
        }
        $this->assertTrue(DB::table('companies')->where('id', $installId)->exists()); // rien n'a bougé

        $out = $t->import($copy, $ex['key'], $installer->id);
        $this->assertSame('NSI', $out['company']);
        $this->assertSame([$nsi->id], DB::table('companies')->pluck('id')->all());
        $this->assertSame(1, DB::table('trade_document_lines')->where('document_id', $doc)->count());
        $this->assertSame('Stand SELAB', DB::table('products')->where('id', $pid)->value('name'));
        $this->assertTrue(DB::table('chat_members')->where('conversation_id', $conv)->where('user_id', $emp->id)->exists());
        $this->assertSame('PNG-NSI', Storage::disk('public')->get('logos/nsi.png'));
        $this->assertSame('sk-secret-nsi', Crypt::decryptString(DB::table('ia_settings')->where('company_id', $nsi->id)->value('api_key')));
        // Les employés gardent leur mot de passe ; l'administrateur de l'installation devient super admin de NSI
        $this->assertTrue(Hash::check('secret123', (string) DB::table('users')->where('email', 'awa@nsi.ci')->value('password')));
        $sa = DB::table('users')->where('email', $installer->email)->first();
        $this->assertSame([$nsi->id, 1], [(int) $sa->company_id, (int) $sa->is_super_admin]);
        $this->assertSame(0, (int) DB::table('users')->where('email', 'awa@nsi.ci')->value('is_super_admin'));
        // Les appareils reçoivent les fiches importées (journal de synchronisation recréé)
        $pull = $this->api($TS)->getJson('/api/sync/pull?cursor=0&limit=2000')->assertOk()->json();
        $names = collect($pull['changes']['products']['upserts'] ?? [])->pluck('name')->all();
        $this->assertContains('Stand SELAB', $names);
        $docs = collect($pull['changes']['sales_documents']['upserts'] ?? [])->pluck('number')->all();
        $this->assertContains('FAC-001', $docs);
        // Rattrapage des imports d'avant la 0.99.111 : rien n'est ajouté quand le journal existe déjà
        $before = DB::table('sync_changes')->count();
        CompanyTransfer::rebuildSyncLog($nsi->id, true);
        $this->assertSame($before, DB::table('sync_changes')->count());
        DB::table('sync_changes')->where('company_id', $nsi->id)->delete();
        $this->assertGreaterThan(1, CompanyTransfer::rebuildSyncLog($nsi->id, true));
        @unlink($copy);
    }
}
