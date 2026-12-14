<?php

namespace App\Modules\SitesConnectes;

use App\Http\Controllers\Controller;
use App\Modules\SitesConnectes\Models\ConnectedSite;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;
use Illuminate\Validation\ValidationException;

/** Points d'entrée publics : script, visites, formulaires (navigateur) et API serveur (clé secrète). */
class PublicTrackerController extends Controller
{
    public function __construct(private SiteTracker $tracker) {}

    public function script()
    {
        return response(SiteTracker::script(), 200, ['Content-Type' => 'application/javascript; charset=utf-8', 'Cache-Control' => 'public, max-age=3600', 'Access-Control-Allow-Origin' => '*']);
    }

    /** Corps JSON envoyé en text/plain (sendBeacon) ou en JSON classique. */
    protected function payload(Request $r): array
    {
        $d = $r->json()->all();
        if (! $d) {
            $d = json_decode((string) $r->getContent(), true) ?: $r->all();
        }

        return is_array($d) ? $d : [];
    }

    public function collect(Request $r)
    {
        $d = $this->payload($r);
        $s = SiteTracker::site((string) ($d['k'] ?? ''));
        if ($s && SiteTracker::originAllowed($s, $r)) {
            rescue(fn () => $this->tracker->hit($s, $d, $r), null, false);
        }

        return response()->noContent();
    }

    public function form(Request $r)
    {
        $d = $this->payload($r);
        $s = SiteTracker::site((string) ($d['k'] ?? ''));
        if ($s && $s->capture_forms && SiteTracker::originAllowed($s, $r) && is_array($d['fields'] ?? null)) {
            $this->tracker->form($s, $d['fields'], isset($d['form']) ? (string) $d['form'] : null, isset($d['page']) ? (string) $d['page'] : null);
        }

        return response()->noContent();
    }

    /** API serveur (formulaire traité par le site lui-même, extension WordPress, Zapier…) : Authorization: Bearer <clé secrète>. */
    protected function siteFromSecret(Request $r): ConnectedSite
    {
        $secret = (string) $r->bearerToken();
        abort_unless(strlen($secret) >= 32, 401, 'Clé secrète manquante.');
        $s = ConnectedSite::withoutGlobalScopes()->where('active', true)->get(['id', 'secret', 'public_key'])->first(fn ($x) => hash_equals($x->secret, $secret));
        abort_unless($s, 401, 'Clé secrète invalide.');
        $site = SiteTracker::site($s->public_key);
        abort_unless($site, 403, 'Module Sites connectés non actif.');

        return $site;
    }

    public function apiForm(Request $r)
    {
        $s = $this->siteFromSecret($r);
        $form = is_string($r->input('form')) ? Str::limit($r->input('form'), 120, '') : null;
        $log = fn (int $code, ?string $result, ?string $error, array $extra = []) => rescue(fn () => DB::table('sc_api_calls')->insert([
            'company_id' => $s->company_id, 'site_id' => $s->id, 'form' => $form, 'status' => $code, 'result' => $result, 'error' => $error ? Str::limit($error, 480, '') : null,
            'external_ref' => $extra['external_ref'] ?? null, 'form_id' => $extra['form_id'] ?? null, 'lead_id' => $extra['lead_id'] ?? null,
            'contact_id' => isset($extra['contact_id']) ? (string) $extra['contact_id'] : null, 'ip' => $r->ip(), 'created_at' => now(),
        ]), null, false);
        try {
            $d = $r->validate(['fields' => 'required|array|max:60', 'form' => 'nullable|string|max:120', 'page' => 'nullable|string|max:500']);
        } catch (ValidationException $e) {
            // « form: test » sans champ : test de connexion (clé valide → 422)
            $log(422, $form === 'test' ? 'test' : 'invalid', $form === 'test' ? 'Test de connexion : clé valide.' : collect($e->errors())->flatten()->implode(' '));
            throw $e;
        }
        $f = $this->tracker->form($s, $d['fields'], $d['form'] ?? null, $d['page'] ?? null, 'api');
        if (! $f) {
            $log(422, 'invalid', 'Aucun champ exploitable.');

            return response()->json(['ok' => false, 'message' => 'Aucun champ exploitable.'], 422);
        }
        $x = (array) $f->routed;
        $log(201, ($x['updated'] ?? false) ? 'updated' : 'created', $x['error'] ?? null, ['external_ref' => $f->external_ref, 'form_id' => $f->id, 'lead_id' => $x['lead_id'] ?? null, 'contact_id' => $x['contact_id'] ?? null]);

        return response()->json(['ok' => true, 'id' => $f->id, 'lead_id' => $x['lead_id'] ?? null, 'contact_id' => $x['contact_id'] ?? null,
            'updated' => (bool) ($x['updated'] ?? false), 'warning' => $x['error'] ?? null], 201);
    }

    public function apiHit(Request $r)
    {
        $s = $this->siteFromSecret($r);
        $d = $r->validate(['path' => 'required|string|max:500', 'title' => 'nullable|string|max:255', 'referrer' => 'nullable|string|max:500', 'visitor' => 'nullable|string|max:40']);
        $this->tracker->hit($s, ['p' => $d['path'], 't' => $d['title'] ?? null, 'r' => $d['referrer'] ?? null, 'v' => $d['visitor'] ?? null], $r);

        return response()->json(['ok' => true], 201);
    }
}
