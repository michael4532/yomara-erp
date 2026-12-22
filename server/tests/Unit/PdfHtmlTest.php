<?php

namespace Tests\Unit;

use App\Support\PdfHtml;
use Tests\TestCase;

class PdfHtmlTest extends TestCase
{
    public function test_images_internes_ou_locales_retirees(): void
    {
        $this->assertSame('<p>a</p>', PdfHtml::safe('<p>a<img src="http://127.0.0.1/admin.png"></p>'));
        $this->assertSame('<p>b</p>', PdfHtml::safe('<p>b<img src="/etc/passwd"></p>'));
        $this->assertSame('<p>c</p>', PdfHtml::safe('<p>c<img src="file:///etc/hosts"></p>'));
        $ok = '<img src="@iVBORw0KGgo=">';
        $this->assertSame($ok, PdfHtml::safe($ok));
    }
}
