<?php

namespace Tests\Feature;

use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class TutorialsTest extends TestCase
{
    use RefreshDatabase;

    public function test_publisher_sets_video_ids_and_every_user_reads_them(): void
    {
        [, , $admin] = $this->makeCompany('Editeur', 'entreprise', true);
        [, , $client] = $this->makeCompany('Client SARL');

        $this->api($client)->putJson('/api/admin/tutorials', ['videos' => ['26' => 'abcdefghijk']])->assertForbidden();
        $this->api($admin)->putJson('/api/admin/tutorials', ['videos' => ['26' => 'abc']])->assertStatus(422);
        $this->api($admin)->putJson('/api/admin/tutorials', [
            'videos' => ['26' => 'dQw4w9WgXcQ', '19' => 'aB3_-xYz012'],
            'playlists' => ['achats' => 'PLabcdefghij1234567890'],
        ])->assertOk();
        $this->api($admin)->putJson('/api/admin/tutorials', ['videos' => ['19' => '']])->assertOk();

        $d = $this->api($client)->getJson('/api/tutorials')->assertOk()->json('data');
        $this->assertSame(['26' => 'dQw4w9WgXcQ'], $d['videos']);
        $this->assertSame('PLabcdefghij1234567890', $d['playlists']['achats']);
    }
}
