<?php

namespace App\Http\Controllers\Api\Licensing;

use App\Http\Controllers\Controller;
use App\Licensing\LicenseAuth;
use App\Support\Push;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;

/**
 * Plateforme Yomara : envoie les notifications push d'une installation chez un client qui n'a pas son propre compte Firebase.
 * L'installation fournit les jetons de ses propres appareils ; la plateforme n'en garde aucun.
 */
class HubPushController extends Controller
{
    public const HOURLY_LIMIT = 3000;

    public function send(Request $r)
    {
        abort_unless(config('erp.mode') === 'saas', 404);
        [$l, $why] = LicenseAuth::resolve($r, 'Notifications réservées aux installations enregistrées.');
        abort_unless($l, 403, (string) $why);
        abort_unless(Push::account() !== null || Push::$sender !== null, 503, 'Notifications push non configurées sur la plateforme.');
        $d = $r->validate([
            'title' => 'required|string|max:200', 'body' => 'nullable|string|max:500', 'data' => 'nullable|array',
            'tokens' => 'required|array|min:1|max:200', 'tokens.*' => 'required|string|min:20|max:4096',
        ]);
        $key = 'hub-push:'.$l->id.':'.now()->format('YmdH');
        Cache::add($key, 0, now()->addHours(2));
        $used = (int) Cache::increment($key, count($d['tokens']));
        abort_if($used > self::HOURLY_LIMIT, 429, 'Trop de notifications envoyées cette heure-ci.');

        $data = array_map(fn ($v) => (string) $v, array_filter((array) ($d['data'] ?? []), fn ($v) => is_scalar($v) && $v !== ''));
        $data = array_slice($data, 0, 20, true);

        return ['results' => array_map(fn ($t) => Push::send($t, $d['title'], $d['body'] ?? null, $data), $d['tokens'])];
    }
}
