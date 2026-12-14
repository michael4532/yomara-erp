<?php

namespace Tests\Feature;

use App\Modules\Crm\Models\Lead;
use App\Modules\Marketing\Models\Contact;
use App\Modules\Marketing\Models\MkList;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

/** Site SELAB Fisheries Expo ↔ CRM : formulaires, badges, webhooks de retour. */
class SelabConnexionTest extends TestCase
{
    private function public(): void
    {
        $this->flushHeaders();
        app()->forgetInstance('tenant');
        $this->app['auth']->forgetGuards();
    }

    public function test_formulaires_du_site(): void
    {
        [$company, $admin, $token] = $this->makeCompany('NSI');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/sync/pull?cursor=0')->assertOk(); // étapes du CRM créées
        $site = $api()->postJson('/api/sites_connectes/sites', ['name' => 'SELAB Fisheries Expo', 'domain' => 'selab-fisheries.ci'])->assertCreated()->json('data');
        $key = ['Authorization' => 'Bearer '.$site['secret']];

        // Test de connexion : 422 avec la bonne clé, 401 avec une mauvaise
        $this->public();
        $this->withHeaders($key)->postJson('/api/sc/v1/forms', ['form' => 'test'])->assertStatus(422);
        $this->public();
        $this->withHeaders(['Authorization' => 'Bearer '.str_repeat('x', 48)])->postJson('/api/sc/v1/forms', ['form' => 'test'])->assertUnauthorized();

        // Inscription visiteur : contact + prospect, segment « SELAB – Visiteurs », étiquette du salon
        $body = ['form' => 'Visiteur — badge gratuit', 'page' => 'https://selab-fisheries.ci/inscription', 'fields' => [
            'Prénom' => 'Awa', 'Nom de famille' => 'Koné', 'E-mail' => 'Awa.Kone@peche.ci', 'Téléphone' => '07 07 07 07 07', 'Entreprise' => 'Pêcherie du Sud',
            'Fonction' => 'Gérante', 'Pays' => 'Côte d\'Ivoire', 'Filière' => 'Aquaculture', 'Profil' => 'Professionnel', 'Salon' => 'SELAB Fisheries 2027', 'Référence' => 'INS-1001',
        ]];
        $this->public();
        $r1 = $this->withHeaders($key)->postJson('/api/sc/v1/forms', $body)->assertCreated()->assertJson(['ok' => true, 'updated' => false])->json();
        $this->assertNotNull($r1['lead_id']);
        $this->assertNotNull($r1['contact_id']);
        $lead = Lead::withoutGlobalScopes()->find($r1['lead_id']);
        $this->assertSame(['INS-1001', 'Awa Koné', 'awa.kone@peche.ci', 'Pêcherie du Sud', 'Nouveau'], [$lead->external_ref, $lead->contact_name, $lead->email, $lead->company_name, $lead->stage->name]);
        $this->assertStringContainsString('Fonction : Gérante', $lead->notes);
        $this->assertStringContainsString('Pays : Côte d\'Ivoire', $lead->notes);
        $this->assertStringContainsString('Filière : Aquaculture', $lead->notes);
        $c = Contact::withoutGlobalScopes()->find($r1['contact_id']);
        $this->assertSame(['Awa', 'Koné', '+2250707070707'], [$c->first_name, $c->last_name, $c->phone]);
        $this->assertContains('selab – visiteurs', $c->tagList());
        $this->assertContains('selab fisheries 2027', $c->tagList());
        $this->assertSame('Aquaculture', $c->fields['Filière']);
        $seg = MkList::withoutGlobalScopes()->where('company_id', $company->id)->where('name', 'SELAB – Visiteurs')->first();
        $this->assertNotNull($seg);
        $this->assertTrue($c->lists()->where('mk_lists.id', $seg->id)->exists());

        // Même référence : mise à jour, pas de doublon ; contact retrouvé par téléphone (format international)
        $body['fields']['E-mail'] = '';
        $body['fields']['Téléphone'] = '+225 0707070707';
        $body['fields']['Entreprise'] = 'Pêcherie du Sud SA';
        $this->public();
        $r2 = $this->withHeaders($key)->postJson('/api/sc/v1/forms', $body)->assertCreated()->assertJson(['updated' => true])->json();
        $this->assertSame([$r1['lead_id'], $r1['contact_id']], [$r2['lead_id'], $r2['contact_id']]);
        $this->assertSame(1, Lead::withoutGlobalScopes()->where('company_id', $company->id)->where('external_ref', 'INS-1001')->count());
        $this->assertSame(1, Contact::withoutGlobalScopes()->where('company_id', $company->id)->count());
        $this->assertSame('Pêcherie du Sud SA', Lead::withoutGlobalScopes()->find($r1['lead_id'])->company_name);

        // Routage : étape et commercial choisis pour un formulaire
        $routing = $api()->getJson('/api/sites_connectes/sites/'.$site['id'].'/routing')->assertOk()->json('data');
        $this->assertContains('Exposant — demande de stand', array_column($routing['forms'], 'form'));
        $qualif = collect($routing['stages'])->firstWhere('name', 'Qualifié');
        $api()->putJson('/api/sites_connectes/sites/'.$site['id'].'/routing', ['forms' => [
            ['form' => 'Exposant — demande de stand', 'stage_id' => $qualif['id'], 'owner_id' => $admin->id, 'segment' => 'SELAB – Exposants'],
        ]])->assertOk();
        $this->public();
        $r3 = $this->withHeaders($key)->postJson('/api/sc/v1/forms', ['form' => 'Exposant — demande de stand', 'fields' => [
            'Nom complet' => 'Yao Kouassi', 'E-mail' => 'yao@aqua.ci', 'Entreprise' => 'Aqua CI', 'Stand' => 'B12', 'Montant estimé' => '1 500 000', 'Référence' => 'EXP-12',
        ]])->assertCreated()->json();
        $l3 = Lead::withoutGlobalScopes()->find($r3['lead_id']);
        $this->assertSame(['Qualifié', $admin->id, 1500000.0], [$l3->stage->name, $l3->owner_id, (float) $l3->expected_revenue]);
        $this->assertContains('selab – exposants', Contact::withoutGlobalScopes()->find($r3['contact_id'])->tagList());

        // Journal des appels
        $calls = $api()->getJson('/api/sites_connectes/calls?site_id='.$site['id'])->assertOk()->json('data');
        $this->assertSame(['created', 'updated', 'created'], array_values(array_filter(array_column(array_reverse($calls), 'result'), fn ($x) => $x !== 'test')));
        $this->assertSame('test', end($calls)['result']);
    }

    public function test_badges_et_retours_vers_le_site(): void
    {
        \Illuminate\Support\Facades\Http::fake(['selab-fisheries.ci/*' => \Illuminate\Support\Facades\Http::response(['ok' => true, 'matched' => true])]);
        \Illuminate\Support\Facades\Mail::fake();
        [$company, $admin, $token] = $this->makeCompany('NSI');
        $api = fn () => $this->api($token);
        $uuid = fn () => (string) \Illuminate\Support\Str::uuid();
        $mut = fn (string $entity, array $data, ?string $id = null) => ['id' => $uuid(), 'entity' => $entity, 'op' => 'upsert', 'record_id' => $id ?? $uuid(), 'data' => $data];
        $push = fn (string $tok, array $m) => $this->withHeaders(['Authorization' => 'Bearer '.$tok, 'Accept' => 'application/json'])->postJson('/api/sync/push', ['mutations' => [$m]])->assertOk()->json('results.0');

        // Salon et tarifs créés dans le CRM
        $ev = $uuid();
        $this->assertSame('applied', $push($token, $mut('ev_events', ['name' => 'SELAB Fisheries 2027', 'start_date' => now()->toDateString(), 'end_date' => now()->addDays(2)->toDateString(), 'status' => 'open', 'ticketing_enabled' => true], $ev))['status']);
        $free = $push($token, $mut('ev_ticket_types', ['event_id' => $ev, 'name' => 'Badge visiteur', 'price' => 0]))['record']['id'];
        $pro = $push($token, $mut('ev_ticket_types', ['event_id' => $ev, 'name' => 'Pass professionnel', 'price' => 25000]))['record']['id'];

        // Clé d'API du site (écriture) : lit les salons et tarifs
        $key = $api()->postJson('/api/integrations/keys', ['name' => 'Site SELAB', 'write' => true])->assertCreated()->json('token');
        $this->flushHeaders();
        $this->app['auth']->forgetGuards();
        $pull = $this->withHeaders(['Authorization' => 'Bearer '.$key, 'Accept' => 'application/json'])->getJson('/api/sync/pull?cursor=0&limit=2000')->assertOk()->json('changes');
        $this->assertSame('SELAB Fisheries 2027', $pull['ev_events']['upserts'][0]['name']);
        $this->assertEqualsCanonicalizing(['Badge visiteur', 'Pass professionnel'], array_column($pull['ev_ticket_types']['upserts'], 'name'));
        $this->assertEquals([$ev, 25000], [collect($pull['ev_ticket_types']['upserts'])->firstWhere('name', 'Pass professionnel')['event_id'], collect($pull['ev_ticket_types']['upserts'])->firstWhere('name', 'Pass professionnel')['price']]);

        // Webhook du site : événements choisis
        $hook = $api()->postJson('/api/integrations/webhooks', ['url' => 'https://selab-fisheries.ci/api/erp/webhook', 'description' => 'Site SELAB',
            'events' => ['lead.updated', 'invoice.paid', 'payment.updated', 'ticket.checked_in', 'ticket.cancelled']])->assertCreated()->json();

        // Badge créé par le site : jeton et code gardés tels quels, sans e-mail du CRM (buyer_email null)
        $order = $uuid();
        $tid = $uuid();
        $tok = 'SiteJeton'.str_repeat('a', 23);
        $badge = ['event_id' => $ev, 'buyer_name' => 'Awa Koné', 'buyer_email' => null, 'buyer_phone' => '0707070707', 'buyer_company' => 'Pêcherie du Sud',
            'buyer_job' => 'Gérante', 'buyer_country' => 'Côte d\'Ivoire', 'status' => 'paid', 'payment_method' => 'free',
            'tickets' => [['id' => $tid, 'type_id' => $free, 'code' => 'ABCD-EFGH', 'token' => $tok, 'holder_name' => 'Awa Koné']]];
        $this->flushHeaders();
        $this->app['auth']->forgetGuards();
        $r = $push($key, $mut('ev_ticket_orders', $badge, $order));
        $this->assertSame('applied', $r['status'], json_encode($r));
        $t = \App\Modules\Billetterie\Models\Ticket::withoutGlobalScopes()->find($tid);
        $this->assertSame(['ABCD-EFGH', $tok, 'valid'], [$t->code, $t->token, $t->status]);
        \Illuminate\Support\Facades\Mail::assertNothingSent();
        // Renvoi de la même commande : mise à jour, pas de doublon
        $this->flushHeaders();
        $this->app['auth']->forgetGuards();
        $this->assertSame('applied', $push($key, $mut('ev_ticket_orders', $badge, $order))['status']);
        $this->assertSame(1, \App\Modules\Billetterie\Models\Ticket::withoutGlobalScopes()->where('order_id', $order)->count());
        // Pass pro payé sur le site : accepté sans paiement en ligne
        $this->flushHeaders();
        $this->app['auth']->forgetGuards();
        $p2 = $push($key, $mut('ev_ticket_orders', ['event_id' => $ev, 'buyer_name' => 'Yao', 'buyer_email' => 'yao@aqua.ci', 'status' => 'paid', 'payment_method' => 'other',
            'tickets' => [['id' => $uuid(), 'type_id' => $pro, 'code' => 'PRO1-2345', 'token' => 'ProJeton'.str_repeat('b', 24), 'holder_name' => 'Yao']]]));
        $this->assertSame('applied', $p2['status'], json_encode($p2));

        // L'App de scan reconnaît le jeton, l'URL /billet/{jeton} et le code tapé à la main
        $svc = app(\App\Modules\Billetterie\TicketService::class);
        foreach ([$tok, url('/billet/'.$tok), 'abcd efgh'] as $code) {
            $this->assertSame($tid, $svc->find($code)?->id, $code);
        }
        $scan = $api()->postJson('/api/billetterie/scan', ['event_id' => $ev, 'code' => url('/billet/'.$tok), 'gate' => 'Entrée principale'])->assertOk()->json('data');
        $this->assertSame('ok', $scan['checkin']['result']);

        // Prospect avec référence passé à « Gagné » : lead.updated
        $won = \App\Modules\Crm\Models\Stage::withoutGlobalScopes()->where('company_id', $company->id)->where('kind', 'won')->value('id');
        $lead = $uuid();
        $this->assertSame('applied', $push($token, $mut('crm_leads', ['title' => 'Stand B12 — Aqua CI', 'external_ref' => 'EXP-12'], $lead))['status']);
        $this->assertSame('applied', $push($token, $mut('crm_leads', ['stage_id' => $won], $lead))['status']);

        // Facture de l'exposant (référence EXP-12) : acompte puis solde → payment.updated, invoice.paid avec la référence
        $client = $api()->postJson('/api/core/partners', ['name' => 'Aqua CI', 'type' => 'customer'])->json('data.id');
        $inv = $push($token, $mut('sales_documents', ['type' => 'invoice', 'partner_id' => $client, 'date' => now()->toDateString(), 'status' => 'validated', 'reference' => 'EXP-12',
            'lines' => [['description' => 'Stand B12', 'quantity' => 1, 'unit_price' => 100000, 'tax_rate' => 0]]]))['record'];
        foreach ([40000, 60000] as $amount) {
            $this->assertSame('applied', $push($token, $mut('sales_payments', ['document_id' => $inv['id'], 'date' => now()->toDateString(), 'amount' => $amount, 'method' => 'bank_transfer']))['status']);
        }

        // Commande annulée : billets refusés au scan, ticket.cancelled
        $this->flushHeaders();
        $this->app['auth']->forgetGuards();
        $this->assertSame('applied', $push($key, $mut('ev_ticket_orders', ['status' => 'cancelled'], $order))['status']);
        $this->assertSame('refused', $svc->evaluate($ev, 'ABCD-EFGH')[1]);

        // Livraisons signées vers le site
        $rows = DB::table('wh_deliveries')->where('endpoint_id', $hook['data']['id'])->orderBy('created_at')->get();
        $byEvent = $rows->keyBy('event');
        $this->assertEqualsCanonicalizing(['invoice.paid', 'payment.updated', 'ticket.checked_in', 'lead.updated', 'ticket.cancelled'], $rows->pluck('event')->unique()->values()->all());
        $pay = $rows->where('event', 'payment.updated')->map(fn ($x) => json_decode($x->payload, true)['data'])->values();
        $this->assertSame([['EXP-12', 'deposit'], ['EXP-12', 'paid']], $pay->map(fn ($d) => [$d['external_ref'], $d['payment_status']])->all());
        $this->assertContains('EXP-12', $rows->where('event', 'invoice.paid')->map(fn ($x) => json_decode($x->payload, true)['data']['external_ref'])->all());
        $this->assertSame(['token' => $tok, 'code' => 'ABCD-EFGH'], array_intersect_key(json_decode($byEvent['ticket.checked_in']->payload, true)['data'], ['token' => 1, 'code' => 1]));
        $this->assertSame(['external_ref' => 'EXP-12', 'status' => 'won'], array_intersect_key(json_decode($byEvent['lead.updated']->payload, true)['data'], ['external_ref' => 1, 'status' => 1]));
        app(\App\Integrations\Webhooks::class)->deliverMany($rows->pluck('id')->all());
        \Illuminate\Support\Facades\Http::assertSent(function ($req) use ($hook) {
            if (($req->header('X-Yomara-Event')[0] ?? '') !== 'lead.updated') {
                return false;
            }
            [$ts, $v1] = sscanf($req->header('X-Yomara-Signature')[0], 't=%d,v1=%s');

            return hash_equals(hash_hmac('sha256', $ts.'.'.$req->body(), $hook['secret']), $v1);
        });
    }
}
