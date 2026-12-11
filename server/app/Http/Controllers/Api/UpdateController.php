<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Services\Updates\Publisher;
use App\Services\Updates\Updater;
use Illuminate\Http\Request;
use App\Licensing\LicenseIssuer;
use App\Models\License;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\URL;

/** Mises à jour : diffusion publique (plateforme) et mise à jour de l'installation (administrateur). */
class UpdateController extends Controller
{
    // ---------- Côté plateforme (public) ----------

    /**
     * Licence de l'installation qui demande une mise à jour : clé active, liée à cet appareil (empreinte).
     * Envoyées dans les en-têtes (jamais dans l'adresse, qui finit dans les journaux des serveurs).
     *
     * @return array{0: ?License, 1: ?string}
     */
    protected function license(Request $r): array
    {
        $key = trim((string) $r->header('X-License-Key'));
        $fp = trim((string) $r->header('X-License-Fingerprint'));
        if ($key === '' || $fp === '') {
            return [null, 'Mises à jour réservées aux installations sous licence : reliez cette installation à votre compte Yomara (Paramètres › Licence).'];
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

    public function latest(Request $r, Publisher $p)
    {
        abort_unless(config('erp.updates.publisher'), 404);
        $p->recordInstallation($r->query(), $r->ip());
        [$lic, $why] = $this->license($r);
        if (! $lic) {
            return ['latest' => null, 'license' => ['ok' => false, 'message' => $why]];
        }
        $lic->forceFill(['last_seen_at' => now(), 'last_ip' => $r->ip()] + ($r->query('version') ? ['app_version' => mb_substr((string) $r->query('version'), 0, 30)] : []))->save();
        $latest = $p->latest((string) $r->query('channel', 'stable'), $r->query('version'));
        if ($latest) {
            // Lien de téléchargement personnel, valable quelques heures, lié à cette licence
            $rel = DB::table('upd_releases')->where('sha256', $latest['sha256'])->where('published', true)->first();
            $latest['download'] = URL::temporarySignedRoute('updates.download', now()->addHours(12), ['id' => $rel->id, 'sha' => $rel->sha256, 'lic' => $lic->id]);
        }

        return ['latest' => $latest, 'license' => ['ok' => true]];
    }

    public function download(Request $r, int $id, string $sha)
    {
        abort_unless(config('erp.updates.publisher'), 404);
        // Lien signé (délivré par « latest » à une licence valide) et licence toujours active
        abort_unless($r->hasValidSignature(), 403, 'Lien de mise à jour expiré : relancez la vérification des mises à jour.');
        $lic = License::find((int) $r->query('lic'));
        abort_unless($lic && $lic->status === 'active', 403, 'Licence suspendue ou révoquée.');
        $rel = DB::table('upd_releases')->where('id', $id)->where('sha256', $sha)->where('published', true)->first();
        abort_unless($rel && is_file($rel->path), 404);
        DB::table('upd_releases')->where('id', $id)->increment('downloads');
        $lic->log('update_download', ['version' => $rel->version], $r->ip());

        return response()->download($rel->path, basename($rel->path), ['Content-Type' => 'application/zip']);
    }

    // ---------- Côté installation ----------

    protected function authorizeUpdate(Request $r): void
    {
        $u = $r->user();
        abort_unless($u && ($u->is_super_admin || (config('erp.mode') !== 'saas' && $u->hasPermission('core.settings.manage'))), 403, 'Réservé à l\'administrateur du logiciel.');
    }

    public function status(Request $r, Updater $u)
    {
        $this->authorizeUpdate($r);

        return $u->status($r->boolean('force')) + ['history' => DB::table('upd_history')->latest('id')->limit(10)->get()];
    }

    public function preflight(Request $r, Updater $u)
    {
        $this->authorizeUpdate($r);

        return $u->preflight();
    }

    public function install(Request $r, Updater $u)
    {
        $this->authorizeUpdate($r);
        try {
            return $u->install($r->user()->id);
        } catch (\DomainException $e) {
            abort(422, $e->getMessage());
        }
    }

    public function finish(Request $r, Updater $u)
    {
        $this->authorizeUpdate($r);
        try {
            return $u->finish();
        } catch (\DomainException $e) {
            abort(422, $e->getMessage());
        }
    }

    public function rollback(Request $r, Updater $u)
    {
        $this->authorizeUpdate($r);
        $res = $u->rollback();
        abort_unless($res['ok'], 422, implode(' ', $res['log']));

        return $res;
    }
}
