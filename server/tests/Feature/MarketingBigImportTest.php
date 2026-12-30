<?php

namespace Tests\Feature;

use Tests\TestCase;

class MarketingBigImportTest extends TestCase
{
    public function test_gros_import_dans_une_liste_avec_contacts_existants(): void
    {
        [, , $token] = $this->makeCompany('Atin Import');
        $api = fn () => $this->api($token);
        $api()->getJson('/api/bootstrap')->assertOk();
        $old = $api()->postJson('/api/marketing/lists', ['name' => 'Anciens'])->assertCreated()->json('id');
        $api()->postJson('/api/marketing/import', ['list_id' => $old, 'source' => 'text', 'text' => "Awa;Koné;awa@test.ci\nBob;Yao;0707070707"])->assertOk();
        $list = $api()->postJson('/api/marketing/lists', ['name' => 'Fisheries'])->assertCreated()->json('id');
        $lines = ['Awa;Koné;AWA@test.ci', 'Bob;Yao;07 07 07 07 07'];
        for ($i = 1; $i <= 600; $i++) {
            $lines[] = "Prénom$i;Nom$i;contact$i@exemple.ci";
        }
        $lines[] = 'contact5@exemple.ci'; // doublon dans le fichier
        $q = 0;
        \Illuminate\Support\Facades\DB::listen(function () use (&$q) { $q++; });
        $r = $api()->postJson('/api/marketing/import', ['list_id' => $list, 'source' => 'text', 'text' => implode("\n", $lines)])->assertOk()->json();
        $this->assertSame(['added' => 600, 'updated' => 3, 'skipped' => 0, 'list_total' => 602], $r);
        $this->assertLessThan(2600, $q, "Trop de requêtes : $q");
        $this->assertSame(602, $api()->getJson('/api/marketing/contacts?list_id='.$list)->json('total'));
        $this->assertSame(2, $api()->getJson('/api/marketing/contacts?list_id='.$old)->json('total'));
    }
}
