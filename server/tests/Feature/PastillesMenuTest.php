<?php

namespace Tests\Feature;

use App\Models\AppNotification;
use Tests\TestCase;

/** Pastilles du menu : non lues par module, lues à l'ouverture de l'écran. */
class PastillesMenuTest extends TestCase
{
    public function test_non_lues_par_module(): void
    {
        [$company, $admin, $token] = $this->makeCompany('NSI');
        AppNotification::send($company->id, [$admin->id], 'crm', 'Prospect', null, 'crm', '1');
        AppNotification::send($company->id, [$admin->id], 'crm', 'Prospect 2', null, 'crm', '2');
        AppNotification::send($company->id, [$admin->id], 'ticket', 'Ticket', null, 'tickets', '3');
        $r = $this->api($token)->getJson('/api/notifications')->assertOk()->json();
        $this->assertSame(['crm' => 2, 'tickets' => 1], $r['unread_by_module']);
        $this->api($token)->postJson('/api/notifications/read', ['modules' => ['crm']])->assertOk();
        $this->assertSame(['tickets' => 1], $this->api($token)->getJson('/api/notifications')->json('unread_by_module'));
    }
}
