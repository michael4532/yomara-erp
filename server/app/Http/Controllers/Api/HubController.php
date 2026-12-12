<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Licensing\LicenseAuth;
use App\Modules\Discussions\Hub;
use Illuminate\Http\Request;

/** Plateforme Yomara : relais de la messagerie entre entreprises pour les installations sous licence. */
class HubController extends Controller
{
    public function xchat(Request $r, Hub $hub)
    {
        abort_unless(config('erp.mode') === 'saas', 404);
        [$lic, $why] = LicenseAuth::resolve($r, 'Messagerie entre entreprises réservée aux installations sous licence : reliez cette installation à votre compte Yomara.');
        abort_unless($lic, 403, (string) $why);
        $r->validate(['op' => 'required|string|max:20', 'company' => 'nullable|string|max:160', 'q' => 'nullable|string|max:100', 'body' => 'nullable|string|max:4000',
            'conversation_id' => 'nullable|string|max:40', 'member_id' => 'nullable|integer', 'after' => 'nullable|integer', 'members' => 'nullable|array|max:2000', 'me' => 'nullable|array']);
        $lic->forceFill(['last_seen_at' => now(), 'last_ip' => $r->ip()])->save();
        try {
            return $hub->handle('license', (int) $lic->id, (string) ($r->input('company') ?: $lic->installed_company ?: $lic->company_name), $r->all());
        } catch (\DomainException $e) {
            abort(422, $e->getMessage());
        }
    }
}
