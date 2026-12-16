<?php

namespace Tests\Feature;

use Illuminate\Http\UploadedFile;
use OpenSpout\Common\Entity\Row;
use OpenSpout\Writer\XLSX\Writer;
use Tests\TestCase;

/** Budget type « devis matériel et électricité » : import Excel, sections, nature, prix à confirmer, PDF. */
class FondsBudgetMaterielTest extends TestCase
{
    protected function xlsx(): string
    {
        $path = tempnam(sys_get_temp_dir(), 'af').'.xlsx';
        $w = new Writer;
        $w->openToFile($path);
        foreach ([
            ['DEVIS MATÉRIEL ET ÉLECTRICITÉ'],
            ['Compléter / modifier la quantité ou le prix, les totaux se recalculent'],
            ['CHAPITEAU 1 500 m²'],
            ['Désignation', 'Quantité', 'Prix unitaire (FCFA)', 'Total (FCFA)', 'Observation'],
            ['Câble 100 m PRC 150 mm²', 1, 1000000, 1000000, 'acquisition'],
            ['Coffret CV', 40, 50000, 2000000, 'Prix unitaire à confirmer (fournisseur)'],
            ['Rallonge 2x2,5 mm² souple', 3, 180000, 540000, 'Prix à confirmer (15 000 ou 180 000)'],
            ['Groupe électrogène 400 kVA (location)', 1, 400000, 400000, 'NB : prévoir carburant'],
            ['TOTAL CHAPITEAU 1 500 m²', '', '', 3940000, ''],
            ['CHAPITEAU 1 000 m²'],
            ['Désignation', 'Quantité', 'Prix unitaire (FCFA)', 'Total (FCFA)', 'Observation'],
            ['Câble 100 m PRC 150 mm²', 1, 1000000, 1000000, 'acquisition'],
            ['Groupe électrogène 400 kVA', 1, 400000, 400000, 'LOCATION'],
            ['TOTAL CHAPITEAU 1 000 m²', '', '', 1400000, ''],
            ['STANDS D\'EXPOSITION'],
            ['Désignation', 'Quantité', 'Prix unitaire (FCFA)', 'Total (FCFA)', 'Observation'],
            ['Stand', 60, 50000, 3000000, ''],
            ['Groupe électrogène 250 kVA', 1, '', '', 'Prix non indiqué'],
            ['TOTAL STANDS D\'EXPOSITION', '', '', 3000000, ''],
            ['TOTAL GÉNÉRAL', '', '', 8340000, 'Hors prix manquants'],
        ] as $r) {
            $w->addRow(Row::fromValues($r));
        }
        $w->close();

        return $path;
    }

    public function test_import_sections_nature_prix_a_confirmer_et_pdf(): void
    {
        [, , $token] = $this->makeCompany('NSI');
        $api = fn () => $this->api($token);

        $res = $api()->post('/api/fonds/import-lines', ['file' => new UploadedFile($this->xlsx(), 'Devis chapiteau et stands.xlsx', null, null, true)])->assertOk()->json('data');
        $this->assertSame(['CHAPITEAU 1 500 m²', 'CHAPITEAU 1 000 m²', 'STANDS D\'EXPOSITION'], $res['sections']);
        $this->assertCount(8, $res['lines']);
        $this->assertSame(3, $res['pending']);
        $l = collect($res['lines']);
        $this->assertSame('purchase', $l[0]['nature']);
        $this->assertSame('rental', $l[3]['nature']);
        $this->assertSame('rental', $l[5]['nature']);
        $this->assertTrue($l[1]['price_pending']);
        $this->assertSame(0, (int) $l[7]['unit_amount']);
        $this->assertTrue($l[7]['price_pending']);

        $r = $api()->postJson('/api/fonds/requests', ['title' => 'Électricité Livestock Show', 'department' => 'Exploitation et logistique', 'lines' => $res['lines']])->assertCreated()->json('data');
        $this->assertSame(3, $r['pending_prices']);
        $this->assertEquals(8340000, $r['total_gross']);
        $this->assertSame(['CHAPITEAU 1 500 m²', 'CHAPITEAU 1 000 m²', 'STANDS D\'EXPOSITION'], array_column($r['sections'], 'section'));
        $this->assertEquals(3940000, $r['sections'][0]['amount']);
        $this->assertSame('Location', $r['lines'][3]['nature_label']);

        $pdf = $api()->get("/api/fonds/requests/{$r['id']}/pdf")->assertOk();
        $this->assertStringStartsWith('%PDF', $pdf->getContent());

        // Un tableau sans en-tête reconnu est refusé avec une explication
        $bad = tempnam(sys_get_temp_dir(), 'af').'.csv';
        file_put_contents($bad, "a;b\nc;d\n");
        $api()->post('/api/fonds/import-lines', ['file' => new UploadedFile($bad, 'x.csv', 'text/csv', null, true)])->assertStatus(422)->assertJsonFragment(['message' => 'Aucune ligne trouvée : le tableau doit avoir une ligne d\'en-tête avec « Quantité » et « Prix unitaire ».']);
    }
}
