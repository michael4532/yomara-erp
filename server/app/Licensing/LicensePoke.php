<?php

namespace App\Licensing;

use App\Models\Company;
use App\Models\License;
use App\Support\UrlGuard;
use Illuminate\Support\Facades\Http;

/**
 * Plateforme : quand les modules d'une licence changent (achat validé, activation manuelle, formule, suspension),
 * le serveur du client est prévenu aussitôt ; il va lui-même chercher sa licence signée (rien n'est envoyé ici).
 */
class LicensePoke
{
    /** @var array<int, true> sociétés « licence » à prévenir à la fin de la requête */
    protected static array $pending = [];

    protected static bool $hooked = false;

    public static function company(?int $companyId): void
    {
        if (! $companyId || config('erp.mode') !== 'saas') {
            return;
        }
        static::$pending[$companyId] = true;
        if (! static::$hooked) {
            static::$hooked = true;
            app()->terminating(fn () => static::flush());
        }
    }

    public static function flush(): void
    {
        $ids = array_keys(static::$pending);
        static::$pending = [];
        static::$hooked = false;
        if (! $ids) {
            return;
        }
        $licenses = License::whereIn('company_id', $ids)->where('status', '!=', 'unused')->whereNotNull('install_url')->get();
        foreach ($licenses as $l) {
            static::send($l);
        }
    }

    public static function send(License $l): bool
    {
        $url = rtrim((string) $l->install_url, '/');
        if (! preg_match('#^https?://[^/]+#', $url)) {
            return false;
        }
        try {
            $target = $url.'/api/license/poke';
            $r = Http::timeout(4)->connectTimeout(3)->acceptJson()->withOptions(UrlGuard::pinned($target))->post($target, ['ref' => substr((string) $l->key, -5)]);

            return $r->successful();
        } catch (\Throwable) {
            return false; // installation éteinte ou injoignable : elle se mettra à jour à sa vérification suivante
        }
    }

    /** Une société est-elle la société « licence » d'une installation ? */
    public static function isLicenseCompany(?int $companyId): bool
    {
        return $companyId && Company::withoutGlobalScopes()->whereKey($companyId)->value('status') === 'license';
    }
}
