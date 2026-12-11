<?php

namespace Tests\Feature;

use App\Models\AppNotification;
use App\Modules\SitesConnectes\Models\SiteForm;
use Tests\TestCase;

class SitesConnectesTest extends TestCase
{
    private function public(): void
    {
        $this->flushHeaders();
        app()->forgetInstance('tenant');
        $this->app['auth']->forgetGuards();
    }

    public function test_connect_any_site_visits_top_pages_and_forms(): void
    {
        [$company, $admin, $token] = $this->makeCompany('Selab Fisheries');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/sync/pull?cursor=0')->assertOk();
        $api()->postJson('/api/sites_connectes/sites', ['name' => 'Site vitrine', 'domain' => 'pas un domaine'])->assertStatus(422);
        $site = $api()->postJson('/api/sites_connectes/sites', ['name' => 'Site vitrine', 'domain' => 'https://www.selab-fisheries.ci/accueil'])->assertCreated()->json('data');
        $this->assertSame('selab-fisheries.ci', $site['domain']);
        $this->assertStringContainsString('data-key="'.$site['public_key'].'"', $site['snippet']);
        $this->assertSame(48, strlen($site['secret']));
        $api()->postJson('/api/sites_connectes/sites', ['name' => 'Doublon', 'domain' => 'selab-fisheries.ci'])->assertStatus(422);

        $this->public();
        $this->get('/sc.js')->assertOk()->assertHeader('Content-Type', 'application/javascript; charset=utf-8')->assertSee('/api/sc/collect', false);
        $ua = ['User-Agent' => 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0) Mobile', 'Origin' => 'https://www.selab-fisheries.ci'];
        $srv = fn (array $h) => ['CONTENT_TYPE' => 'text/plain', 'HTTP_USER_AGENT' => $h['User-Agent'], 'HTTP_ORIGIN' => $h['Origin']];
        $hit = fn (array $d, array $h = []) => $this->call('POST', '/api/sc/collect', [], [], [], $srv($h + $ua), json_encode($d + ['k' => $site['public_key']]));
        $hit(['p' => '/', 't' => 'Accueil', 'r' => 'https://www.google.com/search?q=poisson', 'v' => 'visiteur0001', 'n' => 1])->assertNoContent();
        $hit(['p' => '/produits?x=1', 't' => 'Nos produits', 'r' => 'https://www.selab-fisheries.ci/', 'v' => 'visiteur0001']);
        $hit(['p' => '/produits', 't' => 'Nos produits', 'r' => 'https://facebook.com/', 'v' => 'visiteur0002', 'n' => 1, 'q' => '?utm_source=fb&utm_campaign=tilapia']);
        $hit(['p' => '/contact', 'v' => 'visiteur0002'], ['Origin' => 'https://pirate.com']); // autre site : ignoré
        $hit(['p' => '/contact', 'v' => 'robot0001'], ['User-Agent' => 'Googlebot/2.1']); // robot : ignoré
        $this->postJson('/api/sc/collect', ['k' => 'ys_inconnue', 'p' => '/'])->assertNoContent();

        // Formulaire du site capturé par le script : champs reconnus, mot de passe jamais gardé
        $this->call('POST', '/api/sc/form', [], [], [], $srv($ua), json_encode(['k' => $site['public_key'], 'form' => 'devis', 'page' => '/contact',
            'fields' => ['your-name' => 'Kouamé Yao', 'your-email' => 'yao@resto.ci', 'telephone' => '07 08 09 10 11', 'objet' => 'Devis tilapia', 'your-message' => '200 kg par semaine', 'password' => 'secret', 'quantite' => '200']]))->assertNoContent();
        $f = SiteForm::withoutGlobalScopes()->latest("id")->first();
        $this->assertEquals(['Kouamé Yao', 'yao@resto.ci', '07 08 09 10 11', 'Devis tilapia', '200 kg par semaine'], [$f->name, $f->email, $f->phone, $f->subject, $f->message]);
        $this->assertArrayNotHasKey('password', $f->data);
        $this->assertSame('200', $f->data['quantite']);
        $this->assertSame(1, AppNotification::withoutGlobalScopes()->where('type', 'site_form')->where('user_id', $admin->id)->count());

        // API serveur avec la clé secrète
        $this->public();
        $this->withHeaders(['Authorization' => 'Bearer mauvaise-cle-mauvaise-cle-mauvaise-cle'])->postJson('/api/sc/v1/forms', ['fields' => ['email' => 'a@b.ci']])->assertUnauthorized();
        $this->public();
        $this->withHeaders(['Authorization' => 'Bearer '.$site['secret']])->postJson('/api/sc/v1/forms', ['form' => 'newsletter', 'fields' => ['email' => 'awa@mail.ci', 'prenom' => 'Awa', 'nom' => 'Koné']])->assertCreated();
        $this->assertSame('api', SiteForm::withoutGlobalScopes()->latest('id')->first()->source);

        // Statistiques : visites, visiteurs, pages les plus vues, provenance, appareils
        $st = $api()->getJson('/api/sites_connectes/stats?site_id='.$site['id'])->assertOk()->json('data');
        $this->assertEquals([3, 2, 2, 3, 2], [$st['views'], $st['visitors'], $st['new_visitors'], $st['today'], $st['forms']]);
        $this->assertSame(['/produits', 2, 'Nos produits'], [$st['pages'][0]['label'], $st['pages'][0]['views'], $st['pages'][0]['title']]);
        $this->assertEqualsCanonicalizing(['google.com', 'facebook.com'], array_column($st['referrers'], 'label'));
        $this->assertSame('mobile', $st['devices'][0]['label']);
        $this->assertSame('tilapia', $st['campaigns'][0]['label']);
        $this->assertCount(30, $st['days']);

        $forms = $api()->getJson('/api/sites_connectes/forms?status=new')->assertOk()->json('data');
        $this->assertCount(2, $forms);
        $api()->putJson('/api/sites_connectes/forms/'.$forms[0]['id'], ['status' => 'handled'])->assertOk();
        $this->assertSame(1, $api()->getJson('/api/sites_connectes/sites')->json('data.0.forms_new'));

        // Clé secrète renouvelée : l'ancienne ne fonctionne plus ; site désactivé : plus rien n'est compté
        $new = $api()->postJson('/api/sites_connectes/sites/'.$site['id'].'/rotate')->assertOk()->json('data.secret');
        $this->assertNotSame($site['secret'], $new);
        $api()->putJson('/api/sites_connectes/sites/'.$site['id'], ['active' => false])->assertOk();
        $this->public();
        $hit(['p' => '/', 'v' => 'visiteur0003']);
        $this->assertSame(3, $api()->getJson('/api/sites_connectes/stats')->json('data.views'));
    }
}
