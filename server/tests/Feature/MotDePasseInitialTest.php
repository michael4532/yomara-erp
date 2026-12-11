<?php

namespace Tests\Feature;

use App\Models\User;
use Tests\TestCase;

class MotDePasseInitialTest extends TestCase
{
    public function test_l_employe_choisit_son_mot_de_passe_a_la_premiere_connexion(): void
    {
        [$company, $admin, $T] = $this->makeCompany('Initial');
        $role = \App\Models\Role::where('company_id', $company->id)->orderBy('id')->first();
        $id = $this->withToken($T)->postJson('/api/users', ['name' => 'Awa', 'email' => 'awa@init.ci', 'password' => 'Bienvenue2027', 'role_id' => $role->id, 'send_welcome' => false])
            ->assertCreated()->assertJsonPath('data.must_change_password', true)->json('data.id');

        // Connexion avec le mot de passe donné : signalé, et le reste de l'ERP est fermé tant qu'il n'est pas changé
        $login = $this->postJson('/api/auth/login', ['email' => 'awa@init.ci', 'password' => 'Bienvenue2027'])->assertOk();
        $this->assertTrue($login->json('user.must_change_password'));
        $A = $login->json('token');
        $this->app['auth']->forgetGuards();
        $this->withToken($A)->getJson('/api/bootstrap')->assertStatus(403)->assertJsonPath('code', 'password_change_required');
        $this->withToken($A)->getJson('/api/auth/me')->assertOk();
        // Même mot de passe refusé
        $this->withToken($A)->postJson('/api/auth/password', ['current_password' => 'Bienvenue2027', 'password' => 'Bienvenue2027', 'password_confirmation' => 'Bienvenue2027'])->assertStatus(422);
        $this->withToken($A)->postJson('/api/auth/password', ['current_password' => 'Bienvenue2027', 'password' => 'MonSecret-2027', 'password_confirmation' => 'MonSecret-2027'])->assertOk();
        $this->assertFalse(User::find($id)->must_change_password);
        $this->app['auth']->forgetGuards();
        $this->withToken($A)->getJson('/api/bootstrap')->assertOk();

        // Réinitialisé par l'administrateur : de nouveau à changer
        $this->app['auth']->forgetGuards();
        $this->withToken($T)->putJson("/api/users/$id", ['password' => 'Provisoire2028'])->assertOk()->assertJsonPath('data.must_change_password', true);
    }
}
