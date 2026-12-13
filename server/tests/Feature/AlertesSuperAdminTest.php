<?php

namespace Tests\Feature;

use App\Licensing\LicenseClient;
use App\Licensing\LicensePoke;
use App\Models\AppNotification;
use App\Models\User;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\File;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

/** Toutes les actions importantes préviennent les super administrateurs (notification + push + e-mail). */
class AlertesSuperAdminTest extends TestCase
{
    protected function tearDown(): void
    {
        File::delete(LicenseClient::statePath());
        \App\Support\Push::reset();
        parent::tearDown();
    }

    protected function notes(User $u, string $like)
    {
        return AppNotification::where('user_id', $u->id)->where('title', 'like', $like);
    }

    public function test_support_inscription_live_chat_et_installation(): void
    {
        config(['erp.mode' => 'saas']);
        config(['mail.default' => 'array']);
        Cache::flush();
        Http::fake(['93.184.216.34/*' => Http::response(['ok' => true])]);
        [, $root, $rootToken] = $this->makeCompany('Yomara', 'entreprise', superAdmin: true);
        $root->forceFill(['email' => 'boss@yomara.ci'])->save();
        [$company, $admin, $token] = $this->makeCompany('Awa SARL');

        // Demande d'aide d'une entreprise : notification + push + e-mail
        $id = $this->api($token)->postJson('/api/support/conversations', ['subject' => 'Facture bloquée', 'body' => 'Elle ne part pas', 'priority' => 'urgent'])->assertCreated()->json('data.id');
        $n = $this->notes($root, 'Nouvelle demande d\'aide : Awa SARL%')->first();
        $this->assertNotNull($n);
        $this->assertSame('admin_support', $n->module);
        $subjects = fn () => collect(app('mailer')->getSymfonyTransport()->messages())->map(fn ($m) => $m->getOriginalMessage()->getSubject() . ' > ' . collect($m->getOriginalMessage()->getTo())->map->getAddress()->implode(','));
        $this->assertTrue($subjects()->contains(fn ($s) => str_contains($s, 'Nouvelle demande d\'aide : Awa SARL') && str_contains($s, 'boss@yomara.ci')), $subjects()->implode(' | '));
        // Réponses de l'entreprise : push à chaque message, e-mail au plus toutes les 10 min
        $this->api($token)->postJson("/api/support/conversations/$id/messages", ['body' => 'Toujours bloqué'])->assertOk();
        $this->api($token)->postJson("/api/support/conversations/$id/messages", ['body' => 'Vous êtes là ?'])->assertOk();
        $this->assertSame(2, $this->notes($root, 'Support · Awa SARL%')->count());
        $this->assertTrue(Cache::has('admin-alert-mail:support:'.$id));
        $this->assertSame(1, $subjects()->filter(fn ($s) => str_contains($s, 'Support · Awa SARL'))->count()); // un seul e-mail pour les 2 réponses

        // Réponse de l'éditeur : l'auteur est prévenu
        $this->api($rootToken)->postJson("/api/admin/support/conversations/$id/messages", ['body' => 'Corrigé'])->assertOk();
        $this->assertTrue($this->notes($admin, 'Le support Yomara vous a répondu')->exists());

        // Nouvelle inscription depuis l'application
        $this->flushHeaders();
        $this->postJson('/api/auth/register', ['company_name' => 'Kone Distribution', 'name' => 'Kone', 'email' => 'kone@kd.ci', 'password' => 'secret123'])->assertCreated();
        $this->assertTrue($this->notes($root, 'Nouvelle inscription : Kone Distribution')->exists());

        // Live chat d'un visiteur : alerte au premier message non lu
        $tok = $this->postJson('/api/livechat', ['name' => 'Visiteur', 'email' => 'v@x.ci', 'message' => 'Bonjour, une question'])->json('token');
        if ($tok) {
            $this->assertTrue($this->notes($root, 'Live chat : Visiteur')->exists());
            $this->assertTrue(Cache::has('admin-alert-mail:livechat:'.DB::table('live_chats')->where('token', $tok)->value('id')));
        }

        // Installation chez un client : le support passe par la plateforme (licence)
        $fp = str_repeat('a', 64);
        $key = $this->postJson('/api/license/register', ['company_name' => 'NSI', 'admin_name' => 'Michael', 'email' => 'dg@nsi.ci', 'fingerprint' => $fp,
            'device' => ['name' => 'srv', 'os' => 'Linux', 'url' => 'https://93.184.216.34'], 'consent' => true])->assertOk()->json('key');
        $h = ['X-License-Key' => $key, 'X-License-Fingerprint' => $fp];
        $this->postJson('/api/hub/support/status')->assertForbidden();
        $hid = $this->withHeaders($h)->postJson('/api/hub/support/conversations', ['subject' => 'Module salons', 'body' => 'Où est Selab ?', 'author' => 'Awa', 'author_email' => 'awa@nsi.ci', 'client_user_id' => 7])
            ->assertCreated()->json('data.id');
        $this->assertTrue($this->notes($root, 'Nouvelle demande d\'aide : NSI%')->exists());
        $adm = $this->api($rootToken)->getJson("/api/admin/support/conversations/$hid")->assertOk()->json();
        $this->assertSame(['NSI', 'Awa', 'Awa'], [$adm['data']['company'], $adm['data']['user'], $adm['messages'][0]['author']]);
        $this->api($rootToken)->postJson("/api/admin/support/conversations/$hid/messages", ['body' => 'Il est activé'])->assertOk();
        LicensePoke::flush();
        Http::assertSent(fn ($req) => $req->url() === 'https://93.184.216.34/api/license/poke');
        $this->flushHeaders();
        $st = $this->withHeaders($h)->postJson('/api/hub/support/status')->assertOk()->json();
        $this->assertSame([1, 7], [$st['unread'], $st['data'][0]['client_user_id']]);
        $m = $this->withHeaders($h)->postJson("/api/hub/support/conversations/$hid")->assertOk()->json('messages');
        $this->assertSame([7, 'Support Yomara'], [$m[0]['mine_user_id'], $m[1]['author']]);
        // Une autre installation ne voit pas cette conversation
        $other = $this->postJson('/api/license/register', ['company_name' => 'Autre', 'email' => 'x@y.ci', 'fingerprint' => str_repeat('c', 64), 'device' => ['url' => 'https://93.184.216.34'], 'consent' => true])->json('key');
        $this->flushHeaders();
        $this->withHeaders(['X-License-Key' => $other, 'X-License-Fingerprint' => str_repeat('c', 64)])->postJson("/api/hub/support/conversations/$hid")->assertNotFound();
    }

    public function test_installation_client_relaie_le_support_et_previent_l_auteur(): void
    {
        config(['erp.mode' => 'single', 'erp.license_server' => 'https://erp.example.test']);
        Cache::flush();
        [$company, $admin, $token] = $this->makeCompany('NSI');
        File::ensureDirectoryExists(dirname(LicenseClient::statePath()));
        File::put(LicenseClient::statePath(), json_encode(['key' => 'YLK-TEST']));
        $sent = [];
        Http::fake(function ($req) use (&$sent, $admin) {
            $sent[] = [$req->url(), $req->data()];
            if (str_ends_with($req->url(), '/api/hub/support/status')) {
                return Http::response(['unread' => 1, 'open' => 1, 'data' => [['id' => 5, 'subject' => 'Selab', 'unread' => 1, 'client_user_id' => $admin->id, 'last_message' => 'Activé']]]);
            }

            return Http::response(['data' => ['id' => 5, 'subject' => 'Selab'], 'messages' => []], 201);
        });
        if (! LicenseClient::key()) {
            $this->markTestSkipped('État de licence non pris en compte dans ce mode de test.');
        }
        $this->api($token)->postJson('/api/support/conversations', ['subject' => 'Selab', 'body' => 'Où est le salon ?'])->assertCreated()->assertJsonPath('data.id', 5);
        $this->assertSame($admin->name, $sent[0][1]['author']);
        $this->assertSame($admin->id, $sent[0][1]['client_user_id']);
        $this->assertStringEndsWith('/api/hub/support/conversations', $sent[0][0]);
        // Aucune conversation locale : tout est chez Yomara
        $this->assertSame(0, DB::table('support_conversations')->count());
        $this->api($token)->getJson('/api/support/status')->assertJson(['unread' => 1]);

        // La plateforme signale une réponse : l'auteur est prévenu une seule fois
        \App\Http\Controllers\Api\SupportController::hubPoked();
        \App\Http\Controllers\Api\SupportController::hubPoked();
        $this->assertSame(1, AppNotification::where('user_id', $admin->id)->where('title', 'Le support Yomara vous a répondu')->count());
    }

    public function test_push_relaye_par_la_plateforme(): void
    {
        // Côté installation : pas de compte Firebase, licence présente → envoi via la plateforme
        config(['erp.mode' => 'single', 'erp.license_server' => 'https://erp.example.test', 'erp.push.fcm_service_account' => null]);
        [$company, $admin] = $this->makeCompany('NSI');
        File::ensureDirectoryExists(dirname(LicenseClient::statePath()));
        File::put(LicenseClient::statePath(), json_encode(['key' => 'YLK-TEST']));
        if (! LicenseClient::key()) {
            $this->markTestSkipped('État de licence non pris en compte dans ce mode de test.');
        }
        $this->assertTrue(\App\Support\Push::enabled());
        DB::table('push_tokens')->insert([
            ['user_id' => $admin->id, 'token' => str_repeat('a', 40), 'token_hash' => hash('sha256', 'a'), 'platform' => 'android', 'created_at' => now(), 'updated_at' => now()],
            ['user_id' => $admin->id, 'token' => str_repeat('b', 40), 'token_hash' => hash('sha256', 'b'), 'platform' => 'ios', 'created_at' => now(), 'updated_at' => now()],
        ]);
        $sent = null;
        Http::fake(function ($req) use (&$sent) {
            $sent = [$req->url(), $req->data(), $req->header('X-License-Key')[0] ?? null];

            return Http::response(['results' => ['ok', 'gone']]);
        });
        $this->assertSame(1, \App\Support\Push::toUsers([$admin->id], 'Bonjour', 'Test', ['screen' => 'support']));
        $this->assertStringEndsWith('/api/hub/push', $sent[0]);
        $this->assertSame([str_repeat('a', 40), str_repeat('b', 40)], $sent[1]['tokens']);
        $this->assertSame('YLK-TEST', $sent[2]);
        $this->assertSame(1, DB::table('push_tokens')->count()); // appareil désinstallé retiré

        // Côté plateforme : envoi avec son compte Firebase, licence obligatoire
        File::delete(LicenseClient::statePath());
        config(['erp.mode' => 'saas']);
        $got = [];
        \App\Support\Push::$sender = function ($m) use (&$got) {
            $got[] = $m;

            return str_starts_with($m['token'], 'z') ? 'gone' : 'ok';
        };
        try {
            $this->postJson('/api/hub/push', ['title' => 'x', 'tokens' => [str_repeat('a', 40)]])->assertForbidden();
            $this->makeCompany('Yomara', 'entreprise', superAdmin: true);
            $fp = str_repeat('d', 64);
            $key = $this->postJson('/api/license/register', ['company_name' => 'NSI', 'email' => 'dg@nsi.ci', 'fingerprint' => $fp, 'device' => ['url' => 'https://93.184.216.34'], 'consent' => true])->json('key');
            $this->withHeaders(['X-License-Key' => $key, 'X-License-Fingerprint' => $fp])
                ->postJson('/api/hub/push', ['title' => 'Salut', 'body' => 'Corps', 'data' => ['screen' => 'support'], 'tokens' => [str_repeat('a', 40), str_repeat('z', 40)]])
                ->assertOk()->assertJson(['results' => ['ok', 'gone']]);
            $this->assertSame(['Salut', 'support'], [$got[0]['notification']['title'], $got[0]['data']->screen ?? $got[0]['data']['screen']]);
        } finally {
            \App\Support\Push::$sender = null;
        }
    }
}
