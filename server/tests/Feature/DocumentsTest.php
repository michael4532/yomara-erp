<?php

namespace Tests\Feature;

use App\Models\AppNotification;
use App\Models\Role;
use App\Models\User;
use App\Modules\Documents\Models\DocFile;
use App\Modules\Documents\Models\Folder;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

class DocumentsTest extends TestCase
{
    protected function pdf(string $text): string
    {
        $p = new \TCPDF;
        $p->setPrintHeader(false);
        $p->AddPage();
        $p->SetFont('dejavusans', '', 12);
        $p->Write(0, $text);

        return $p->Output('', 'S');
    }

    protected function docx(string $text): string
    {
        $path = tempnam(sys_get_temp_dir(), 'dx');
        $z = new \ZipArchive;
        $z->open($path, \ZipArchive::OVERWRITE);
        $z->addFromString('[Content_Types].xml', '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>');
        $z->addFromString('word/document.xml', '<?xml version="1.0"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>'.htmlspecialchars($text).'</w:t></w:r></w:p></w:body></w:document>');
        $z->close();
        $b = file_get_contents($path);
        unlink($path);

        return $b;
    }

    public function test_folders_access_upload_search_versions_lock_trash_shares_quota_expiry_and_signed_documents(): void
    {
        Storage::fake('local');
        [$company, $admin, $token] = $this->makeCompany('Groupe Akwaba');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/sync/pull?cursor=0')->assertOk();
        $role = fn (string $n) => Role::withoutGlobalScopes()->where('company_id', $company->id)->where('name', $n)->value('id');
        $mk = function (string $name, string $roleName) use ($company, $role) {
            $u = User::create(['company_id' => $company->id, 'name' => $name, 'email' => strtolower($name).'@akwaba.ci', 'password' => 'secret123', 'role_id' => $role($roleName)]);

            return [$u, fn () => $this->api($u->createToken('t')->plainTextToken)];
        };
        [$paul, $compta] = $mk('Paul', 'Comptable');
        [, $commercial] = $mk('Jean', 'Commercial');
        [, $magasin] = $mk('Ousmane', 'Magasinier');
        [, $caisse] = $mk('Awa', 'Caissier');
        $push = fn ($client, array $mut) => $client()->postJson('/api/sync/push', ['mutations' => array_map(fn ($m) => $m + ['id' => $this->uuid(), 'op' => 'upsert'], $mut)])->assertOk()->json('results');
        $pull = fn ($client, string $e) => $client()->getJson('/api/sync/pull?cursor=0')->assertOk()->json("changes.$e.upserts") ?? [];
        $upload = fn ($client, string $name, string $bytes, array $o = []) => $client()->post('/api/documents/files', $o + ['file' => UploadedFile::fake()->createWithContent($name, $bytes)]);

        // Dossiers : ouverts à tous par défaut ; seuls les administrateurs fixent des droits (sauf dossier privé)
        $cpt = $this->uuid();
        $push($compta, [['entity' => 'dc_folders', 'record_id' => $cpt, 'data' => ['name' => 'Comptabilité']]]);
        $this->assertSame('rejected', $push($compta, [['entity' => 'dc_folders', 'record_id' => $this->uuid(), 'data' => ['name' => 'Comptabilité']]])[0]['status']);
        $fourn = $this->uuid();
        $push($compta, [['entity' => 'dc_folders', 'record_id' => $fourn, 'data' => ['name' => 'Factures fournisseurs', 'parent_id' => $cpt]]]);
        $this->assertSame('rejected', $push($compta, [['entity' => 'dc_folders', 'record_id' => $this->uuid(), 'data' => ['name' => 'Paie', 'access' => 'roles', 'role_ids' => [$role('Comptable')]]]])[0]['status']);
        $rh = $this->uuid();
        $push($api, [['entity' => 'dc_folders', 'record_id' => $rh, 'data' => ['name' => 'RH confidentiel', 'access' => 'roles', 'role_ids' => [$role('RH / Paie')]]]]);
        $priv = $this->uuid();
        $this->assertSame('applied', $push($compta, [['entity' => 'dc_folders', 'record_id' => $priv, 'data' => ['name' => 'Mes brouillons', 'access' => 'private']]])[0]['status']);
        $this->assertSame('rejected', $push($compta, [['entity' => 'dc_folders', 'record_id' => $cpt, 'data' => ['parent_id' => $fourn]]])[0]['status']); // pas de boucle

        // Dépôt : PDF et Word indexés, types dangereux refusés, droits
        $inv = $upload($compta, 'Facture Solibra 2026-118.pdf', $this->pdf('Facture fournisseur SOLIBRA — livraison de boissons, montant 1 250 000 F CFA'),
            ['folder_id' => $fourn, 'tags' => json_encode(['facture', 'boissons']), 'description' => 'Livraison d\'octobre'])->assertCreated()->json('data');
        $this->assertSame(['pdf', 1, $paul->id, ['facture', 'boissons']], [$inv['extension'], $inv['current_version'], $inv['owner_id'], $inv['tags']]);
        $this->assertArrayNotHasKey('content_text', $inv);
        $doc = $upload($compta, 'Procédure de clôture.docx', $this->docx('Procédure de clôture mensuelle : rapprochement bancaire et inventaire'), ['folder_id' => $cpt])->assertCreated()->json('data');
        $upload($compta, 'script.php', '<?php echo 1;', ['folder_id' => $cpt])->assertStatus(422)->assertJsonFragment(['message' => 'Ce type de fichier n\'est pas autorisé.']);
        $upload($compta, 'paie.pdf', $this->pdf('Livre de paie'), ['folder_id' => $rh])->assertStatus(422);
        $upload($magasin, 'x.pdf', $this->pdf('x'), ['folder_id' => $cpt])->assertForbidden();
        $caisse()->getJson('/api/documents/usage')->assertForbidden();
        $paie = $upload($api, 'Livre de paie octobre.pdf', $this->pdf('Livre de paie — salaires nets SOLIBRA'), ['folder_id' => $rh])->assertCreated()->json('data');
        $mine = $upload($compta, 'Notes.txt', 'Brouillon de budget SOLIBRA', ['folder_id' => $priv])->assertCreated()->json('data');

        // Visibilité : le magasinier ne voit ni le dossier RH ni le dossier privé du comptable ; l'administrateur voit tout
        $this->assertEqualsCanonicalizing([$cpt, $fourn], array_column($pull($magasin, 'dc_folders'), 'id'));
        $this->assertEqualsCanonicalizing([$inv['id'], $doc['id']], array_column($pull($magasin, 'dc_files'), 'id'));
        $this->assertCount(4, $pull($api, 'dc_files'));
        $magasin()->get("/api/documents/files/{$paie['id']}/download")->assertNotFound();
        $magasin()->get("/api/documents/files/{$inv['id']}/download")->assertOk()->assertHeader('Content-Type', 'application/pdf');

        // Recherche dans le contenu (PDF et Word), limitée aux dossiers visibles
        $hits = $compta()->getJson('/api/documents/search?q=solibra')->assertOk()->json('data');
        $this->assertEqualsCanonicalizing([$inv['id'], $mine['id']], array_column($hits, 'id'));
        $this->assertSame('Comptabilité / Factures fournisseurs', collect($hits)->firstWhere('id', $inv['id'])['path']);
        $this->assertStringContainsStringIgnoringCase('SOLIBRA', collect($hits)->firstWhere('id', $inv['id'])['snippet']);
        $this->assertSame([$doc['id']], array_column($magasin()->getJson('/api/documents/search?q=rapprochement bancaire')->json('data'), 'id'));
        $this->assertSame([$inv['id']], array_column($magasin()->getJson('/api/documents/search?q=solibra')->json('data'), 'id'));
        $this->assertCount(3, $api()->getJson('/api/documents/search?q=solibra')->json('data'));
        $this->assertSame([$inv['id']], array_column($compta()->getJson('/api/documents/search?q=boissons&folder_id='.$cpt)->json('data'), 'id'));

        // Métadonnées hors ligne : renommer (extension conservée), déplacer, mots-clés, échéance ; création réservée au dépôt
        $r = $push($compta, [['entity' => 'dc_files', 'record_id' => $inv['id'], 'data' => ['name' => 'Facture Solibra octobre', 'tags' => ['facture', ' payée ', 'facture'], 'expires_at' => now()->addDays(5)->toDateString()]]])[0];
        $this->assertSame(['Facture Solibra octobre.pdf', ['facture', 'payée']], [$r['record']['name'], $r['record']['tags']]);
        $this->assertSame('rejected', $push($compta, [['entity' => 'dc_files', 'record_id' => $this->uuid(), 'data' => ['name' => 'fantôme.pdf']]])[0]['status']);
        $this->assertSame('rejected', $push($compta, [['entity' => 'dc_files', 'record_id' => $inv['id'], 'data' => ['folder_id' => $rh]]])[0]['status']);
        $this->assertSame([$inv['id']], array_column($compta()->getJson('/api/documents/search?q=payee')->json('data'), 'id'));

        // Versions : nouvelle version, ancienne téléchargeable, retour arrière
        $v2 = $compta()->post("/api/documents/files/{$inv['id']}/version", ['file' => UploadedFile::fake()->createWithContent('facture-corrigee.pdf', $this->pdf('Facture SOLIBRA corrigée : 1 180 000 F CFA')), 'comment' => 'Avoir déduit'])->assertOk()->json('data');
        $this->assertSame([2, 'Facture Solibra octobre.pdf'], [$v2['current_version'], $v2['name']]);
        $vers = $compta()->getJson("/api/documents/files/{$inv['id']}/versions")->assertOk()->json('data');
        $this->assertSame([[2, 'Avoir déduit', true, 'Paul'], [1, null, false, 'Paul']], array_map(fn ($v) => [$v['number'], $v['comment'], $v['current'], $v['user_name']], $vers));
        $this->assertSame($vers[1]['sha256'], hash('sha256', $compta()->get("/api/documents/files/{$inv['id']}/download?v=1")->streamedContent()));
        $this->assertNotSame($vers[0]['sha256'], $vers[1]['sha256']);
        $this->assertSame(3, $compta()->postJson("/api/documents/files/{$inv['id']}/versions/1/restore")->assertOk()->json('data.current_version'));
        $this->assertSame($vers[1]['sha256'], DocFile::withoutGlobalScopes()->find($inv['id'])->sha256);

        // Verrouillage par le propriétaire
        $push($compta, [['entity' => 'dc_files', 'record_id' => $inv['id'], 'data' => ['locked' => true]]]);
        $this->assertSame('rejected', $push($commercial, [['entity' => 'dc_files', 'record_id' => $inv['id'], 'data' => ['name' => 'piraté']]])[0]['status']);
        $this->assertSame('rejected', $commercial()->postJson('/api/sync/push', ['mutations' => [['id' => $this->uuid(), 'entity' => 'dc_files', 'op' => 'delete', 'record_id' => $inv['id']]]])->json('results.0.status'));
        $commercial()->post("/api/documents/files/{$inv['id']}/version", ['file' => UploadedFile::fake()->createWithContent('x.pdf', $this->pdf('x'))])->assertStatus(422);
        $push($compta, [['entity' => 'dc_files', 'record_id' => $inv['id'], 'data' => ['locked' => false]]]);

        // Corbeille : suppression, restauration, suppression définitive réservée à l'administrateur
        $del = fn ($client, string $entity, string $id) => $client()->postJson('/api/sync/push', ['mutations' => [['id' => $this->uuid(), 'entity' => $entity, 'op' => 'delete', 'record_id' => $id]]])->json('results.0');
        $this->assertSame('applied', $del($compta, 'dc_files', $doc['id'])['status']);
        $this->assertSame([$doc['id']], array_column($compta()->getJson('/api/documents/trash')->json('data'), 'id'));
        $this->assertSame([], $commercial()->getJson('/api/documents/trash')->json('data'));
        $compta()->postJson("/api/documents/files/{$doc['id']}/restore")->assertOk();
        $this->assertContains($doc['id'], array_column($pull($magasin, 'dc_files'), 'id'));
        $del($compta, 'dc_files', $doc['id']);
        $compta()->deleteJson("/api/documents/files/{$doc['id']}/purge")->assertForbidden();
        $api()->deleteJson("/api/documents/files/{$doc['id']}/purge")->assertOk();
        $this->assertNull(DocFile::withoutGlobalScopes()->withTrashed()->find($doc['id']));
        Storage::disk('local')->assertMissing('documents/'.$company->id.'/'.$doc['id']);

        // Dossier non vide supprimé : son contenu (sous-dossiers compris) part à la corbeille, restaurable à la racine
        [$tmp, $sub] = [$this->uuid(), $this->uuid()];
        $push($compta, [['entity' => 'dc_folders', 'record_id' => $tmp, 'data' => ['name' => 'Brouillons 2026']]]);
        $push($compta, [['entity' => 'dc_folders', 'record_id' => $sub, 'data' => ['name' => 'Anciens', 'parent_id' => $tmp]]]);
        $f1 = $upload($compta, 'note.pdf', $this->pdf('note'), ['folder_id' => $sub])->assertCreated()->json('data.id');
        $this->assertSame('applied', $del($compta, 'dc_folders', $tmp)['status']);
        $this->assertNull(\App\Modules\Documents\Models\Folder::find($sub));
        $this->assertContains($f1, array_column($compta()->getJson('/api/documents/trash')->json('data'), 'id'));
        $compta()->postJson("/api/documents/files/$f1/restore")->assertOk()->assertJsonPath('data.folder_id', null);

        // Lien de partage : mot de passe, nombre de téléchargements, révocation ; partage de dossier
        $sh = $compta()->postJson('/api/documents/shares', ['file_id' => $inv['id'], 'password' => 'akwaba26', 'max_downloads' => 1, 'expires_days' => 7])->assertCreated()->json('data');
        $path = parse_url($sh['url'], PHP_URL_PATH);
        $this->flushHeaders();
        $this->get($path)->assertOk()->assertSee('Document protégé')->assertDontSee('Facture Solibra');
        $this->get($path.'/telecharger/'.$inv['id'])->assertForbidden();
        $this->post($path, ['password' => 'faux'])->assertSessionHas('error');
        $this->post($path, ['password' => 'akwaba26'])->assertRedirect($path);
        $this->get($path)->assertSee('Facture Solibra octobre.pdf');
        $this->get($path.'/telecharger/'.$inv['id'])->assertOk();
        $this->get($path.'/telecharger/'.$inv['id'])->assertForbidden();
        $this->get($path)->assertSee('Lien expiré');
        // Dossier partagé : grille avec aperçu des photos, sélection et archive ZIP
        $png = $upload($compta, 'stand.png', base64_decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC'), ['folder_id' => $fourn])->assertCreated()->json('data');
        $fs = $compta()->postJson('/api/documents/shares', ['folder_id' => $fourn])->assertCreated()->json('data');
        $this->flushHeaders();
        $fp = parse_url($fs['url'], PHP_URL_PATH);
        $this->get($fp)->assertSee('Facture Solibra octobre.pdf')->assertSee('Tout télécharger')->assertSee($fp.'/apercu/'.$png['id']);
        $this->get($fp.'/apercu/'.$png['id'])->assertOk()->assertHeader('Content-Type', 'image/jpeg');
        $this->get($fp.'/apercu/'.$inv['id'])->assertNotFound();
        $zip = $this->get($fp.'/zip?f='.$png['id'].','.$inv['id'])->assertOk()->assertHeader('Content-Type', 'application/zip');
        $z = new \ZipArchive;
        $z->open($zip->baseResponse->getFile()->getPathname());
        $this->assertSame(2, $z->numFiles);
        $this->assertNotFalse($z->locateName('stand.png'));
        $z->close();
        $this->get($fp.'/zip?f=inconnu')->assertNotFound();
        $this->assertCount(1, $compta()->getJson('/api/documents/shares?folder_id='.$fourn)->json('data'));
        $compta()->deleteJson("/api/documents/shares/{$fs['id']}")->assertOk();
        $this->flushHeaders();
        $this->get(parse_url($fs['url'], PHP_URL_PATH))->assertSee('Lien expiré');
        $magasin()->postJson('/api/documents/shares', ['file_id' => $paie['id']])->assertForbidden();

        // Quota de stockage
        config(['erp.documents_quota_mb' => 1]);
        $upload($compta, 'gros.bin', str_repeat('x', 1200 * 1024), ['folder_id' => $cpt])->assertStatus(422)->assertJsonFragment(['message' => 'Espace de stockage de la société plein (1 Mo). Videz la corbeille, supprimez d\'anciennes versions ou ajoutez de l\'espace (Documents › Espace de stockage).']);
        config(['erp.documents_quota_mb' => null]);

        // En ligne (SaaS) : 2 Go partagés par toute la société, packs d'espace en plus
        config(['erp.mode' => 'saas']);
        $st = $api()->getJson('/api/documents/storage')->assertOk()->json('data');
        $this->assertSame(2 * 1073741824, $st['usage']['quota']);
        $this->assertSame([10, 20, 50, 100], array_map(fn ($p) => $p['size'] / 1073741824, $st['packs']));
        $this->assertGreaterThan(0, collect($st['people'])->firstWhere('id', $paul->id)['used']);
        $compta()->getJson('/api/documents/storage')->assertForbidden();
        \App\Models\CompanyModule::updateOrCreate(['company_id' => $company->id, 'module_key' => 'stockage_10'], ['enabled' => true]);
        $this->assertSame(12 * 1073741824, $api()->getJson('/api/documents/storage')->json('data.usage.quota'));
        config(['erp.mode' => 'single']);
        $this->assertGreaterThan(0, $compta()->getJson('/api/documents/usage')->json('data.used'));

        // Échéances et corbeille : tâche quotidienne
        $old = $upload($compta, 'Ancien.txt', 'vieux', ['folder_id' => $cpt])->json('data.id');
        $del($compta, 'dc_files', $old);
        DocFile::withoutGlobalScopes()->withTrashed()->where('id', $old)->update(['deleted_at' => now()->subDays(31)]);
        $this->artisan('erp:documents-maintenance')->assertSuccessful();
        $this->assertTrue(AppNotification::withoutGlobalScopes()->where('user_id', $paul->id)->where('title', 'Échéance dans 5 jours')->exists());
        $this->assertNull(DocFile::withoutGlobalScopes()->withTrashed()->find($old));
        $this->artisan('erp:documents-maintenance')->assertSuccessful();
        $this->assertSame(1, AppNotification::withoutGlobalScopes()->where('user_id', $paul->id)->where('title', 'Échéance dans 5 jours')->count());

        // Document signé classé automatiquement dans « Documents signés »
        $client = $api()->postJson('/api/core/partners', ['name' => 'Hôtel Ivoire', 'type' => 'customer'])->json('data.id');
        $quote = $api()->postJson('/api/ventes/documents', ['type' => 'quote', 'partner_id' => $client, 'date' => now()->toDateString(),
            'lines' => [['description' => 'Prestation', 'quantity' => 1, 'unit_price' => 100000, 'tax_rate' => 18]]])->json('data');
        $api()->postJson("/api/ventes/documents/{$quote['id']}/validate")->assertOk();
        $req = $api()->post('/api/signature/requests', ['title' => 'Devis Hôtel Ivoire', 'send' => 1, 'source_type' => 'sales_document', 'source_id' => $quote['id'],
            'signers' => json_encode([['name' => 'M. Koné']]), 'file' => UploadedFile::fake()->createWithContent('devis.pdf', $this->pdf('Devis'))])->assertCreated()->json('data');
        $this->flushHeaders();
        $im = imagecreatetruecolor(200, 80);
        imagefill($im, 0, 0, imagecolorallocate($im, 255, 255, 255));
        imageline($im, 5, 60, 190, 20, 0);
        ob_start();
        imagepng($im);
        $this->post(parse_url($req['signers'][0]['link'], PHP_URL_PATH).'/signer', ['signature' => 'data:image/png;base64,'.base64_encode(ob_get_clean()), 'agree' => 1])->assertSessionHas('ok');
        $folder = Folder::withoutGlobalScopes()->where('company_id', $company->id)->where('system_key', 'signatures')->first();
        $this->assertSame('Documents signés', $folder->name);
        $signed = DocFile::withoutGlobalScopes()->where('folder_id', $folder->id)->first();
        $this->assertSame(['devis - signé.pdf', 'signature', $req['id'], $client], [$signed->name, $signed->source_type, $signed->source_id, $signed->partner_id]);
        $this->assertNotContains($signed->id, array_column($pull($magasin, 'dc_files'), 'id'));
        $this->assertContains($signed->id, array_column($pull($commercial, 'dc_files'), 'id'));
        $this->assertSame('rejected', $del($api, 'dc_folders', $folder->id)['status']);
    }

    public function test_partage_avec_des_collegues_facon_drive(): void
    {
        Storage::fake('local');
        [$company, $admin, $token] = $this->makeCompany('Groupe Akwaba');
        $this->api($token)->getJson('/api/sync/pull?cursor=0')->assertOk();
        $role = fn (string $n) => Role::withoutGlobalScopes()->where('company_id', $company->id)->where('name', $n)->value('id');
        $mk = fn (string $n, string $r) => User::create(['company_id' => $company->id, 'name' => $n, 'email' => strtolower($n).'@akwaba.ci', 'password' => 'secret123', 'role_id' => $role($r)]);
        $paul = $mk('Paul', 'Comptable');
        $jean = $mk('Jean', 'Commercial');
        $P = fn () => $this->api($paul->createToken('t')->plainTextToken);
        $J = fn () => $this->api($jean->createToken('t')->plainTextToken);
        $files = fn ($c) => collect($c()->getJson('/api/sync/pull?cursor=0')->json('changes.dc_files.upserts') ?? []);

        // Paul range un contrat dans son dossier privé : Jean ne le voit pas
        $priv = $this->uuid();
        $P()->postJson('/api/sync/push', ['mutations' => [['id' => $this->uuid(), 'op' => 'upsert', 'entity' => 'dc_folders', 'record_id' => $priv, 'data' => ['name' => 'Mes brouillons', 'access' => 'private']]]])->assertOk();
        $f = $P()->post('/api/documents/files', ['folder_id' => $priv, 'file' => UploadedFile::fake()->createWithContent('Contrat Solibra.pdf', $this->pdf('Contrat cadre'))])->assertCreated()->json('data');
        $this->assertNull($files($J)->firstWhere('id', $f['id']));
        $J()->getJson("/api/documents/files/{$f['id']}/download")->assertNotFound();

        // Partage en lecture : Jean le reçoit, est prévenu, peut le télécharger mais pas le modifier
        $m = $P()->postJson("/api/documents/files/{$f['id']}/members", ['user_ids' => [$jean->id], 'role' => 'viewer', 'message' => 'Pour relecture'])->assertOk()->json('data');
        $this->assertSame([['Jean', 'viewer']], array_map(fn ($x) => [$x['name'], $x['role']], $m['members']));
        $this->assertSame('Paul', $m['owner']['name']);
        $mine = $files($J)->firstWhere('id', $f['id']);
        $this->assertSame(['viewer', 1], [$mine['shared_role'], $mine['shared_count']]);
        $this->assertSame(1, AppNotification::where('user_id', $jean->id)->where('ref', $f['id'])->count());
        $J()->get("/api/documents/files/{$f['id']}/download")->assertOk();
        $J()->post("/api/documents/files/{$f['id']}/version", ['file' => UploadedFile::fake()->createWithContent('Contrat Solibra.pdf', $this->pdf('v2'))])->assertStatus(422);
        $J()->postJson("/api/documents/files/{$f['id']}/members", ['user_ids' => [$admin->id], 'role' => 'viewer'])->assertForbidden();

        // Éditeur : nouvelle version permise ; retrait : le document disparaît chez Jean
        $P()->putJson("/api/documents/files/{$f['id']}/members/{$jean->id}", ['role' => 'editor'])->assertOk();
        $J()->post("/api/documents/files/{$f['id']}/version", ['file' => UploadedFile::fake()->createWithContent('Contrat Solibra.pdf', $this->pdf('v2'))])->assertOk();
        $P()->putJson("/api/documents/files/{$f['id']}/members/{$jean->id}", ['role' => 'remove'])->assertOk();
        \App\Modules\Documents\DocumentAccess::flush();
        $this->assertNull($files($J)->firstWhere('id', $f['id']));
    }

    public function test_vignettes_et_lecture_video_dans_l_application(): void
    {
        Storage::fake('local');
        [$company, $admin, $token] = $this->makeCompany('Atin Médias');
        $this->api($token)->getJson('/api/sync/pull?cursor=0')->assertOk();
        // Une image : vignette JPEG de 480 px au plus
        $img = imagecreatetruecolor(1200, 800);
        imagefill($img, 0, 0, imagecolorallocate($img, 20, 120, 200));
        ob_start();
        imagepng($img);
        $png = ob_get_clean();
        $pic = $this->api($token)->post('/api/documents/files', ['file' => UploadedFile::fake()->createWithContent('stand.png', $png)])->assertCreated()->json('data');
        $t = $this->api($token)->get("/api/documents/files/{$pic['id']}/thumb")->assertOk();
        $this->assertSame('image/jpeg', $t->headers->get('Content-Type'));
        [$w] = getimagesizefromstring($t->streamedContent());
        $this->assertSame(480, $w);

        // Une vidéo : lien signé vers le lecteur et le flux (lecture par plages d'octets)
        $mp4 = str_repeat('0123456789', 1000);
        $vid = $this->api($token)->post('/api/documents/files', ['file' => UploadedFile::fake()->createWithContent('Reportage SELAB.mp4', $mp4)])->assertCreated()->json('data');
        $links = $this->api($token)->getJson("/api/documents/files/{$vid['id']}/media")->assertOk()->json('data');
        $this->assertStringStartsWith('/api/documents/play/', $links['player']);
        $this->get($links['player'])->assertOk()->assertSee('<video', false)->assertSee('Reportage SELAB.mp4');
        $part = $this->withHeaders(['Range' => 'bytes=0-9'])->get($links['stream']);
        $part->assertStatus(206);
        $this->assertSame('video/mp4', $part->headers->get('Content-Type'));
        $this->assertSame('0123456789', $part->streamedContent());
        // Sans signature : refusé ; un PDF ne passe pas par le lecteur
        $this->get(strtok($links['stream'], '?'))->assertForbidden();
        $doc = $this->api($token)->post('/api/documents/files', ['file' => UploadedFile::fake()->createWithContent('note.pdf', $this->pdf('Note'))])->assertCreated()->json('data');
        $this->api($token)->getJson("/api/documents/files/{$doc['id']}/media")->assertStatus(422);
        $this->api($token)->get("/api/documents/files/{$doc['id']}/thumb")->assertNotFound();
    }

    public function test_note_de_consignes_sur_un_dossier(): void
    {
        [, $admin, $token] = $this->makeCompany('Atin Notes');
        $api = fn () => $this->api($token);
        $push = fn (array $data, string $id) => $api()->postJson('/api/sync/push', ['mutations' => [['id' => $this->uuid(), 'op' => 'upsert', 'entity' => 'dc_folders', 'record_id' => $id, 'data' => $data]]])->assertOk()->json('results.0');
        $api()->getJson('/api/sync/pull?cursor=0')->assertOk();
        $id = $this->uuid();
        $push(['name' => 'Vidéos SELAB'], $id);
        // Note posée : l'auteur et la date viennent du serveur (pas du client)
        $this->assertSame('applied', $push(['note' => "  Ne pas renommer les rushs.\nDéposer les montages dans « Final ».  ", 'note_by' => 'Pirate'], $id)['status']);
        $f = \App\Modules\Documents\Models\Folder::find($id);
        $this->assertSame("Ne pas renommer les rushs.\nDéposer les montages dans « Final ».", $f->note);
        $this->assertSame($admin->name, $f->note_by);
        $this->assertNotNull($f->note_at);
        $row = collect($api()->getJson('/api/sync/pull?cursor=0')->json('changes.dc_folders.upserts'))->firstWhere('id', $id);
        $this->assertSame($admin->name, $row['note_by']);
        // Renommer sans toucher la note la garde ; note vidée : auteur effacé
        $push(['name' => 'Vidéos SELAB 2027'], $id);
        $this->assertNotNull($f->fresh()->note);
        $push(['name' => 'Vidéos SELAB 2027', 'note' => ''], $id);
        $this->assertNull($f->fresh()->note);
        $this->assertNull($f->fresh()->note_by);
    }

    public function test_lien_direct_d_une_image_partagee_pour_un_modele_html(): void
    {
        Storage::fake('local');
        [, , $token] = $this->makeCompany('Atin Direct');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/sync/pull?cursor=0')->assertOk();
        $img = imagecreatetruecolor(60, 40);
        ob_start();
        imagepng($img);
        $png = ob_get_clean();
        $pic = $api()->post('/api/documents/files', ['file' => UploadedFile::fake()->createWithContent('Bannière SELAB.png', $png)])->assertCreated()->json('data');
        $sh = $api()->postJson('/api/documents/shares', ['file_id' => $pic['id']])->assertCreated()->json('data');
        $this->assertStringEndsWith('/img/'.rawurlencode('Bannière SELAB.png'), $sh['direct_url']);
        $path = parse_url($sh['direct_url'], PHP_URL_PATH);
        // L'image elle-même, affichable par un autre site ou une messagerie, plusieurs fois sans consommer de téléchargement
        for ($i = 0; $i < 3; $i++) {
            $res = $this->get($path)->assertOk();
            $this->assertSame('image/png', $res->headers->get('Content-Type'));
            $this->assertSame('cross-origin', $res->headers->get('Cross-Origin-Resource-Policy'));
            $this->assertStringStartsWith('inline', $res->headers->get('Content-Disposition'));
        }
        $this->assertSame($png, $res->streamedContent());
        $this->assertSame(0, \App\Modules\Documents\Models\DocShare::withoutGlobalScopes()->find($sh['id'])->downloads);
        // Protégé par mot de passe : pas de lien direct
        $pw = $api()->postJson('/api/documents/shares', ['file_id' => $pic['id'], 'password' => 'akwaba26'])->assertCreated()->json('data');
        $this->assertNull($pw['direct_url']);
        $this->get(parse_url($pw['url'], PHP_URL_PATH).'/img')->assertNotFound();
        // Lien révoqué : l'image ne s'affiche plus
        $api()->deleteJson("/api/documents/shares/{$sh['id']}")->assertOk();
        $this->get($path)->assertNotFound();
    }
}
