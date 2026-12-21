<?php

namespace Tests\Feature;

use App\Modules\Mailbox\Models\Account;
use App\Modules\Mailbox\Models\Folder;
use App\Modules\Mailbox\Models\Message;
use Illuminate\Support\Str;
use Tests\TestCase;

/** Grosse boîte (e-mails HTML lourds) : paquets plafonnés pour les téléphones et réponse compressée. */
class MailboxBigBoxTest extends TestCase
{
    public function test_paquets_plafonnes_et_gzip(): void
    {
        [$c, $u, $token] = $this->makeCompany('NSI');
        app()->instance('tenant', $c);
        $acc = Account::forceCreate(['company_id' => $c->id, 'user_id' => $u->id, 'provider' => 'imap', 'email' => 'marcel@nsi.ci', 'status' => 'active']);
        $f = Folder::forceCreate(['account_id' => $acc->id, 'name' => 'INBOX', 'remote_id' => 'INBOX', 'role' => 'inbox']);
        $html = '<p>'.str_repeat('Rapport mensuel, chiffres et tableaux. ', 7000).'</p>'; // ~270 Ko
        for ($i = 0; $i < 30; $i++) {
            Message::forceCreate(['company_id' => $c->id, 'account_id' => $acc->id, 'folder_id' => $f->id, 'remote_id' => (string) ($i + 1), 'message_id' => Str::uuid().'@nsi.ci',
                'subject' => 'Rapport '.$i, 'from_email' => 'x@nsi.ci', 'date' => now()->subDays(2), 'body_html' => $html, 'body_loaded' => true]);
        }

        $seen = [];
        $cursor = '';
        for ($page = 0; $page < 20; $page++) {
            $res = $this->api($token)->getJson('/api/mailbox/changes?limit=200&since='.urlencode($cursor))->assertOk();
            $this->assertLessThan(2_000_000, strlen($res->getContent()), 'paquet trop lourd pour un téléphone');
            $j = $res->json();
            foreach ($j['data'] as $m) {
                $seen[$m['id']] = true;
            }
            $cursor = $j['cursor'];
            if (! $j['more']) {
                break;
            }
        }
        $this->assertCount(30, $seen, 'tous les e-mails arrivent, en plusieurs paquets');
        $this->assertGreaterThan(3, $page);

        // Compression quand le client l'accepte (navigateur, applications)
        $gz = $this->api($token)->withHeaders(['Accept-Encoding' => 'gzip, deflate'])->get('/api/mailbox/changes?limit=200');
        $gz->assertOk()->assertHeader('Content-Encoding', 'gzip');
        $plain = gzdecode($gz->getContent());
        $this->assertNotFalse($plain);
        $this->assertCount(5, json_decode($plain, true)['data']);
        $this->assertLessThan(strlen($plain) / 5, strlen($gz->getContent()));
    }
}
