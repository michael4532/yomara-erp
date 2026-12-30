<?php

namespace Tests\Feature;

use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

class ChunkedUploadTest extends TestCase
{
    public function test_gros_fichier_envoye_par_morceaux_avec_reprise(): void
    {
        Storage::fake('local');
        [, , $token] = $this->makeCompany('Atin Video');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/sync/pull?cursor=0')->assertOk();
        $size = 41 * 1048576 + 123;
        $data = random_bytes(1024) ;
        $data = str_repeat($data, intdiv($size, 1024)).substr($data, 0, $size % 1024);
        $init = $api()->postJson('/api/documents/uploads', ['name' => 'Recap EXPO.mp4', 'size' => $size])->assertCreated()->json();
        $chunk = $init['chunk'];
        $send = fn (int $off) => $api()->post('/api/documents/uploads/'.$init['id'], ['offset' => $off, 'chunk' => UploadedFile::fake()->createWithContent('c', substr($data, $off, $chunk))]);
        // Trop tôt : il manque un morceau
        $send($chunk)->assertStatus(409)->assertJson(['received' => 0]);
        $api()->postJson('/api/documents/uploads/'.$init['id'].'/complete')->assertStatus(409);
        $off = 0;
        while ($off < $size) {
            $off = $send($off)->assertOk()->json('received');
            if ($off === 2 * $chunk) {
                // Coupure : le même morceau renvoyé ne double rien
                $this->assertSame(2 * $chunk, $send($chunk)->assertOk()->json('received'));
            }
        }
        $f = $api()->postJson('/api/documents/uploads/'.$init['id'].'/complete')->assertCreated()->json('data');
        $this->assertSame([$size, 'mp4', hash('sha256', $data)], [$f['size'], $f['extension'], $f['sha256']]);
        $this->assertSame($data, $api()->get('/api/documents/files/'.$f['id'].'/download')->streamedContent());
        // Au-delà du plafond, ou un envoi d'un autre utilisateur : refusé
        $api()->postJson('/api/documents/uploads', ['name' => 'enorme.mov', 'size' => 3 * 1024 * 1048576])->assertStatus(422);
        [, , $other] = $this->makeCompany('Autre');
        $this->api($other)->postJson('/api/documents/uploads/'.$init['id'].'/complete')->assertNotFound();
    }

    public function test_video_yochat_par_morceaux(): void
    {
        Storage::fake('local');
        [$company, $admin, $token] = $this->makeCompany('Atin Chat');
        $api = fn () => $this->api($token);
        $bob = \App\Models\User::create(['company_id' => $company->id, 'name' => 'Bob', 'email' => 'bob@atin.ci', 'password' => 'secret123', 'role_id' => $admin->role_id]);
        $conv = $api()->postJson('/api/discussions/conversations', ['type' => 'direct', 'user_id' => $bob->id])->assertSuccessful()->json('data.id');
        $size = 9 * 1048576 + 7;
        $data = str_repeat('V', $size);
        $init = $api()->postJson("/api/discussions/conversations/$conv/uploads", ['name' => 'Recap FISHERIES EXPO_4.mp4', 'size' => $size, 'body' => 'La vidéo'])->assertCreated()->json();
        for ($o = 0; $o < $size; ) {
            $o = $api()->post('/api/discussions/uploads/'.$init['id'], ['offset' => $o, 'chunk' => UploadedFile::fake()->createWithContent('c', substr($data, $o, $init['chunk']))])->assertOk()->json('received');
        }
        $m = $api()->postJson('/api/discussions/uploads/'.$init['id'].'/complete')->assertCreated()->json('data');
        $this->assertSame(['file', 'Recap FISHERIES EXPO_4.mp4', $size, 'La vidéo'], [$m['kind'], $m['file_name'], $m['file_size'], $m['body']]);
        $api()->postJson("/api/discussions/conversations/$conv/uploads", ['name' => 'x.mp4', 'size' => 3 * 1024 * 1048576])->assertStatus(422);
    }
}
