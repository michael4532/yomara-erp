<?php

namespace Tests\Feature;

use Tests\TestCase;

class CrmPipelinesTest extends TestCase
{
    public function test_plusieurs_pipelines_avec_leurs_etapes(): void
    {
        [, $admin, $token] = $this->makeCompany('NSI');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/bootstrap')->assertOk();

        // Le pipeline principal existe avec les étapes classiques
        $pipes = $api()->getJson('/api/crm/pipelines')->assertOk()->json('data');
        $this->assertCount(1, $pipes);
        $main = $pipes[0];
        $this->assertTrue($main['is_default']);
        $stages = collect($api()->getJson('/api/crm/stages')->json('data'));
        $this->assertCount(6, $stages->where('pipeline_id', $main['id']));

        // Pipeline « Livestock Show » créé hors ligne avec le modèle salon et son équipe
        $ls = $this->uuid();
        $api()->postJson('/api/sync/push', ['mutations' => [
            ['id' => $this->uuid(), 'entity' => 'crm_pipelines', 'op' => 'upsert', 'record_id' => $ls, 'data' => ['name' => 'Livestock Show — exposants', 'template' => 'salon', 'member_ids' => [$admin->id], 'color' => '#12A150']],
        ]])->assertOk();
        $lsStages = collect($api()->getJson('/api/crm/stages')->json('data'))->where('pipeline_id', $ls)->sortBy('sequence')->values();
        $this->assertSame(['Contact', 'Intéressé', 'Option posée', 'Contrat envoyé', 'Acompte reçu', 'Stand confirmé', 'Perdu'], $lsStages->pluck('name')->all());
        $pull = $api()->getJson('/api/sync/pull?cursor=0')->assertOk()->json('changes');
        $this->assertCount(2, $pull['crm_pipelines']['upserts']);

        // Opportunité créée dans un pipeline : première étape de ce pipeline
        $l = $api()->postJson('/api/crm/leads', ['title' => 'Stand Aqua CI', 'pipeline_id' => $ls, 'expected_revenue' => 1500000])->assertCreated()->json('data');
        $this->assertSame($lsStages[0]['id'], $l['stage_id']);
        // Sans pipeline : pipeline par défaut
        $l2 = $api()->postJson('/api/crm/leads', ['title' => 'Site web'])->assertCreated()->json('data');
        $this->assertSame($main['id'], $l2['pipeline_id']);

        // Étape d'un autre pipeline : l'opportunité suit son étape
        $opt = $lsStages->firstWhere('name', 'Option posée');
        $l2 = $api()->putJson('/api/crm/leads/'.$l2['id'], ['stage_id' => $opt['id']])->assertOk()->json('data');
        $this->assertSame([$ls, 50], [$l2['pipeline_id'], $l2['probability']]);
        // Changement de pipeline seul : première étape du nouveau pipeline
        $l2 = $api()->putJson('/api/crm/leads/'.$l2['id'], ['pipeline_id' => $main['id']])->assertOk()->json('data');
        $this->assertSame('Nouveau', $stages->firstWhere('id', $l2['stage_id'])['name']);
        // Gagné dans le pipeline salon
        $api()->putJson('/api/crm/leads/'.$l['id'], ['stage_id' => $lsStages->firstWhere('name', 'Stand confirmé')['id']])->assertOk()->assertJsonPath('data.status', 'won');

        // Statistiques par pipeline
        $st = $api()->getJson('/api/crm/stats?pipeline_id='.$ls)->assertOk()->json();
        $this->assertCount(7, $st['pipeline']);

        // Règles : dernière étape « perdu » du pipeline, pipeline non vide, pipeline par défaut
        $api()->deleteJson('/api/crm/stages/'.$lsStages->firstWhere('name', 'Perdu')['id'])->assertStatus(422);
        $api()->deleteJson('/api/crm/pipelines/'.$ls)->assertStatus(422);
        $api()->deleteJson('/api/crm/pipelines/'.$main['id'])->assertStatus(422);
        // Pipeline par défaut changé : un seul reste par défaut
        $api()->putJson('/api/crm/pipelines/'.$ls, ['is_default' => true])->assertOk();
        $this->assertSame([$ls], collect($api()->getJson('/api/crm/pipelines')->json('data'))->where('is_default', true)->pluck('id')->values()->all());

        // Pipeline vide supprimé avec ses étapes
        $tmp = $api()->postJson('/api/crm/pipelines', ['name' => 'Test', 'template' => 'projet'])->assertCreated()->json('data');
        $api()->deleteJson('/api/crm/pipelines/'.$tmp['id'])->assertOk();
        $this->assertCount(0, collect($api()->getJson('/api/crm/stages')->json('data'))->where('pipeline_id', $tmp['id']));
    }
}
