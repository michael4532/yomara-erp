<?php

namespace Tests\Feature;

use App\Modules\Marketing\Models\Campaign;
use App\Modules\Whatsapp\Models\Conversation;
use App\Modules\Whatsapp\Models\WaMessage;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

class MarketingTrashTest extends TestCase
{
    public function test_import_sms_uniquement_compteurs_par_canal_et_campagne_depuis_une_selection(): void
    {
        [, , $token] = $this->makeCompany('Atin Com');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/bootstrap')->assertOk();
        $list = $api()->postJson('/api/marketing/lists', ['name' => 'Éleveurs SMS', 'channel' => 'sms'])->assertCreated()->json('id');
        // Import « SMS uniquement » : l'e-mail n'est pas repris, le contact ne reçoit ni e-mail ni WhatsApp
        $api()->postJson('/api/marketing/import', ['list_id' => $list, 'source' => 'text', 'only_channel' => 'sms',
            'text' => "Awa;Koné;;awa@ex.ci;0707070707\nYao;Kouassi;;yao@ex.ci;0505050505"])->assertOk()->assertJson(['added' => 2]);
        $api()->postJson('/api/marketing/import', ['list_id' => $list, 'source' => 'text', 'text' => 'Inès;Diallo;;ines@ex.ci;0101010101'])->assertOk();
        $o = $api()->getJson('/api/marketing/overview')->assertOk()->json();
        $this->assertSame(['email' => 1, 'sms' => 3, 'whatsapp' => 1], $o['reach']);
        $this->assertSame('sms', collect($o['lists'])->firstWhere('id', $list)['channel']);

        // Liste faite d'une sélection, puis campagne WhatsApp : seul le contact sans restriction est destinataire
        $ids = collect($api()->getJson('/api/marketing/contacts')->json('data'))->pluck('id')->all();
        $sel = $api()->postJson('/api/marketing/lists', ['name' => 'Sélection', 'channel' => 'whatsapp', 'contact_ids' => $ids])->assertCreated()->json();
        $this->assertSame(3, $sel['contacts_count']);
        $camp = Campaign::create(['name' => 'Relance WA', 'channel' => 'whatsapp', 'text' => 'Bonjour', 'list_ids' => [$sel['id']], 'status' => 'draft']);
        $this->assertCount(1, app(\App\Modules\Marketing\CampaignService::class)->recipients($camp));
    }

    public function test_corbeille_des_campagnes_et_modeles_puis_suppression_definitive(): void
    {
        [, , $token] = $this->makeCompany('Atin Corbeille');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/bootstrap')->assertOk();
        $c = $api()->postJson('/api/marketing/campaigns', ['name' => 'Promo', 'channel' => 'sms', 'text' => 'Promo -20 %'])->assertCreated()->json('id');
        $t = $api()->postJson('/api/marketing/templates', ['name' => 'Modèle promo', 'channel' => 'sms', 'text' => 'Bonjour'])->assertCreated()->json('id');
        $api()->deleteJson("/api/marketing/campaigns/$c")->assertOk()->assertJson(['deleted' => 'trash']);
        $api()->deleteJson("/api/marketing/templates/$t")->assertOk()->assertJson(['deleted' => 'trash']);
        $o = $api()->getJson('/api/marketing/overview')->json();
        $this->assertEmpty($o['campaigns']);
        $this->assertSame($c, $o['trash']['campaigns'][0]['id']);
        $this->assertSame($t, $o['trash']['templates'][0]['id']);
        // Restauration
        $api()->postJson("/api/marketing/campaigns/$c/restore")->assertOk();
        $this->assertCount(1, $api()->getJson('/api/marketing/overview')->json('campaigns'));
        // Dans la corbeille depuis plus de 30 jours : effacé par la tâche quotidienne
        Campaign::withTrashed()->find($c)->delete();
        Campaign::withTrashed()->whereKey($c)->update(['deleted_at' => now()->subDays(31)]);
        Artisan::call('erp:marketing-purge');
        $this->assertNull(Campaign::withTrashed()->find($c));
        // Modèle déjà dans la corbeille : supprimé définitivement à la demande
        $api()->deleteJson("/api/marketing/templates/$t")->assertOk()->assertJson(['deleted' => 'forever']);
        $this->assertEmpty($api()->getJson('/api/marketing/overview')->json('trash.templates'));
    }

    public function test_import_d_une_discussion_whatsapp_exportee(): void
    {
        Storage::fake('local');
        [$company, , $token] = $this->makeCompany('Atin WA');
        $api = fn () => $this->api($token);
        $txt = "29/12/2026 09:58 - Les messages et les appels sont chiffrés de bout en bout.\n"
            ."29/12/2026 10:01 - Awa Koné: Bonjour, vous avez encore des stands ?\n"
            ."29/12/2026 10:03 - Atin Médias: Bonjour Awa, oui il en reste 12.\nLe tarif est de 250 000 F.\n"
            ."29/12/2026 10:05 - Awa Koné: IMG-20261229-WA0001.jpg (fichier joint)\n"
            ."29/12/2026 10:06 - Awa Koné: <Médias omis>\n";
        $zip = tempnam(sys_get_temp_dir(), 'z').'.zip';
        $z = new \ZipArchive;
        $z->open($zip, \ZipArchive::CREATE);
        $z->addFromString('Discussion WhatsApp avec Awa Koné.txt', $txt);
        $z->addFromString('IMG-20261229-WA0001.jpg', 'JPEGDATA');
        $z->close();
        $file = fn () => new UploadedFile($zip, 'Discussion WhatsApp avec Awa Koné.zip', 'application/zip', null, true);
        $p = $api()->post('/api/whatsapp/history/upload', ['file' => $file()])->assertOk()->json('data');
        $this->assertSame(4, $p['count']);
        $this->assertSame('Awa Koné', $p['senders'][0]['name']);
        $r = $api()->post('/api/whatsapp/history/upload', ['file' => $file(), 'phone' => '07 07 07 07 07', 'me' => 'Atin Médias'])->assertOk()->json('data');
        $this->assertSame(['messages' => 4, 'files' => 1, 'duplicates' => 0], array_intersect_key($r, array_flip(['messages', 'files', 'duplicates'])));
        $conv = Conversation::withoutGlobalScopes()->find($r['conversation_id']);
        $this->assertSame('Awa Koné', $conv->name);
        $msgs = WaMessage::withoutGlobalScopes()->where('conversation_id', $conv->id)->orderBy('created_at')->get();
        $this->assertSame(['in', 'out', 'in', 'in'], $msgs->pluck('direction')->all());
        $this->assertStringContainsString("Le tarif est de 250 000 F.", $msgs[1]->body);
        $this->assertSame('image', $msgs[2]->type);
        $this->assertNotNull($msgs[2]->media_path);
        // Ré-import : rien en double
        $this->assertSame(4, $api()->post('/api/whatsapp/history/upload', ['file' => $file(), 'phone' => '0707070707', 'me' => 'Atin Médias'])->json('data.duplicates'));
    }
}
