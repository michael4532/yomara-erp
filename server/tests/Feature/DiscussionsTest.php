<?php

namespace Tests\Feature;

use App\Models\Role;
use App\Models\User;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

/** YoChat (discussions d'équipe) : conversations privées et groupes, messages, vocaux, fichiers, non lus, réunions Yomeet. */
class DiscussionsTest extends TestCase
{
    public function test_team_chat(): void
    {
        Storage::fake('local');
        [$company, $admin, $T] = $this->makeCompany('Selab');
        $role = Role::create(['company_id' => $company->id, 'name' => 'Équipe', 'permissions' => ['ventes.view']]);
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@selab.ci', 'password' => 'secret123', 'role_id' => $role->id]);
        $kof = User::create(['company_id' => $company->id, 'name' => 'Koffi', 'email' => 'kof@selab.ci', 'password' => 'secret123', 'role_id' => $role->id]);
        $A = $awa->createToken('t')->plainTextToken;
        $K = $kof->createToken('t')->plainTextToken;
        [, $other] = $this->makeCompany('Autre');
        $api = fn ($t) => $this->api($t);

        // Annuaire : seulement les collègues
        $people = $api($T)->getJson('/api/discussions/people')->assertOk()->json('data');
        $this->assertEqualsCanonicalizing(['Awa', 'Koffi'], array_column($people, 'name'));
        $api($T)->postJson('/api/discussions/conversations', ['type' => 'direct', 'user_id' => $other->id])->assertNotFound();

        // Conversation privée : retrouvée si on la rouvre
        $d = $api($T)->postJson('/api/discussions/conversations', ['type' => 'direct', 'user_id' => $awa->id])->assertCreated()->json('data');
        $this->assertSame('Awa', $d['name']);
        $this->assertSame($d['id'], $api($A)->postJson('/api/discussions/conversations', ['type' => 'direct', 'user_id' => $admin->id])->json('data.id'));
        $m1 = $api($T)->postJson("/api/discussions/conversations/{$d['id']}/messages", ['body' => 'Bonjour Awa, le devis est prêt ?'])->assertCreated()->json('data');
        $api($T)->postJson("/api/discussions/conversations/{$d['id']}/messages", ['body' => '   '])->assertStatus(422);
        // Accusés : envoyé (rien chez Awa) → distribué (son appli a chargé ses non-lus) → lu
        $state = fn () => $api($T)->getJson("/api/discussions/conversations/{$d['id']}/messages")->json();
        $this->assertSame([0, 0], [$state()['delivered_up_to'], $state()['read_up_to']]);
        $this->assertSame(1, $api($A)->getJson('/api/discussions/unread')->json('data.total'));
        $this->assertSame([$m1['id'], 0], [$state()['delivered_up_to'], $state()['read_up_to']]);
        $api($K)->getJson("/api/discussions/conversations/{$d['id']}/messages")->assertNotFound(); // pas membre

        // Awa lit, répond en citant, envoie un vocal
        $msgs = $api($A)->getJson("/api/discussions/conversations/{$d['id']}/messages")->assertOk()->json('data');
        $this->assertSame('Bonjour Awa, le devis est prêt ?', $msgs[0]['body']);
        $this->assertSame(0, $api($A)->getJson('/api/discussions/unread')->json('data.total'));
        $this->assertSame([$m1['id'], $m1['id']], [$state()['delivered_up_to'], $state()['read_up_to']]);
        $r = $api($A)->postJson("/api/discussions/conversations/{$d['id']}/messages", ['body' => 'Oui, envoyé.', 'reply_to' => $m1['id']])->json('data');
        $this->assertSame('Bonjour Awa, le devis est prêt ?', $r['reply_to']['text']);
        $voc = $api($A)->post("/api/discussions/conversations/{$d['id']}/messages", ['kind' => 'audio', 'duration' => 7, 'file' => UploadedFile::fake()->create('vocal.webm', 40, 'audio/webm')])->assertCreated()->json('data');
        $this->assertSame(['audio', 7], [$voc['kind'], $voc['duration']]);
        $this->flushHeaders();
        $this->get($voc['file_url'])->assertOk();
        $this->get(preg_replace('/signature=[^&]+/', 'signature=x', $voc['file_url']))->assertForbidden();
        $img = $api($A)->post("/api/discussions/conversations/{$d['id']}/messages", ['file' => UploadedFile::fake()->image('stand.jpg')])->json('data');
        $this->assertSame('image', $img['kind']);
        $api($A)->post("/api/discussions/conversations/{$d['id']}/messages", ['file' => UploadedFile::fake()->create('x.php', 1)])->assertStatus(422);
        $list = $api($T)->getJson('/api/discussions/conversations')->json('data');
        $this->assertSame(3, $list[0]['unread']);
        $this->assertSame('📷 Photo', $list[0]['last']['text']);

        // Groupe : création, ajout, recherche, filtres
        $g = $api($T)->postJson('/api/discussions/conversations', ['type' => 'group', 'name' => 'Équipe SARA', 'user_ids' => [$awa->id]])->assertCreated()->json('data');
        $api($T)->postJson("/api/discussions/conversations/{$g['id']}/members", ['user_ids' => [$kof->id]])->assertOk();
        $api($K)->postJson("/api/discussions/conversations/{$g['id']}/messages", ['body' => 'Les badges partent demain'])->assertCreated();
        $this->assertSame(['Équipe SARA'], array_column($api($A)->getJson('/api/discussions/conversations?filter=group')->json('data'), 'name'));
        $found = $api($A)->getJson("/api/discussions/conversations/{$g['id']}/messages?q=badges")->json('data');
        $this->assertCount(1, $found);
        $this->assertSame(['system', 'system', 'text'], array_column($api($A)->getJson("/api/discussions/conversations/{$g['id']}/messages")->json('data'), 'kind'));
        $api($K)->deleteJson("/api/discussions/conversations/{$g['id']}/members/{$awa->id}")->assertForbidden(); // pas administrateur
        $api($K)->deleteJson("/api/discussions/conversations/{$g['id']}/members/{$kof->id}")->assertNoContent(); // quitte
        $api($K)->getJson("/api/discussions/conversations/{$g['id']}/messages")->assertNotFound();

        // Modifier / supprimer son message
        $api($A)->putJson("/api/discussions/messages/{$m1['id']}", ['body' => 'x'])->assertNotFound();
        $api($T)->putJson("/api/discussions/messages/{$m1['id']}", ['body' => 'Bonjour Awa, le devis est prêt ? (le n° 12)'])->assertOk();
        $api($T)->deleteJson("/api/discussions/messages/{$m1['id']}")->assertNoContent();
        $this->assertTrue($api($A)->getJson("/api/discussions/conversations/{$d['id']}/messages")->json('data.0.deleted'));

        // Réunion Yomeet depuis le groupe, lien partagé, rejoindre depuis le message
        $admin->forceFill(['is_super_admin' => false])->save();
        $meet = $api($T)->postJson("/api/discussions/conversations/{$g['id']}/meet", ['title' => 'Point SARA', 'share' => true])->assertCreated()->json();
        $this->assertSame('Point SARA', $meet['data']['title']);
        $this->assertSame('meet', $meet['message']['kind']);
        $join = $api($A)->postJson("/api/discussions/messages/{$meet['message']['id']}/join")->assertOk()->json();
        $this->assertStringContainsString('/visio/'.$meet['data']['code'].'?t=', $join['url']);
        $api($A)->postJson("/api/discussions/conversations/{$g['id']}/meet", ['title' => 'x'])->assertForbidden(); // sans droit Yomeet
    }

    public function test_chacun_regle_son_profil(): void
    {
        Storage::fake('public');
        [$company, $admin, $T] = $this->makeCompany('Profil');
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@profil.ci', 'password' => 'secret123']);
        $A = $awa->createToken('t')->plainTextToken;

        $this->api($A)->putJson('/api/me/profile', ['name' => 'A'])->assertStatus(422);
        $p = $this->api($A)->putJson('/api/me/profile', ['name' => 'Awa Koné', 'job_title' => 'Chargée de clientèle', 'phone' => '+225 07 00 00 00'])->assertOk()->json('data');
        $this->assertSame('Chargée de clientèle', $p['job_title']);
        $this->api($A)->postJson('/api/me/avatar', ['photo' => UploadedFile::fake()->create('cv.pdf', 10, 'application/pdf')])->assertStatus(422);
        $p = $this->api($A)->postJson('/api/me/avatar', ['photo' => UploadedFile::fake()->image('moi.png', 900, 600)])->assertOk()->json('data');
        $this->assertNotNull($p['avatar_url']);
        $path = $awa->fresh()->avatar_path;
        Storage::disk('public')->assertExists($path);
        [$w, $h] = getimagesizefromstring(Storage::disk('public')->get($path));
        $this->assertSame([512, 512], [$w, $h]);

        // Visible des collègues dans les discussions et dans l'appli
        $people = collect($this->api($T)->getJson('/api/discussions/people')->json('data'))->keyBy('name');
        $this->assertSame('Chargée de clientèle', $people['Awa Koné']['job_title']);
        $this->assertSame($p['avatar_url'], $people['Awa Koné']['avatar_url']);
        $this->assertSame($p['avatar_url'], $this->api($A)->getJson('/api/auth/me')->json('user.avatar_url'));

        $this->api($A)->deleteJson('/api/me/avatar')->assertOk();
        Storage::disk('public')->assertMissing($path);
        $this->assertNull($awa->fresh()->avatar_path);
    }

    public function test_temps_reel_et_fond_d_ecran(): void
    {
        Storage::fake('public');
        [$company, $admin, $T] = $this->makeCompany('Live');
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@live.ci', 'password' => 'secret123']);
        $A = $awa->createToken('t')->plainTextToken;
        $d = $this->api($T)->postJson('/api/discussions/conversations', ['type' => 'direct', 'user_id' => $awa->id])->json('data');

        // Première connexion : état immédiat ; ensuite, sans changement, rien de neuf
        $l = $this->api($A)->getJson('/api/discussions/live?wait=0')->assertOk()->json();
        $this->assertTrue($l['changed']);
        $rev = $l['rev'];
        $this->assertFalse($this->api($A)->getJson("/api/discussions/live?wait=0&rev=$rev")->json('changed'));

        // Le collègue écrit : Awa le voit écrire, puis reçoit le message
        $this->api($T)->postJson("/api/discussions/conversations/{$d['id']}/typing")->assertOk();
        $l = $this->api($A)->getJson("/api/discussions/live?wait=5&rev=$rev&conv={$d['id']}")->json();
        $this->assertTrue($l['changed']);
        $this->assertSame([$admin->name], $l['typing']);
        $this->api($T)->postJson("/api/discussions/conversations/{$d['id']}/messages", ['body' => 'Tu es dispo ?'])->assertCreated();
        $l2 = $this->api($A)->getJson("/api/discussions/live?wait=5&rev={$l['rev']}&conv={$d['id']}")->json();
        $this->assertTrue($l2['changed']);
        $this->assertSame([], $l2['typing']);
        $this->assertSame(1, $l2['unread']['total']);
        // Lu par Awa : l'auteur est prévenu (« Vu »)
        $revT = $this->api($T)->getJson('/api/discussions/live?wait=0')->json('rev');
        $this->api($A)->getJson("/api/discussions/conversations/{$d['id']}/messages")->assertOk();
        $this->assertTrue($this->api($T)->getJson("/api/discussions/live?wait=5&rev=$revT")->json('changed'));

        // Fond d'écran personnel
        $this->api($A)->postJson('/api/discussions/wallpaper', ['photo' => UploadedFile::fake()->create('x.pdf', 5, 'application/pdf')])->assertStatus(422);
        $url = $this->api($A)->postJson('/api/discussions/wallpaper', ['photo' => UploadedFile::fake()->image('plage.jpg', 3000, 2000)])->assertOk()->json('url');
        $this->assertStringContainsString('chat-wallpapers/', $url);
    }

    public function test_fichiers_partages_et_archive(): void
    {
        Storage::fake('local');
        [$company, $admin, $T] = $this->makeCompany('Arch');
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@arch.ci', 'password' => 'secret123']);
        $kof = User::create(['company_id' => $company->id, 'name' => 'Koffi', 'email' => 'kof@arch.ci', 'password' => 'secret123']);
        $A = $awa->createToken('t')->plainTextToken;
        $K = $kof->createToken('t')->plainTextToken;
        $d = $this->api($T)->postJson('/api/discussions/conversations', ['type' => 'direct', 'user_id' => $awa->id])->json('data');
        $g = $this->api($T)->postJson('/api/discussions/conversations', ['type' => 'group', 'name' => 'Projet', 'user_ids' => [$kof->id]])->json('data');
        $url = "/api/discussions/conversations/{$d['id']}/messages";
        $this->api($T)->post($url, ['file' => UploadedFile::fake()->image('photo.jpg')], ['Accept' => 'application/json'])->assertCreated();
        $mp4 = tempnam(sys_get_temp_dir(), 'mp4');
        file_put_contents($mp4, "\0\0\0\x18ftypmp42\0\0\0\0mp42isom".str_repeat("\0", 64));
        $vid = $this->api($A)->post($url, ['file' => new UploadedFile($mp4, 'clip.mp4', null, null, true)], ['Accept' => 'application/json'])->assertCreated()->json('data');
        $this->assertStringStartsWith('video/', (string) $vid['mime']);
        $pdf = $this->api($A)->post($url, ['file' => UploadedFile::fake()->createWithContent('devis.pdf', "%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF")], ['Accept' => 'application/json'])->assertCreated()->json('data');
        $this->api($T)->postJson($url, ['body' => 'Le site : https://yomara.ci/offre, et le plan https://exemple.com/plan.pdf.'])->assertCreated();
        $this->api($K)->post("/api/discussions/conversations/{$g['id']}/messages", ['file' => UploadedFile::fake()->createWithContent('cr.pdf', "%PDF-1.4\n%%EOF")], ['Accept' => 'application/json'])->assertCreated();
        // SVG déguisé en PNG : refusé
        $tmp = tempnam(sys_get_temp_dir(), 'svg');
        file_put_contents($tmp, '<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>');
        $this->api($T)->post($url, ['file' => new UploadedFile($tmp, 'x.png', null, null, true)], ['Accept' => 'application/json'])->assertStatus(422);

        // Détails de la conversation : compteurs et onglets
        $r = $this->api($T)->getJson("/api/discussions/files?conv={$d['id']}&type=media&counts=1")->assertOk()->json();
        $this->assertSame(['media' => 2, 'doc' => 1, 'audio' => 0, 'link' => 1], $r['counts']);
        $this->assertEqualsCanonicalizing(['photo.jpg', 'clip.mp4'], array_column($r['data'], 'file_name'));
        $links = $this->api($T)->getJson("/api/discussions/files?conv={$d['id']}&type=link")->json('data');
        $this->assertSame(['https://yomara.ci/offre', 'https://exemple.com/plan.pdf'], array_column($links, 'url'));
        // Archive : toutes mes conversations, filtre par personne
        $docs = $this->api($T)->getJson('/api/discussions/files?type=doc')->json('data');
        $this->assertEqualsCanonicalizing(['devis.pdf', 'cr.pdf'], array_column($docs, 'file_name'));
        $this->assertEqualsCanonicalizing(['Awa', 'Projet'], array_column($docs, 'conversation'));
        $this->assertSame(['cr.pdf'], array_column($this->api($T)->getJson("/api/discussions/files?type=doc&user_id={$kof->id}")->json('data'), 'file_name'));
        // Awa ne voit pas les fichiers du groupe dont elle n'est pas membre
        $this->assertSame(['devis.pdf'], array_column($this->api($A)->getJson('/api/discussions/files?type=doc')->json('data'), 'file_name'));
        $this->api($A)->getJson("/api/discussions/files?conv={$g['id']}")->assertNotFound();

        // Vidéo et PDF s'affichent dans l'appli (pas de téléchargement forcé)
        $this->assertStringStartsWith('inline', $this->get($pdf['file_url'])->assertOk()->headers->get('Content-Disposition'));
        $this->assertSame('media', collect($r['data'])->firstWhere('file_name', 'clip.mp4')['type']);
        $this->assertNotNull($vid['file_url']);
    }

    public function test_yochat_profil_social_et_commentaire_de_fichier(): void
    {
        Storage::fake('local');
        [$company, $admin, $T] = $this->makeCompany('Selab');
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@selab.ci', 'password' => 'secret123']);
        $A = $awa->createToken('t')->plainTextToken;

        // Profil : présentation, e-mail de contact, liens sociaux nettoyés (https ajouté, WhatsApp en wa.me, réseau inconnu ignoré)
        $p = $this->api($A)->putJson('/api/me/profile', ['name' => 'Awa Koné', 'bio' => 'Commerciale terrain, Plateau',
            'contact_email' => 'awa.kone@selab.ci', 'socials' => ['linkedin' => 'linkedin.com/in/awa', 'whatsapp' => '+225 07 07 07 07 07', 'x' => '', 'myspace' => 'x.com/a', 'website' => 'javascript:alert(1)']])
            ->assertOk()->json('data');
        $this->assertSame('Commerciale terrain, Plateau', $p['bio']);
        $this->assertSame(['linkedin' => 'https://linkedin.com/in/awa', 'whatsapp' => 'https://wa.me/2250707070707'], $p['socials']);
        $this->api($A)->putJson('/api/me/profile', ['name' => 'Awa Koné', 'contact_email' => 'pas-un-email'])->assertStatus(422);
        // Les collègues voient la fiche
        $card = collect($this->api($T)->getJson('/api/discussions/people')->json('data'))->firstWhere('name', 'Awa Koné');
        $this->assertSame('awa.kone@selab.ci', $card['contact_email']);
        $this->assertArrayHasKey('linkedin', $card['socials']);

        // Fichier envoyé avec un commentaire, puis commentaire modifié et retiré
        $d = $this->api($T)->postJson('/api/discussions/conversations', ['type' => 'direct', 'user_id' => $awa->id])->json('data');
        $m = $this->api($T)->post("/api/discussions/conversations/{$d['id']}/messages", ['file' => UploadedFile::fake()->create('plan.pdf', 40, 'application/pdf'), 'body' => 'Plan du stand B12'])
            ->assertCreated()->json('data');
        $this->assertSame(['file', 'Plan du stand B12'], [$m['kind'], $m['body']]);
        $this->api($T)->putJson("/api/discussions/messages/{$m['id']}", ['body' => 'Plan du stand B12 (version finale)'])->assertOk();
        $this->api($T)->putJson("/api/discussions/messages/{$m['id']}", ['body' => ''])->assertOk();
        $last = collect($this->api($A)->getJson("/api/discussions/conversations/{$d['id']}/messages")->json('data'))->firstWhere('id', $m['id']);
        $this->assertNull($last['body']);
        $this->assertTrue($last['edited']);
        // Un message texte ne peut pas être vidé ; personne d'autre ne modifie le message
        $t = $this->api($T)->postJson("/api/discussions/conversations/{$d['id']}/messages", ['body' => 'Bonjour'])->json('data');
        $this->api($T)->putJson("/api/discussions/messages/{$t['id']}", ['body' => ''])->assertStatus(422);
        $this->api($A)->putJson("/api/discussions/messages/{$t['id']}", ['body' => 'pirate'])->assertNotFound();
    }
}
