<?php

namespace Tests\Feature;

use App\Modules\Evenements\Models\Booking;
use App\Modules\Evenements\Models\Event;
use App\Modules\Evenements\Models\Hall;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

/** Plans de masse modifiables : plusieurs espaces, plan réel en fond, stands et éléments en mètres, plan public et PDF. */
class FloorPlanTest extends TestCase
{
    private function ok(array $r): array
    {
        $this->assertSame('applied', $r['status'], json_encode($r));

        return $r['record'];
    }

    public function test_halls_items_free_positions_background_public_plan_and_pdf(): void
    {
        Storage::fake('public');
        [$company, , $token] = $this->makeCompany('Selab');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/sync/pull?cursor=0')->assertOk();
        $push = fn (string $entity, array $data, ?string $id = null) => $api()->postJson('/api/sync/push', ['mutations' => [[
            'id' => $this->uuid(), 'entity' => $entity, 'op' => 'upsert', 'record_id' => $id ?? $this->uuid(), 'data' => $data,
        ]]])->assertOk()->json('results.0');
        $ev = $this->uuid();
        $this->ok($push('ev_events', ['name' => 'SARA 2026', 'start_date' => now()->addDays(10)->toDateString(), 'end_date' => now()->addDays(12)->toDateString(), 'status' => 'open',
            'public_enabled' => true, 'plan_cols' => 160, 'plan_rows' => 110, 'plan_name' => 'Plan général', 'categories' => [['name' => 'USA', 'color' => '#0B3D91'], ['name' => 'Afrique du Sud', 'color' => '#12A150']]], $ev));

        // Un espace « Salle d'exposition » de 90 × 60 m
        $hall = $this->ok($push('ev_halls', ['event_id' => $ev, 'name' => 'Salle d\'exposition', 'width' => 90, 'height' => 60, 'grid' => 0.5]));
        $this->assertSame('rejected', $push('ev_halls', ['event_id' => $ev, 'name' => 'Trop grand', 'width' => 5000, 'height' => 10])['status']);

        // Stands en mètres décimaux, rotation, un par espace
        $a1 = $this->ok($push('ev_spaces', ['event_id' => $ev, 'hall_id' => $hall['id'], 'code' => 'A01', 'category' => 'USA', 'x' => 2.5, 'y' => 3, 'w' => 3, 'h' => 2.5, 'price' => 500000]));
        $this->assertEquals([2.5, 3.0, 3.0, 2.5], [$a1['x'], $a1['y'], $a1['w'], $a1['h']]);
        $this->assertSame('rejected', $push('ev_spaces', ['event_id' => $ev, 'hall_id' => $hall['id'], 'code' => 'A02', 'x' => 4, 'y' => 4, 'w' => 3, 'h' => 3])['status']); // chevauche A01
        $this->ok($push('ev_spaces', ['event_id' => $ev, 'hall_id' => $hall['id'], 'code' => 'A02', 'x' => 5.5, 'y' => 3, 'w' => 3, 'h' => 2.5, 'category' => 'Afrique du Sud']));
        $this->ok($push('ev_spaces', ['event_id' => $ev, 'code' => 'P01', 'x' => 4, 'y' => 4, 'w' => 3, 'h' => 3])); // même place, autre espace (plan général) : accepté
        $rot = $this->ok($push('ev_spaces', ['event_id' => $ev, 'hall_id' => $hall['id'], 'code' => 'B01', 'x' => 20, 'y' => 20, 'w' => 6, 'h' => 3, 'rotation' => -30]));
        $this->assertSame(330, $rot['rotation']);
        $this->assertSame('rejected', $push('ev_spaces', ['event_id' => $ev, 'hall_id' => $hall['id'], 'code' => 'Z9', 'x' => 88, 'y' => 1, 'w' => 4, 'h' => 2])['status']); // dépasse 90 m

        // Éléments du site
        $this->ok($push('ev_plan_items', ['event_id' => $ev, 'hall_id' => $hall['id'], 'kind' => 'entree', 'x' => 40, 'y' => 57, 'w' => 6, 'h' => 3]));
        $this->ok($push('ev_plan_items', ['event_id' => $ev, 'hall_id' => $hall['id'], 'kind' => 'scene', 'label' => 'Auditorium', 'x' => 30, 'y' => 10, 'w' => 20, 'h' => 8, 'color' => '#B3261E']));
        $this->ok($push('ev_plan_items', ['event_id' => $ev, 'kind' => 'zone', 'label' => 'Parc animalier', 'x' => 30, 'y' => 10, 'w' => 35, 'h' => 20, 'rotation' => 15]));
        $this->assertSame('rejected', $push('ev_plan_items', ['event_id' => $ev, 'kind' => 'fusee', 'x' => 1, 'y' => 1])['status']);
        $this->assertSame('rejected', $push('ev_plan_items', ['event_id' => $ev, 'kind' => 'zone', 'x' => 150, 'y' => 1, 'w' => 20, 'h' => 2])['status']);

        // L'espace ne rétrécit pas sous ses stands ; un espace occupé ne se supprime pas
        $this->assertSame('rejected', $push('ev_halls', ['width' => 20], $hall['id'])['status']);
        $api()->postJson('/api/sync/push', ['mutations' => [['id' => $this->uuid(), 'entity' => 'ev_halls', 'op' => 'delete', 'record_id' => $hall['id']]]])->assertOk()->assertJsonPath('results.0.status', 'rejected');

        // Plan réel en fond (image : un PDF est converti par l'application avant l'envoi)
        $bg = $api()->post("/api/evenements/events/$ev/plan-bg", ['hall_id' => $hall['id'], 'file' => UploadedFile::fake()->image('plan.png', 1800, 1200)])->assertOk()->json();
        $this->assertSame('ev_halls', $bg['entity']);
        $this->assertNotNull($bg['data']['bg_url']);
        $main = $api()->post("/api/evenements/events/$ev/plan-bg", ['file' => UploadedFile::fake()->image('general.jpg', 1600, 1100)])->assertOk()->json();
        $this->assertSame('ev_events', $main['entity']);
        $api()->post("/api/evenements/events/$ev/plan-bg", ['file' => UploadedFile::fake()->create('plan.pdf', 100, 'application/pdf')])->assertStatus(422);

        // Plan complet : deux espaces, états, éléments
        $fp = $api()->getJson("/api/evenements/events/$ev/floor-plan")->assertOk()->json('data');
        $this->assertSame(['Plan général', 'Salle d\'exposition'], array_column($fp['halls'], 'name'));
        $this->assertSame(['A01', 'A02', 'B01'], array_column($fp['halls'][1]['spaces'], 'code'));
        $this->assertSame('#0B3D91', $fp['halls'][1]['spaces'][0]['color']);
        $this->assertSame(['Entrée', 'Auditorium'], array_column($fp['halls'][1]['items'], 'label'));

        // Exposant confirmé et publié : son nom apparaît sur le plan public, et la recherche le retrouve
        $p = $api()->postJson('/api/core/partners', ['name' => 'Cargill', 'type' => 'customer'])->json('data.id');
        $b = $this->ok($push('ev_bookings', ['event_id' => $ev, 'partner_id' => $p, 'space_ids' => [$a1['id']]]));
        $this->ok($push('ev_bookings', ['status' => 'confirmed'], $b['id']));
        Booking::find($b['id'])->forceFill(['profile_published' => true])->save();
        $tok = Event::find($ev)->public_token;
        $this->flushHeaders();
        app()->forgetInstance('tenant');
        $page = $this->get("/salon/$tok/plan")->assertOk();
        $page->assertSeeInOrder(['Trouver un exposant', 'Plan général', 'Salle d', 'Parc animalier', 'Auditorium', 'A01', 'Cargill', 'A02', 'B01'], false);
        $page->assertSee('rotate(330', false);
        $page->assertSee('data-name="cargill"', false);
        $this->get("/salon/$tok")->assertOk()->assertSee('data-hall="'.$hall['id'].'"', false)->assertSee('class="sp free"', false);

        // PDF A3 et A1 pour l'impression
        $pdf = $api()->get("/api/evenements/events/$ev/plan.pdf?format=A1")->assertOk();
        $this->assertStringStartsWith('%PDF', $pdf->getContent());
        $this->assertSame('application/pdf', $pdf->headers->get('Content-Type'));
        $api()->get("/api/evenements/events/$ev/plan.pdf?format=A3&hall_id=".$hall['id'])->assertOk();
        $this->assertCount(1, Hall::where('event_id', $ev)->get());
    }
}
