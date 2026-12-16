<?php

namespace Tests\Feature;

use App\Models\User;
use App\Modules\Audiovisuel\Models\Version;
use Tests\TestCase;

class AudiovisuelTest extends TestCase
{
    public function test_production_du_brief_a_la_validation_client(): void
    {
        [$company, $admin, $token] = $this->makeCompany('NSI');
        \Illuminate\Support\Facades\Mail::fake();
        $api = fn () => $this->api($token);
        $api()->getJson('/api/bootstrap')->assertOk(); // droits par défaut du module
        $role = \App\Models\Role::withoutGlobalScopes()->where('company_id', $company->id)->where('name', '!=', 'Administrateur')->where('name', '!=', 'Direction')
            ->get()->first(fn ($r) => in_array('audiovisuel.use', $r->permissions ?? [], true) && ! in_array('audiovisuel.manage', $r->permissions ?? [], true));
        $this->assertNotNull($role);
        $mk = fn ($n) => User::create(['company_id' => $company->id, 'name' => $n, 'email' => \Illuminate\Support\Str::slug($n).'@nsi.ci', 'password' => 'secret123', 'role_id' => $role->id]);
        $monteur = $mk('Désiré Awotwi');
        $cadreur = $mk('Batikpa Konan');

        $meta = $api()->getJson('/api/audiovisuel/meta')->assertOk()->json('data');
        $this->assertArrayHasKey('motion3d', $meta['steps']);

        // Production : chaîne de post-production créée d'office
        $p = $api()->postJson('/api/audiovisuel/productions', ['title' => 'Parlons Élevage — épisode 12', 'kind' => 'emission', 'program' => 'Parlons Élevage',
            'client_name' => 'RTI', 'client_email' => 'prod@rti.ci', 'due_date' => now()->addDays(10)->toDateString(),
            'deliverables' => [['label' => 'Épisode 26 min', 'format' => '16:9 HD'], ['label' => 'Teaser', 'format' => '9:16']]])->assertCreated()->json('data');
        $this->assertStringStartsWith('PROD', $p['number']);
        $this->assertSame(['derush', 'edit', 'grade', 'sound', 'motion2d', 'export'], array_column($p['tasks'], 'step'));

        // Deux tournages le même jour avec le même cadreur et la même caméra : conflit signalé
        $date = now()->addDays(2)->toDateString();
        $s1 = $api()->postJson("/api/audiovisuel/productions/{$p['id']}/shoots", ['date' => $date, 'start' => '08:00', 'end' => '12:00', 'call_time' => '07:30', 'location' => 'Ferme de Bingerville',
            'crew' => [['user_id' => $cadreur->id, 'role' => 'Cadreur']], 'equipment' => [['name' => 'Sony FX6']], 'shot_list' => "Plan large ferme\nInterview éleveur"])->assertCreated()->json('data');
        $this->assertSame([], $s1['conflicts']);
        $p2 = $api()->postJson('/api/audiovisuel/productions', ['title' => 'Spot Livestock Show', 'kind' => 'spot', 'steps' => ['edit', 'motion3d']])->assertCreated()->json('data');
        $this->assertCount(2, $p2['tasks']);
        $s2 = $api()->postJson("/api/audiovisuel/productions/{$p2['id']}/shoots", ['date' => $date, 'start' => '10:00', 'location' => 'Parc des expositions',
            'crew' => [['user_id' => $cadreur->id, 'role' => 'Cadreur']], 'equipment' => [['name' => 'sony fx6']]])->assertCreated()->json('data');
        $this->assertCount(2, $s2['conflicts']);
        $this->assertDatabaseHas('app_notifications', ['user_id' => $cadreur->id, 'module' => 'audiovisuel']);

        // Le cadreur note les rushes ; il ne peut pas changer le lieu
        $ct = $cadreur->createToken('t')->plainTextToken;
        $this->api($ct)->putJson("/api/audiovisuel/shoots/{$s1['id']}", ['status' => 'done', 'rushes' => 'Disque NSI-04 / 120 Go', 'location' => 'Ailleurs'])->assertOk()
            ->assertJsonPath('data.rushes', 'Disque NSI-04 / 120 Go')->assertJsonPath('data.location', 'Ferme de Bingerville');
        $this->api($mt = $monteur->createToken('t')->plainTextToken)->putJson("/api/audiovisuel/shoots/{$s1['id']}", ['notes' => 'x'])->assertNotFound();
        $this->assertSame('post', $api()->getJson("/api/audiovisuel/productions/{$p['id']}")->json('data.status'));

        // Montage attribué au monteur, qui le fait avancer et l'envoie à vérifier
        $edit = collect($p['tasks'])->firstWhere('step', 'edit');
        $api()->putJson("/api/audiovisuel/tasks/{$edit['id']}", ['assignee_id' => $monteur->id, 'due_date' => now()->addDays(5)->toDateString()])->assertOk();
        $this->assertCount(1, $this->api($mt)->getJson('/api/audiovisuel/my-tasks')->assertOk()->json('data'));
        $this->api($mt)->getJson("/api/audiovisuel/productions/{$p['id']}")->assertOk(); // visible par sa tâche
        $this->api($mt)->getJson("/api/audiovisuel/productions/{$p2['id']}")->assertNotFound();
        $this->api($mt)->putJson("/api/audiovisuel/tasks/{$edit['id']}", ['status' => 'review', 'hours' => 6, 'assignee_id' => $cadreur->id])->assertOk()
            ->assertJsonPath('data.assignee_id', $monteur->id)->assertJsonPath('data.status', 'review');

        // Version envoyée au client, qui demande des modifications puis valide la V2
        $v1 = $api()->postJson("/api/audiovisuel/productions/{$p['id']}/versions", ['url' => 'https://youtu.be/dQw4w9WgXcQ', 'label' => 'Premier montage'])->assertCreated()->json('data');
        $sent = $api()->postJson("/api/audiovisuel/versions/{$v1['id']}/send")->assertOk()->json();
        $this->assertTrue($sent['mailed']);
        $tok = Version::withoutGlobalScopes()->find($v1['id'])->token;
        $this->get('/video/'.$tok)->assertOk()->assertSee('youtube-nocookie.com/embed/dQw4w9WgXcQ', false)->assertSee('Je valide cette version');
        $this->post('/video/'.$tok, ['decision' => 'changes', 'name' => 'Awa (RTI)', 'comment' => ''])->assertRedirect();
        $this->assertSame('sent', Version::withoutGlobalScopes()->find($v1['id'])->status);
        $this->post('/video/'.$tok, ['decision' => 'changes', 'name' => 'Awa (RTI)', 'comment' => 'À 0:42, couper le plan flou'])->assertRedirect('/video/'.$tok);
        $this->assertDatabaseHas('app_notifications', ['user_id' => $monteur->id, 'module' => 'audiovisuel', 'title' => 'Modifications demandées : Parlons Élevage — épisode 12']);
        $v2 = $api()->postJson("/api/audiovisuel/productions/{$p['id']}/versions", ['url' => 'https://vimeo.com/123456'])->assertCreated()->json('data');
        $this->assertSame(2, $v2['number']);
        $api()->postJson("/api/audiovisuel/versions/{$v2['id']}/send", ['email' => 'awa@rti.ci'])->assertOk();
        $tok2 = Version::withoutGlobalScopes()->find($v2['id'])->token;
        $this->post('/video/'.$tok2, ['decision' => 'approve', 'name' => 'Awa (RTI)'])->assertRedirect();
        $this->get('/video/'.$tok2)->assertSee('Validée par Awa (RTI)');
        $api()->deleteJson("/api/audiovisuel/versions/{$v2['id']}")->assertStatus(422);

        // Livraison, planning et charge
        $api()->putJson("/api/audiovisuel/productions/{$p['id']}", ['status' => 'delivered'])->assertOk()->assertJsonPath('data.status', 'delivered');
        $plan = $api()->getJson('/api/audiovisuel/planning')->assertOk()->json('data');
        $this->assertCount(2, $plan['shoots']);
        $load = collect($api()->getJson('/api/audiovisuel/workload')->assertOk()->json('data'))->keyBy('name');
        $this->assertSame(1, $load['Batikpa Konan']['shoots']);
        $this->api($mt)->getJson('/api/audiovisuel/workload')->assertForbidden();
        $this->api($mt)->postJson('/api/audiovisuel/productions', ['title' => 'x'])->assertForbidden();
    }
}
