<?php

namespace Tests\Feature;

use App\Models\AppNotification;
use App\Models\User;
use Tests\TestCase;

/** Rapports rédigés librement : modèle, rédaction, lecture, envoi (supérieur, collègue, e-mail), validation, PDF/Word. */
class RapportsRedigesTest extends TestCase
{
    public function test_rediger_lire_envoyer(): void
    {
        config(['mail.default' => 'array']);
        [$company, $admin, $token] = $this->makeCompany('NSI');
        $boss = User::create(['company_id' => $company->id, 'name' => 'Directeur', 'email' => 'dg@nsi.ci', 'password' => 'secret123', 'role_id' => $admin->role_id]);
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@nsi.ci', 'password' => 'secret123', 'role_id' => $admin->role_id]);
        $api = fn () => $this->api($token);

        // Modèle fourni : sections et tableaux du rapport hebdomadaire
        $tpls = $api()->getJson('/api/activite/doc-templates')->assertOk()->json('data');
        $this->assertSame('builtin', $tpls[0]['id']);
        $doc = $api()->postJson('/api/activite/docs', ['template_id' => 'builtin', 'subtitle' => 'SELAB — Semaine du 19 au 22 octobre 2026'])->assertCreated()->json('data');
        $this->assertSame('RAPPORT HEBDOMADAIRE', $doc['title']);
        $this->assertContains('table', array_column($doc['blocks'], 'type'));

        // Saisie libre
        $blocks = [
            ['type' => 'heading', 'text' => 'TÂCHES DE LA SEMAINE'],
            ['type' => 'bullets', 'items' => ['Formulaire Hackathon mis en ligne', 'Résolution des connexions **Outlook**']],
            ['type' => 'table', 'columns' => ['Canal', 'Personnes touchées', 'Détail'], 'rows' => [['Campagne mailing', '+1 500', 'Plus de 1 500 personnes'], ['', '', '']], 'bold_first' => true],
            ['type' => 'paragraph', 'text' => '<script>x</script>Bonne semaine'],
            ['type' => 'inconnu', 'text' => 'ignoré'],
        ];
        $doc = $api()->putJson('/api/activite/docs/'.$doc['id'], ['title' => 'RAPPORT HEBDOMADAIRE', 'subtitle' => $doc['subtitle'], 'blocks' => $blocks])->assertOk()->json('data');
        $this->assertCount(4, $doc['blocks']);
        $this->assertSame('xBonne semaine', $doc['blocks'][3]['text']);

        // PDF et Word
        $this->assertStringStartsWith('%PDF', $api()->get('/api/activite/docs/'.$doc['id'].'/file/pdf')->assertOk()->getContent());
        $word = $api()->get('/api/activite/docs/'.$doc['id'].'/file/word')->assertOk()->getContent();
        $this->assertStringContainsString('Campagne mailing', $word);
        $this->assertStringContainsString('<b>Outlook</b>', $word);

        // Envoi : supérieur (à valider), collègue, e-mail du client avec le PDF
        $r = $api()->postJson('/api/activite/docs/'.$doc['id'].'/send', ['supervisor_id' => $boss->id, 'user_ids' => [$awa->id], 'emails' => ['client@selab.ci'], 'message' => 'Rapport de la semaine'])
            ->assertOk()->json();
        $this->assertSame(['sent', 3, []], [$r['data']['status'], $r['sent'], $r['failed']]);
        $this->assertEqualsCanonicalizing(['supervisor', 'user', 'email'], array_column($r['data']['recipients'], 'kind'));
        $mails = collect(app('mailer')->getSymfonyTransport()->messages())->map(fn ($m) => $m->getOriginalMessage());
        $client = $mails->first(fn ($m) => $m->getTo()[0]->getAddress() === 'client@selab.ci');
        $this->assertNotNull($client);
        $this->assertSame('application/pdf', $client->getAttachments()[0]->getMediaType().'/'.$client->getAttachments()[0]->getMediaSubtype());
        $this->assertTrue(AppNotification::where('user_id', $awa->id)->where('title', 'like', 'Rapport reçu%')->exists());

        // Lecture par la collègue : dans « reçus », non lu puis lu ; pas de modification
        $tokAwa = $awa->createToken('t')->plainTextToken;
        $this->flushHeaders();
        $recv = $this->api($tokAwa)->getJson('/api/activite/docs?box=received')->assertOk()->json('data');
        $this->assertSame([true], array_column($recv, 'unread'));
        $this->api($tokAwa)->getJson('/api/activite/docs/'.$doc['id'])->assertOk()->assertJsonPath('data.can.edit', false);
        $this->assertSame([false], array_column($this->api($tokAwa)->getJson('/api/activite/docs?box=received')->json('data'), 'unread'));
        $this->api($tokAwa)->putJson('/api/activite/docs/'.$doc['id'], ['blocks' => []])->assertStatus(422);

        // Validation par le supérieur, demande de complément
        $tokBoss = $boss->createToken('t')->plainTextToken;
        $this->flushHeaders();
        $this->api($tokBoss)->postJson('/api/activite/docs/'.$doc['id'].'/review', ['decision' => 'returned'])->assertStatus(422);
        $this->api($tokBoss)->postJson('/api/activite/docs/'.$doc['id'].'/review', ['decision' => 'returned', 'comment' => 'Ajoute les chiffres Facebook'])->assertOk()->assertJsonPath('data.status', 'returned');
        $this->flushHeaders();
        $api()->putJson('/api/activite/docs/'.$doc['id'], ['title' => 'RAPPORT HEBDOMADAIRE', 'blocks' => $blocks])->assertOk();

        // Dupliquer pour la semaine suivante, enregistrer comme modèle
        $copy = $api()->postJson('/api/activite/docs/'.$doc['id'].'/duplicate')->assertCreated()->json('data');
        $this->assertSame('draft', $copy['status']);
        $tpls = $api()->postJson('/api/activite/doc-templates', ['name' => 'Hebdo SELAB', 'title' => 'RAPPORT HEBDOMADAIRE', 'blocks' => $blocks])->assertCreated()->json('data');
        $this->assertContains('Hebdo SELAB', array_column($tpls, 'name'));
        $api()->deleteJson('/api/activite/docs/'.$copy['id'])->assertOk();
    }
}
