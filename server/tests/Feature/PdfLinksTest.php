<?php

namespace Tests\Feature;

use Illuminate\Http\UploadedFile;
use Tests\TestCase;

/** Liens cliquables dans la visionneuse PDF, y compris pour un PDF protégé seulement contre la modification. */
class PdfLinksTest extends TestCase
{
    public function test_liens_d_un_pdf_protege_en_modification(): void
    {
        [, , $token] = $this->makeCompany('Selab');
        $f = new UploadedFile(base_path('tests/fixtures/guide-protege.pdf'), 'guide.pdf', 'application/pdf', null, true);
        $links = $this->api($token)->post('/api/pdf-links', ['file' => $f])->assertOk()->json('links');
        $this->assertCount(11, $links);
        $this->assertSame('https://youtu.be/to0hgGDx_BA', $links[0]['uri']);
        $this->assertSame(23, $links[0]['page']);
        $this->assertEqualsWithDelta(0.64, $links[0]['x'], 0.01);
        $this->assertEqualsWithDelta(0.204, $links[0]['y'], 0.01); // origine en haut à gauche

        // Un fichier qui n'est pas un PDF est refusé ; un PDF sans lien n'en renvoie aucun
        $this->api($token)->post('/api/pdf-links', ['file' => UploadedFile::fake()->createWithContent('a.pdf', 'pas un pdf')])->assertStatus(422);
        $this->api($token)->post('/api/pdf-links', ['file' => UploadedFile::fake()->createWithContent('b.pdf', "%PDF-1.4\n1 0 obj<<>>endobj\n%%EOF")])->assertOk()->assertJson(['links' => []]);
    }
}
