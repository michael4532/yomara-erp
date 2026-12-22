<?php

namespace Tests\Feature;

use App\Models\Company;
use App\Models\MessagingChannel;
use App\Modules\Whatsapp\Inbox;
use App\Modules\Whatsapp\Models\Conversation;
use App\Modules\Whatsapp\Models\WaMessage;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

class WhatsappHistoryTest extends TestCase
{
    public function test_historique_green_api_repris_sans_doublon(): void
    {
        [$c] = $this->makeCompany('Histo SARL');
        app()->instance('tenant', $c);
        MessagingChannel::withoutGlobalScopes()->create(['company_id' => $c->id, 'channel' => 'whatsapp', 'provider' => 'greenapi', 'enabled' => true, 'settings' => ['id_instance' => '111', 'api_token' => 'tok']]);
        Http::fake([
            '*/getChats/*' => Http::response([['id' => '2250707070707@c.us', 'name' => 'Awa'], ['id' => '1203@g.us', 'name' => 'Groupe']]),
            '*/getChatHistory/*' => Http::response([
                ['type' => 'outgoing', 'idMessage' => 'B2', 'timestamp' => 1766400100, 'typeMessage' => 'textMessage', 'textMessage' => 'Bonjour Awa, voici le devis'],
                ['type' => 'incoming', 'idMessage' => 'A1', 'timestamp' => 1766400000, 'typeMessage' => 'textMessage', 'textMessage' => 'Bonsoir, le prix ?'],
            ]),
        ]);
        $r = app(Inbox::class)->importHistory($c);
        $this->assertSame(['chats' => 1, 'messages' => 2], $r);
        $conv = Conversation::withoutGlobalScopes()->where('phone', '2250707070707')->first();
        $this->assertSame('out', $conv->last_direction);
        $this->assertSame(0, $conv->unread);
        $this->assertSame(['in', 'out'], WaMessage::withoutGlobalScopes()->where('conversation_id', $conv->id)->orderBy('created_at')->pluck('direction')->all());
        // Deuxième passage : rien en double
        $this->assertSame(0, app(Inbox::class)->importHistory($c)['messages']);
    }
}
