<?php

namespace Tests\Feature;

use App\Messaging\Providers\Smtp;
use App\Models\AppNotification;
use App\Models\Role;
use App\Models\User;
use App\Modules\Billetterie\Models\Ticket;
use App\Modules\Evenements\Models\Booking;
use App\Modules\Evenements\Models\Event;
use Carbon\Carbon;
use Illuminate\Http\UploadedFile;
use Illuminate\Mail\Transport\ArrayTransport;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

/** Équipe d'un événement, espace exposant activable, avantages, support, programme et remise de cadeaux. */
class EventTeamSpaceTest extends TestCase
{
    protected ArrayTransport $mails;

    protected function setUp(): void
    {
        parent::setUp();
        $this->mails = new ArrayTransport;
        Smtp::$transportFactory = fn () => $this->mails;
    }

    protected function tearDown(): void
    {
        Smtp::$transportFactory = null;
        Carbon::setTestNow();
        parent::tearDown();
    }

    private function ok(array $r): array
    {
        $this->assertSame('applied', $r['status'], json_encode($r));

        return $r['record'];
    }

    private function public(): void
    {
        $this->flushHeaders();
        app()->forgetInstance('tenant');
        $this->app['auth']->forgetGuards();
    }

    private function env(): array
    {
        [$company, $admin, $token] = $this->makeCompany('Salons Expo CI');
        $role = Role::create(['company_id' => $company->id, 'name' => 'Équipe salon', 'permissions' => ['evenements.view', 'evenements.sell']]);
        $mk = function (string $name) use ($company, $role) {
            $u = User::create(['company_id' => $company->id, 'name' => $name, 'email' => strtolower($name).'@expo.ci', 'password' => 'secret123', 'role_id' => $role->id]);

            return [$u, $u->createToken('t')->plainTextToken];
        };
        [$awa, $awaT] = $mk('Awa');
        [$koffi, $koffiT] = $mk('Koffi');
        $as = fn (string $t) => $this->api($t);
        $push = fn (string $t, string $entity, array $data, ?string $id = null) => $as($t)->postJson('/api/sync/push', ['mutations' => [[
            'id' => $this->uuid(), 'entity' => $entity, 'op' => 'upsert', 'record_id' => $id ?? $this->uuid(), 'data' => $data,
        ]]])->assertOk()->json('results.0');
        $as($token)->getJson('/api/sync/pull?cursor=0')->assertOk();
        $as($token)->putJson('/api/messaging/channels/email', ['provider' => 'smtp', 'settings' => [
            'host' => 'mail.expo.ci', 'port' => '465', 'encryption' => 'ssl', 'username' => 'e@expo.ci', 'password' => 'x', 'from_email' => 'e@expo.ci', 'from_name' => 'Expo',
        ]])->assertOk();

        return compact('company', 'admin', 'token', 'awa', 'awaT', 'koffi', 'koffiT', 'as', 'push');
    }

    public function test_team_lists_activity_exhibitor_space_benefits_support_and_program(): void
    {
        Storage::fake('public');
        Storage::fake('local');
        ['token' => $T, 'awa' => $awa, 'awaT' => $awaT, 'koffi' => $koffi, 'koffiT' => $koffiT, 'as' => $as, 'push' => $push, 'admin' => $admin] = $this->env();
        $ev = $this->uuid();
        $this->ok($push($T, 'ev_events', ['name' => 'SARA 2026', 'venue' => 'Parc des expositions', 'start_date' => now()->addDays(20)->toDateString(), 'end_date' => now()->addDays(23)->toDateString(), 'status' => 'open'], $ev));
        $this->assertSame($admin->id, Event::find($ev)->created_by);
        $gold = $this->ok($push($T, 'ev_packages', ['event_id' => $ev, 'kind' => 'sponsor', 'name' => 'Pack Or', 'price' => 2000000, 'benefits' => ['Logo sur l\'affiche', '10 badges', 'Stand de 18 m²']]));
        $p1 = $as($T)->postJson('/api/core/partners', ['name' => 'Orange CI', 'type' => 'customer', 'email' => 'event@orange.ci'])->json('data.id');
        $p2 = $as($T)->postJson('/api/core/partners', ['name' => 'Ferme Bio', 'type' => 'customer'])->json('data.id');
        $sponsor = $this->ok($push($T, 'ev_bookings', ['event_id' => $ev, 'partner_id' => $p1, 'category' => 'sponsor', 'contact_name' => 'Mariam', 'contact_email' => 'mariam@orange.ci',
            'items' => [['package_id' => $gold['id'], 'quantity' => 1]]]))['id'];
        $expo = $this->ok($push($T, 'ev_bookings', ['event_id' => $ev, 'partner_id' => $p2, 'category' => 'exposant', 'items' => [['package_id' => $gold['id'], 'quantity' => 1]]]))['id'];
        $this->ok($push($T, 'ev_bookings', ['status' => 'confirmed'], $sponsor));
        $this->assertSame('sponsor', Booking::find($sponsor)->category);

        // Événement réservé à l'équipe : Awa voit les sponsors (et les modifie), Koffi rien
        $this->ok($push($T, 'ev_events', ['restricted' => true, 'team' => [['user_id' => $awa->id, 'lists' => ['sponsor'], 'edit' => true, 'program' => true], ['user_id' => 999999]]], $ev));
        $this->assertSame([['user_id' => $awa->id, 'lists' => ['sponsor'], 'edit' => true, 'program' => true]], Event::find($ev)->team);
        $pull = fn ($t) => collect($as($t)->getJson('/api/sync/pull?cursor=0&limit=2000')->assertOk()->json('changes.ev_bookings.upserts') ?? [])->pluck('id')->all();
        $this->assertSame([$sponsor], $pull($awaT));
        $this->assertSame([], $pull($koffiT));
        $this->assertEqualsCanonicalizing([$sponsor, $expo], $pull($T));
        $as($koffiT)->getJson("/api/evenements/bookings/$sponsor/activity")->assertNotFound();
        $this->assertSame('rejected', $push($koffiT, 'ev_bookings', ['notes' => 'test'], $sponsor)['status']);
        $this->assertSame('rejected', $push($awaT, 'ev_bookings', ['notes' => 'pas ma liste'], $expo)['status']);
        $this->assertSame('rejected', $push($awaT, 'ev_bookings', ['category' => 'exposant'], $sponsor)['status']); // ne sort pas de sa liste

        // Awa modifie le sponsor : tout le monde qui voit la fiche est prévenu (sauf elle)
        AppNotification::query()->delete();
        $this->ok($push($awaT, 'ev_bookings', ['contact_phone' => '0707070707', 'notes' => 'Veut un stand d\'angle'], $sponsor));
        $n = AppNotification::where('type', 'event_activity')->get();
        $this->assertSame([$admin->id], $n->pluck('user_id')->all());
        $this->assertSame('Awa a modifié le sponsor Orange CI', $n->first()->title);
        $this->assertStringContainsString('téléphone, notes', $n->first()->body);
        // Fiche client modifiée dans le carnet : l'équipe de l'événement est prévenue
        AppNotification::query()->delete();
        $as($T)->putJson("/api/core/partners/$p1", ['name' => 'Orange Côte d\'Ivoire', 'type' => 'customer', 'email' => 'event@orange.ci', 'version' => \App\Modules\Core\Models\Partner::find($p1)->version])->assertOk();
        $this->assertSame([$awa->id], AppNotification::where('type', 'event_activity')->pluck('user_id')->all());

        // Avantages de la formule : cochés au fil de la livraison
        $benefits = $as($awaT)->getJson("/api/evenements/bookings/$sponsor/activity")->assertOk()->json('data.benefits');
        $this->assertSame(['Logo sur l\'affiche', '10 badges', 'Stand de 18 m²'], array_column($benefits, 'text'));
        $as($awaT)->postJson("/api/evenements/bookings/$sponsor/benefits", ['key' => $benefits[1]['key'], 'done' => true])->assertOk()->assertJsonPath('data.benefits.1.done', true)->assertJsonPath('data.benefits.1.done_by', 'Awa');
        $as($awaT)->postJson("/api/evenements/bookings/$sponsor/benefits", ['key' => 'inconnu', 'done' => true])->assertStatus(422);

        // Espace exposant : activé et accès envoyés par e-mail
        $r = $as($awaT)->postJson("/api/evenements/bookings/$sponsor/space", ['enabled' => true, 'channels' => ['email']])->assertOk()->json();
        $this->assertSame(['email'], $r['sent']);
        $mail = collect($this->mails->messages())->map->getOriginalMessage()->last();
        $this->assertSame('Votre espace exposant — SARA 2026', $mail->getSubject());
        $this->assertStringContainsString($r['url'], $mail->getHtmlBody());
        $path = parse_url($r['url'], PHP_URL_PATH);

        $this->public();
        $page = $this->get($path)->assertOk();
        $page->assertSeeInOrder(['Mon dossier', 'Pack Or', 'Montant total TTC', '2 360 000', 'Déjà réglé', 'Mes avantages', '10 badges', 'livré', 'Ma fiche entreprise', 'Assistance']);
        $this->get($path); // même demi-heure : une seule connexion comptée
        $b = Booking::withoutGlobalScopes()->find($sponsor);
        $this->assertSame(1, $b->space_login_count);
        $this->assertNotNull($b->space_last_login_at);

        // Fiche et message de l'exposant : l'équipe est prévenue
        AppNotification::query()->delete();
        $this->post($path, ['tagline' => 'Le réseau de tous', 'logo' => UploadedFile::fake()->image('logo.png', 120, 120)])->assertRedirect($path.'#fiche');
        $this->post(substr($path, 0, -7).'/message', ['body' => 'Bonjour, nos badges ne sont pas arrivés.'])->assertRedirect($path.'#support');
        $this->assertSame(1, Booking::withoutGlobalScopes()->find($sponsor)->unread_messages);
        $this->assertSame(2, AppNotification::where('user_id', $awa->id)->count());
        $this->assertSame(0, AppNotification::where('user_id', $koffi->id)->count());

        // Réponse de l'équipe : visible dans l'espace, envoyée par e-mail
        $msgs = $as($awaT)->postJson("/api/evenements/bookings/$sponsor/messages", ['body' => 'Ils partent aujourd\'hui par coursier.'])->assertOk()->json('messages');
        $this->assertSame(['exhibitor', 'team'], array_column($msgs, 'from'));
        $this->assertSame(0, Booking::find($sponsor)->unread_messages);
        $this->public();
        $this->get($path)->assertSee('Ils partent aujourd');
        $act = $as($T)->getJson("/api/evenements/events/$ev/activity")->assertOk()->json('data');
        $this->assertContains('login', array_column($act, 'type'));
        $this->assertContains('benefit', array_column($act, 'type'));

        // Accès suspendu : le lien ne fonctionne plus
        $as($awaT)->postJson("/api/evenements/bookings/$sponsor/space", ['enabled' => false])->assertOk()->assertJsonPath('data.space_enabled', false);
        $this->public();
        $this->get($path)->assertForbidden()->assertSee('Accès suspendu');
        $this->post(substr($path, 0, -7).'/message', ['body' => 'Allô ?'])->assertForbidden();

        // Lien perdu : renvoyé seulement pour un espace actif
        $as($T)->postJson("/api/evenements/bookings/$sponsor/space", ['enabled' => true])->assertOk();
        $this->public();
        $before = count($this->mails->messages());
        $this->post('/exposant', ['contact' => 'MARIAM@orange.ci'])->assertRedirect('/exposant');
        $this->post('/exposant', ['contact' => 'inconnu@nulle.part'])->assertRedirect('/exposant');
        $this->assertSame($before + 1, count($this->mails->messages()));
        $this->get('/exposant')->assertOk()->assertSee('Recevoir mon lien');

        // Programme : Awa (désignée) l'écrit, Koffi non ; page publique et PDF
        $day = now()->addDays(21)->toDateString();
        $this->ok($push($awaT, 'ev_program_items', ['event_id' => $ev, 'day' => $day, 'start_time' => '10:00', 'end_time' => '11:00', 'kind' => 'session', 'title' => 'Agriculture et numérique', 'speaker' => 'Dr Yao', 'place' => 'Salle A']));
        $this->ok($push($awaT, 'ev_program_items', ['event_id' => $ev, 'day' => $day, 'start_time' => '09:00', 'kind' => 'ceremonie', 'title' => 'Ouverture officielle']));
        $this->assertSame('rejected', $push($koffiT, 'ev_program_items', ['event_id' => $ev, 'day' => $day, 'title' => 'Intrus'])['status']);
        $this->assertSame('rejected', $push($awaT, 'ev_program_items', ['event_id' => $ev, 'day' => now()->addDays(90)->toDateString(), 'title' => 'Hors dates'])['status']);
        $as($awaT)->post("/api/evenements/events/$ev/program-pdf", ['file' => UploadedFile::fake()->create('programme.pdf', 200, 'application/pdf')])->assertOk()->assertJsonPath('data.program_pdf_url', url('/salon/'.Event::find($ev)->public_token.'/programme.pdf'));
        $as($koffiT)->post("/api/evenements/events/$ev/program-pdf", ['file' => UploadedFile::fake()->create('x.pdf', 10, 'application/pdf')])->assertForbidden();
        $tok = Event::find($ev)->public_token;
        $this->public();
        $this->get("/salon/$tok/programme")->assertOk()->assertSeeInOrder(['Télécharger le programme', 'Ouverture officielle', 'Agriculture et numérique', 'Dr Yao', 'Salle A']);
        $this->get("/salon/$tok/programme.pdf")->assertOk()->assertHeader('Content-Type', 'application/pdf');

        // L'équipe retirée : les fiches repartent en suppression sur ses appareils
        $this->ok($push($T, 'ev_events', ['team' => []], $ev));
        $this->assertSame([], $pull($awaT));
        $this->assertNotEmpty(DB::table('ev_activity')->where('booking_id', $sponsor)->where('type', 'access_off')->first());
    }

    public function test_gift_handout_one_per_visitor(): void
    {
        ['token' => $T, 'as' => $as, 'push' => $push] = $this->env();
        $ev = $this->uuid();
        $this->ok($push($T, 'ev_events', ['name' => 'Foire de Bouaké', 'start_date' => now()->toDateString(), 'end_date' => now()->addDays(2)->toDateString(), 'status' => 'open', 'ticketing_enabled' => true], $ev));
        $type = $this->ok($push($T, 'ev_ticket_types', ['event_id' => $ev, 'name' => 'Entrée gratuite', 'kind' => 'visitor', 'price' => 0]));
        $order = fn (string $name, string $phone, ?string $email = null) => $this->ok($push($T, 'ev_ticket_orders', ['event_id' => $ev, 'channel' => 'kiosk', 'status' => 'paid', 'buyer_name' => $name, 'buyer_phone' => $phone, 'buyer_email' => $email,
            'items' => [['type_id' => $type['id'], 'quantity' => 1]]]));
        $order('Awa Koné', '07 01 02 03 04', 'awa@mail.ci');
        $order('Awa K.', '+225 0701020304'); // même personne, réinscrite
        $order('Jean Kouassi', '05 99 88 77 66');
        $tickets = Ticket::where('event_id', $ev)->orderBy('created_at')->get();
        $this->assertCount(3, $tickets);
        $scan = fn ($code) => $as($T)->postJson('/api/billetterie/scan', ['event_id' => $ev, 'code' => $code, 'gate' => 'Stand cadeaux', 'purpose' => 'gift'])->assertOk()->json('data.checkin');

        $first = $scan($tickets[0]->token);
        $this->assertSame('ok', $first['result']);
        $this->assertSame('gift', $first['purpose']);
        $again = $scan($tickets[0]->token);
        $this->assertSame('duplicate', $again['result']);
        $this->assertStringContainsString('Cadeau déjà remis', $again['reason']);
        $other = $scan($tickets[1]->token);
        $this->assertSame('duplicate', $other['result']);
        $this->assertStringContainsString('Même visiteur', $other['reason']);
        $this->assertSame('ok', $scan($tickets[2]->token)['result']);
        $this->assertSame('refused', $scan('INCONNU')['result']);

        // La remise de cadeau ne compte pas comme une entrée
        $this->assertSame(0, Ticket::find($tickets[0]->id)->checkins_count);
        $entry = $as($T)->postJson('/api/billetterie/scan', ['event_id' => $ev, 'code' => $tickets[0]->token])->assertOk()->json('data.checkin');
        $this->assertSame(['ok', 'entry'], [$entry['result'], $entry['purpose']]);
        $st = $as($T)->getJson("/api/billetterie/events/$ev/stats")->assertOk()->json('data');
        $this->assertEquals([2, 2, 3, 1], [$st['gifts'], $st['gifts_today'], $st['gifts_refused'], $st['entries_today']]);
    }
}
