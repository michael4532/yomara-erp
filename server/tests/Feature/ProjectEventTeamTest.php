<?php

namespace Tests\Feature;

use App\Models\Role;
use App\Models\User;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

/** Salon rattaché à un projet : la cheffe de projet le règle, ses commerciaux vendent les stands, les autres ne voient rien. */
class ProjectEventTeamTest extends TestCase
{
    public function test_salon_du_projet_gere_par_son_equipe(): void
    {
        [$company, $admin, $T] = $this->makeCompany('Nsi Salon');
        $this->api($T)->getJson('/api/sync/pull?cursor=0')->assertOk();
        $role = Role::withoutGlobalScopes()->where('company_id', $company->id)->where('name', 'Commercial')->value('id');
        $mk = function (string $n, array $grants = []) use ($company, $role) {
            $u = User::create(['company_id' => $company->id, 'name' => $n, 'email' => strtolower($n).'@nsi.ci', 'password' => 'secret123', 'role_id' => $role]);
            $u->forceFill(['permission_grants' => $grants])->save();

            return $u;
        };
        [$ama, $jv, $fatim] = [$mk('Ama', ['core.contacts.projects']), $mk('Jv'), $mk('Fatim', ['evenements.sell', 'evenements.view'])];
        $tok = fn ($u) => $u->createToken('t')->plainTextToken;
        $push = fn ($t, $entity, $id, $data) => $this->api($t)->postJson('/api/sync/push', ['mutations' => [['id' => $this->uuid(), 'op' => 'upsert', 'entity' => $entity, 'record_id' => $id, 'data' => $data]]])->json('results.0');

        // Ama crée son projet : elle en est la cheffe ; elle invite Jv comme commercial projet
        $p = $this->uuid();
        $r0 = $push($tok($ama), 'ct_projects', $p, ['name' => 'Parlons Élevage']);
        $this->assertSame('applied', $r0['status'], json_encode($r0));
        $this->assertSame('manager', DB::table('ct_project_members')->where('project_id', $p)->where('user_id', $ama->id)->value('role'));
        $this->api($tok($ama))->putJson("/api/contact-projects/$p/team", ['members' => [['user_id' => $ama->id, 'role' => 'manager'],
            ['user_id' => $jv->id, 'role' => 'sales', 'rights' => ['sponsors' => false]]]])->assertOk();

        // Son salon : rattaché à son projet (sans le droit général « Gérer les événements »)
        $ev = $this->uuid();
        $this->assertSame('rejected', $push($tok($ama), 'ev_events', $this->uuid(), ['name' => 'Sans projet', 'start_date' => now()->addDays(30)->toDateString(), 'end_date' => now()->addDays(31)->toDateString()])['status']);
        $r = $push($tok($ama), 'ev_events', $ev, ['name' => 'Salon Parlons Élevage', 'ct_project_id' => $p, 'start_date' => now()->addDays(30)->toDateString(),
            'end_date' => now()->addDays(32)->toDateString(), 'status' => 'open', 'plan_cols' => 20, 'plan_rows' => 10]);
        $this->assertSame('applied', $r['status'], json_encode($r));
        $space = $this->uuid();
        $this->assertSame('applied', $push($tok($ama), 'ev_spaces', $space, ['event_id' => $ev, 'code' => 'A1', 'x' => 1, 'y' => 1, 'w' => 3, 'h' => 3, 'price' => 300000])['status']);
        $this->assertSame('rejected', $push($tok($jv), 'ev_spaces', $this->uuid(), ['event_id' => $ev, 'code' => 'A2', 'x' => 5, 'y' => 1])['status']); // le commercial ne règle pas le plan

        // Jv vend un stand à son client
        $client = $this->uuid();
        $push($tok($jv), 'partners', $client, ['name' => 'Ferme Kanga', 'type' => 'prospect', 'project_ids' => [$p]]);
        $b = $this->uuid();
        $r = $push($tok($jv), 'ev_bookings', $b, ['event_id' => $ev, 'partner_id' => $client, 'space_ids' => [$space]]);
        $this->assertSame('applied', $r['status'], json_encode($r));
        $this->assertSame($jv->id, (int) DB::table('ev_bookings')->where('id', $b)->value('sold_by'));

        // La cheffe voit la vente ; Fatim (hors projet, pourtant vendeuse d'événements) ne voit rien et ne vend pas sur ce salon
        $bookings = fn ($t) => collect($this->api($t)->getJson('/api/sync/pull?cursor=0&limit=2000')->json('changes.ev_bookings.upserts') ?? [])->pluck('id')->all();
        $this->assertContains($b, $bookings($tok($ama)));
        $this->assertNotContains($b, $bookings($tok($fatim)));
        $this->assertSame('rejected', $push($tok($fatim), 'ev_bookings', $this->uuid(), ['event_id' => $ev, 'partner_id' => $client, 'space_ids' => [$space]])['status']);
        // Jv sans les sponsors : il ne vend pas de pack sponsor
        $this->assertSame('rejected', $push($tok($jv), 'ev_bookings', $this->uuid(), ['event_id' => $ev, 'partner_id' => $client, 'category' => 'sponsor', 'space_ids' => []])['status']);
    }
}
