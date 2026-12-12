<?php

namespace App\Licensing;

use App\Models\License;
use Illuminate\Http\Request;

/** Installation qui appelle la plateforme : clé active, liée à cet appareil (empreinte), envoyées dans les en-têtes. */
class LicenseAuth
{
    /** @return array{0: ?License, 1: ?string} */
    public static function resolve(Request $r, string $missing = 'Mises à jour réservées aux installations sous licence : reliez cette installation à votre compte Yomara (Paramètres › Licence).'): array
    {
        $key = trim((string) $r->header('X-License-Key'));
        $fp = trim((string) $r->header('X-License-Fingerprint'));
        if ($key === '' || $fp === '') {
            return [null, $missing];
        }
        $l = License::where('key', LicenseIssuer::normalize($key))->first();
        if (! $l) {
            return [null, 'Clé de licence inconnue : vérifiez la licence de cette installation.'];
        }
        if ($l->status !== 'active') {
            return [null, $l->status === 'unused' ? 'Licence pas encore activée sur cette installation.' : 'Licence suspendue ou révoquée : contactez Yomara pour recevoir les mises à jour.'];
        }
        if (! $l->fingerprint || ! hash_equals((string) $l->fingerprint, $fp)) {
            return [null, 'Cette licence est utilisée sur un autre appareil : les mises à jour lui sont réservées.'];
        }

        return [$l, null];
    }
}
