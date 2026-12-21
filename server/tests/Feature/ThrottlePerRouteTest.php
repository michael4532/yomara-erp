<?php

namespace Tests\Feature;

use Tests\TestCase;

/** Les limites « throttle:N,1 » sont comptées par route : configurer son équipe ne bloque plus d'autres actions. */
class ThrottlePerRouteTest extends TestCase
{
    public function test_compteur_par_route_et_message_en_francais(): void
    {
        [$c, , $admin] = $this->makeCompany('NSI', 'entreprise');
        $u = \App\Models\User::create(['company_id' => $c->id, 'name' => 'Jean', 'email' => 'jean@nsi.ci', 'password' => 'Secret-12345', 'is_active' => true]);

        // 30 enregistrements de jeton push (limite 30/min) : ne comptent plus pour l'e-mail de bienvenue
        for ($i = 0; $i < 30; $i++) {
            $this->api($admin)->postJson('/api/me/push-token', ['token' => 'tok'.$i, 'platform' => 'android']);
        }
        $this->api($admin)->postJson('/api/users/'.$u->id.'/welcome')->assertStatus(200);

        // La limite propre à la route reste active, avec un message lisible
        for ($i = 0; $i < 9; $i++) {
            $this->api($admin)->postJson('/api/users/'.$u->id.'/welcome');
        }
        $r = $this->api($admin)->postJson('/api/users/'.$u->id.'/welcome')->assertStatus(429);
        $this->assertStringContainsString('réessayez dans', $r->json('message'));
    }
}
