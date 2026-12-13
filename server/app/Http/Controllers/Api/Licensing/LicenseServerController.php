<?php

namespace App\Http\Controllers\Api\Licensing;

use App\Http\Controllers\Controller;
use App\Licensing\LicenseIssuer;
use App\Licensing\LicenseSigner;
use Illuminate\Http\Request;

/** Points d'entrée publics appelés par les installations sous licence (plateforme SaaS uniquement). */
class LicenseServerController extends Controller
{
    public function __construct(protected LicenseIssuer $issuer)
    {
        abort_unless(config('erp.mode') === 'saas', 404);
    }

    protected function input(Request $r): array
    {
        return $r->validate([
            'key' => 'required|string|max:40',
            'fingerprint' => 'required|string|size:64',
            'device' => 'nullable|array',
            'device.*' => 'nullable',
        ]);
    }

    public function activate(Request $r)
    {
        if (! LicenseSigner::ready()) {
            return response()->json(['message' => 'La plateforme Yomara n\'a pas encore activé la signature des licences. Réessayez plus tard.'], 503);
        }
        $d = $this->input($r);
        [$code, $body] = $this->issuer->activate($d['key'], $d['fingerprint'], (array) ($d['device'] ?? []), $r->ip());

        return response()->json($body, $code);
    }

    public function heartbeat(Request $r)
    {
        if (! LicenseSigner::ready()) {
            return response()->json(['message' => 'La plateforme Yomara n\'a pas encore activé la signature des licences. Réessayez plus tard.'], 503);
        }
        $d = $this->input($r);
        [$code, $body] = $this->issuer->heartbeat($d['key'], $d['fingerprint'], (array) ($d['device'] ?? []), $r->ip());

        return response()->json($body, $code);
    }

    /**
     * Une installation se relie au compte en ligne de son administrateur : la clé est créée (ou retrouvée
     * pour le même appareil) sans que le client ait à la manipuler.
     */
    public function link(Request $r)
    {
        if (! LicenseSigner::ready()) {
            return response()->json(['message' => 'La plateforme Yomara n\'a pas encore activé la signature des licences. Réessayez plus tard.'], 503);
        }
        $d = $r->validate(['email' => 'required|email', 'password' => 'required|string', 'fingerprint' => 'required|string|size:64', 'device' => 'nullable|array',
            'challenge' => 'nullable|string|size:48', 'code' => 'nullable|string|max:20']);
        // Plafond par compte, quelle que soit l'adresse IP : pas de devinette de mot de passe par cette porte
        $key = 'lic-link|'.strtolower(trim($d['email']));
        if (\Illuminate\Support\Facades\RateLimiter::tooManyAttempts($key, 10)) {
            return response()->json(['message' => 'Trop d\'essais pour ce compte. Réessayez dans '.ceil(\Illuminate\Support\Facades\RateLimiter::availableIn($key) / 60).' minute(s).'], 429);
        }
        $user = \App\Models\User::where('email', strtolower($d['email']))->where('is_active', true)->first();
        if (! $user || ! \Illuminate\Support\Facades\Hash::check($d['password'], $user->password)) {
            \Illuminate\Support\Facades\RateLimiter::hit($key, 900);

            return response()->json(['message' => 'E-mail ou mot de passe incorrect. Utilisez le compte créé sur '.rtrim(config('app.url'), '/').'.'], 422);
        }
        // Double authentification : le mot de passe seul ne suffit pas à relier une installation (clé de licence)
        if (\App\Support\TwoFactor::enabled($user)) {
            if (empty($d['challenge']) || empty($d['code'])) {
                return response()->json(\App\Support\TwoFactor::challenge($user, 'installation', 'license') + [
                    'message' => 'Saisissez le code de double authentification de ce compte. Installation plus ancienne : mettez-la à jour, ou reliez-la avec une clé de licence.',
                ], 409);
            }
            try {
                $ok = \App\Support\TwoFactor::verifyChallenge($d['challenge'], $d['code']);
            } catch (\DomainException $e) {
                \Illuminate\Support\Facades\RateLimiter::hit($key, 900);

                return response()->json(['message' => $e->getMessage()], 422);
            }
            abort_unless($ok['user']->id === $user->id, 422, 'Code expiré : recommencez.');
        }
        \Illuminate\Support\Facades\RateLimiter::clear($key);
        $owner = \App\Models\Company::find($user->company_id);
        if (! $owner || ! ($user->is_super_admin || $user->hasPermission('core.settings.manage'))) {
            return response()->json(['message' => 'Seul un administrateur du compte peut relier une installation.'], 403);
        }
        $l = \App\Models\License::where('owner_company_id', $owner->id)->where('fingerprint', $d['fingerprint'])->where('status', '!=', 'revoked')->first();
        // Installation enregistrée automatiquement (licence gratuite tenue par Yomara) : elle passe sur ce compte avec ses modules
        $registered = $l ? null : \App\Models\License::where('owner_company_id', self::registryOwner()?->id ?? 0)->where('fingerprint', $d['fingerprint'])->where('status', '!=', 'revoked')->first();
        if ($registered && $registered->owner_company_id !== $owner->id) {
            $registered->forceFill(['owner_company_id' => $owner->id, 'created_by' => $user->id])->save();
            if ($registered->company) {
                $registered->company->forceFill(['settings' => array_merge((array) $registered->company->settings, ['license_owner_id' => $owner->id])])->save();
            }
            $registered->log('transferred', ['to' => $owner->name, 'by' => $user->name], $r->ip());
            $l = $registered;
        }
        $fresh = (bool) $registered || ! $l;
        if (! $l) {
            $dev = (array) ($d['device'] ?? []);
            $target = match (strtolower((string) ($dev['os'] ?? ''))) { 'darwin' => 'mac', 'windows' => 'windows', default => 'server' };
            try {
                $l = $this->issuer->create($owner, $user, (string) ($dev['company'] ?? $owner->name) ?: $owner->name, $target, 'Reliée automatiquement depuis l\'installation');
            } catch (\DomainException $e) {
                return response()->json(['message' => $e->getMessage()], 422);
            }
        }

        // Liée tout de suite à cet appareil
        [$code, $body] = $this->issuer->activate($l->key, $d['fingerprint'], (array) ($d['device'] ?? []), $r->ip());
        if ($code !== 200) {
            return response()->json($body, $code);
        }

        if ($fresh) {
            \App\Support\AdminAlerts::notify('license', 'Installation reliée : '.$l->company_name, $owner->name.' a relié son installation à son compte Yomara ('.$user->name.').', (string) $l->id, [
                'module' => 'admin_licenses', 'rows' => ['Installation' => $l->company_name, 'Compte' => $owner->name, 'Par' => $user->name.' ('.$user->email.')', 'Adresse' => $l->install_url ?: '—'],
            ]);
        }

        return ['key' => $l->key, 'installation' => $l->company_name];
    }

    /** Compte Yomara qui tient les licences des installations enregistrées automatiquement : celui de l'éditeur. */
    public static function registryOwner(): ?\App\Models\Company
    {
        $id = (int) \App\Models\PlatformSetting::get('license.registry_owner_id', 0);
        if ($id && ($c = \App\Models\Company::withoutGlobalScopes()->find($id))) {
            return $c;
        }
        $admin = \App\Models\User::withoutGlobalScopes()->where('is_super_admin', true)->where('is_active', true)->orderBy('id')->first();

        return $admin ? \App\Models\Company::withoutGlobalScopes()->find($admin->company_id) : null;
    }

    /**
     * Installation qui s'enregistre d'elle-même (fin d'installation, avec l'accord de l'administrateur) :
     * licence gratuite liée à cet appareil, sans compte en ligne. L'éditeur est prévenu.
     */
    public function register(Request $r)
    {
        abort_unless(config('erp.mode') === 'saas', 404);
        if (! LicenseSigner::ready()) {
            return response()->json(['message' => 'La plateforme Yomara n\'a pas encore activé la signature des licences. Réessayez plus tard.'], 503);
        }
        $d = $r->validate([
            'company_name' => 'required|string|max:160', 'admin_name' => 'nullable|string|max:160', 'email' => 'required|email|max:190',
            'phone' => 'nullable|string|max:40', 'fingerprint' => 'required|string|size:64', 'device' => 'nullable|array', 'consent' => 'accepted',
        ]);
        $owner = self::registryOwner();
        abort_unless($owner, 503, 'Plateforme Yomara pas encore configurée.');
        $dev = (array) ($d['device'] ?? []);
        $dev['company'] = $d['company_name'];
        // Déjà enregistrée (réinstallation sur le même serveur) : même licence
        $l = \App\Models\License::where('fingerprint', $d['fingerprint'])->where('status', '!=', 'revoked')->orderByDesc('id')->first();
        $new = false;
        if (! $l) {
            $target = match (strtolower((string) ($dev['os'] ?? ''))) { 'darwin' => 'mac', 'windows' => 'windows', default => 'server' };
            $l = $this->issuer->create($owner, null, $d['company_name'], $target, 'Enregistrée automatiquement à l\'installation', true);
            $new = true;
        }
        // Coordonnées du client : reçus et notifications de ses achats
        if ($l->company) {
            $l->company->forceFill(['email' => strtolower($d['email']), 'phone' => $d['phone'] ?? $l->company->phone,
                'settings' => array_merge((array) $l->company->settings, ['contact_name' => $d['admin_name'] ?? null, 'registered' => true])])->save();
        }
        [$code, $body] = $this->issuer->activate($l->key, $d['fingerprint'], $dev, $r->ip());
        if ($code !== 200) {
            return response()->json($body, $code);
        }
        if ($new) {
            $url = (string) ($dev['url'] ?? '');
            rescue(fn () => \App\Platform\PlatformNotifier::admins('Nouvelle installation : '.$d['company_name'],
                $d['company_name'].' a installé Yomara ERP'.($url ? ' sur '.$url : '').'.', 'license:'.$l->id,
                ['Entreprise' => $d['company_name'], 'Contact' => trim(($d['admin_name'] ?? '').' — '.$d['email'], ' —'), 'Adresse' => $url ?: '—', 'Version' => (string) ($dev['version'] ?? '—')],
                'admin_licenses'), null, false);
        }

        return ['key' => $l->key, 'installation' => $l->company_name];
    }

    public function publicKey()
    {
        return ['public_key' => LicenseSigner::publicKey(), 'algorithm' => 'ed25519'];
    }
}
