<?php

namespace Tests\Feature;

use App\Support\FastFile;
use App\Support\FileOptimizer;
use Illuminate\Http\Request;
use Tests\TestCase;

class FileCompressionTest extends TestCase
{
    public function test_photo_et_word_sont_compresses_sans_casser_le_fichier(): void
    {
        $img = imagecreatetruecolor(3000, 2000);
        for ($i = 0; $i < 4000; $i++) {
            imagefilledellipse($img, random_int(0, 3000), random_int(0, 2000), random_int(5, 80), random_int(5, 80), random_int(0, 0xFFFFFF));
        }
        ob_start();
        imagejpeg($img, null, 98);
        $jpg = (string) ob_get_clean();

        [$out, $ok] = FileOptimizer::optimize($jpg, 'jpg');
        $this->assertTrue($ok);
        $this->assertLessThan(strlen($jpg), strlen($out));
        $this->assertSame(2560, getimagesizefromstring($out)[0]);

        $tmp = tempnam(sys_get_temp_dir(), 'dx');
        $z = new \ZipArchive;
        $z->open($tmp, \ZipArchive::OVERWRITE);
        $z->addFromString('[Content_Types].xml', '<Types/>');
        $z->addFromString('word/document.xml', str_repeat('<w:p>Bonjour</w:p>', 3000));
        $z->addFromString('word/media/image1.jpeg', $jpg);
        $z->setCompressionName('word/document.xml', \ZipArchive::CM_STORE);
        $z->close();
        $docx = file_get_contents($tmp);
        [$out, $ok] = FileOptimizer::optimize($docx, 'docx');
        $this->assertTrue($ok);
        file_put_contents($tmp, $out);
        $z->open($tmp);
        $this->assertSame(str_repeat('<w:p>Bonjour</w:p>', 3000), $z->getFromName('word/document.xml'));
        $this->assertNotFalse(getimagesizefromstring($z->getFromName('word/media/image1.jpeg')));
        $z->close();
        @unlink($tmp);
    }

    public function test_pdf_signe_ou_protege_jamais_touche(): void
    {
        $pdf = file_get_contents(base_path('tests/fixtures/guide-protege.pdf'));
        $this->assertSame([$pdf, false], FileOptimizer::optimize($pdf, 'pdf'));
        $signed = "%PDF-1.7\n".str_repeat('x', 100000)."/ByteRange [0 1 2 3]";
        $this->assertFalse(FileOptimizer::optimize($signed, 'pdf')[1]);
    }

    public function test_envoi_gzip_et_304(): void
    {
        $f = tempnam(sys_get_temp_dir(), 'ff');
        file_put_contents($f, str_repeat("ligne;de;tableur\n", 5000));
        $h = ['Content-Type' => 'application/octet-stream', 'Content-Disposition' => 'attachment; filename="a.csv"'];

        $r = Request::create('/x', 'GET', server: ['HTTP_ACCEPT_ENCODING' => 'gzip, br']);
        $res = FastFile::response($r, $f, $h, 'abc123');
        $this->assertSame('gzip', $res->headers->get('Content-Encoding'));
        $this->assertSame(str_repeat("ligne;de;tableur\n", 5000), gzdecode(file_get_contents($res->getFile()->getPathname())));

        $r = Request::create('/x', 'GET', server: ['HTTP_IF_NONE_MATCH' => '"abc123"']);
        $this->assertSame(304, FastFile::response($r, $f, $h, 'abc123')->getStatusCode());

        // Lecture par morceaux : fichier tel quel
        $r = Request::create('/x', 'GET', server: ['HTTP_ACCEPT_ENCODING' => 'gzip', 'HTTP_RANGE' => 'bytes=0-10']);
        $this->assertNull(FastFile::response($r, $f, $h, 'abc123')->headers->get('Content-Encoding'));
        @unlink($f);
    }
}
