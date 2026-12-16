<?php

namespace App\Modules\Audiovisuel;

use App\Http\Controllers\Controller;
use App\Models\Company;
use App\Modules\Audiovisuel\Models\Version;
use Illuminate\Http\Request;

/** Le client regarde la version envoyée, la valide ou demande des modifications. */
class PublicReviewController extends Controller
{
    public function __construct(private AvService $svc) {}

    protected function load(string $token): array
    {
        abort_unless(strlen($token) >= 32, 404);
        $raw = Version::withoutGlobalScopes()->where('token', $token)->first();
        abort_unless($raw && $raw->sent_at, 404);
        $c = Company::find($raw->company_id);
        abort_unless($c && $c->status !== 'suspended' && $c->hasModule('audiovisuel'), 404);
        app()->instance('tenant', $c);
        $v = Version::find($raw->id);
        abort_unless($v && $v->production, 404);

        return [$c, $v];
    }

    /** Lecteur intégré pour YouTube, Vimeo et Google Drive ; sinon un lien. */
    public static function embed(string $url): ?string
    {
        if (preg_match('~(?:youtube\.com/(?:watch\?v=|embed/|shorts/)|youtu\.be/)([\w-]{11})~', $url, $m)) {
            return 'https://www.youtube-nocookie.com/embed/'.$m[1];
        }
        if (preg_match('~vimeo\.com/(?:video/)?(\d+)~', $url, $m)) {
            return 'https://player.vimeo.com/video/'.$m[1];
        }
        if (preg_match('~drive\.google\.com/file/d/([\w-]+)~', $url, $m)) {
            return 'https://drive.google.com/file/d/'.$m[1].'/preview';
        }

        return null;
    }

    public function show(string $token)
    {
        [$c, $v] = $this->load($token);

        return response()->view('audiovisuel.review', ['company' => $c, 'v' => $v, 'p' => $v->production, 'embed' => self::embed($v->url), 'ok' => session('ok'), 'error' => session('error')])
            ->header('X-Robots-Tag', 'noindex')->header('Referrer-Policy', 'no-referrer');
    }

    public function decide(Request $r, string $token)
    {
        [, $v] = $this->load($token);
        $d = $r->validate(['decision' => 'required|in:approve,changes', 'name' => 'required|string|max:120', 'comment' => 'nullable|string|max:5000'],
            ['name.required' => 'Indiquez votre nom.']);
        try {
            $this->svc->decide($v, $d['decision'] === 'approve', $d['name'], $d['comment'] ?? null);
        } catch (\DomainException $e) {
            return back()->withInput()->with('error', $e->getMessage());
        }

        return redirect('/video/'.$token)->with('ok', $d['decision'] === 'approve' ? 'Merci, votre validation est enregistrée.' : 'Merci, vos demandes de modifications sont transmises à l\'équipe de montage.');
    }
}
