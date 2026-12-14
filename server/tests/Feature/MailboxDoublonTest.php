<?php

namespace Tests\Feature;

use App\Models\User;
use App\Modules\Mailbox\Models\Account;
use Tests\TestCase;

/** Une adresse e-mail n'est connectée qu'une fois dans la société. */
class MailboxDoublonTest extends TestCase
{
    public function test_meme_boite_refusee(): void
    {
        [$company, $admin, $token] = $this->makeCompany('NSI');
        $awa = User::create(['company_id' => $company->id, 'name' => 'Awa', 'email' => 'awa@nsi.ci', 'password' => 'secret123', 'role_id' => $admin->role_id]);
        $mk = fn (array $a) => tap(new Account($a + ['provider' => 'imap', 'settings' => []]), function ($x) use ($company) {
            $x->company_id = $company->id;
            $x->save();
        });
        $mk(['email' => 'michael.tanon@nsi.ci', 'user_id' => $admin->id]);
        $mk(['email' => 'contact@nsi.ci', 'user_id' => null, 'shared_with' => [$awa->id]]);
        app()->instance('tenant', $company);

        $this->assertStringContainsString('déjà ajoutée dans vos comptes', Account::duplicateMessage('Michael.Tanon@nsi.ci', $admin->id));
        $this->assertStringContainsString('déjà connectée par', Account::duplicateMessage('michael.tanon@nsi.ci', $awa->id));
        $this->assertStringContainsString('déjà partagée avec vous', Account::duplicateMessage('contact@nsi.ci', $awa->id));
        $this->assertStringContainsString('demandez à un gestionnaire', Account::duplicateMessage('contact@nsi.ci', $admin->id));
        $this->assertNull(Account::duplicateMessage('autre@nsi.ci', $admin->id));

        // Ajout par l'écran : refusé avant même de tester la connexion
        $this->api($token)->postJson('/api/mailbox/accounts', ['provider' => 'imap', 'email' => 'michael.tanon@nsi.ci', 'password' => 'x', 'shared' => true])
            ->assertStatus(422)->assertJsonFragment(['message' => 'La boîte michael.tanon@nsi.ci est déjà ajoutée dans vos comptes.']);
    }
}
