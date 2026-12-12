<?php

namespace App\Http\Controllers\Api\Admin;

use App\Http\Controllers\Controller;
use App\Models\ActivityLog;
use App\Models\Company;
use App\Platform\CompanyTransfer;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Http;

/** Déménagement d'une société : export (plateforme) puis import (serveur du client). Super admin uniquement. */
class CompanyTransferController extends Controller
{
    public function __construct(protected CompanyTransfer $transfer) {}

    /** Plateforme : paquet de la société, lien de téléchargement (24 h) et code de transfert. */
    public function export(Request $r, int $id)
    {
        abort_unless(config('erp.mode') === 'saas', 404);
        $c = Company::findOrFail($id);
        $res = $this->transfer->export($c);
        ActivityLog::record('admin.company.exported', $c, ['size' => $res['size'], 'files' => $res['files']]);

        return [
            'url' => url('/transfer/'.$res['token']), 'key' => $res['key'], 'size' => $res['size'], 'files' => $res['files'],
            'rows' => array_sum($res['counts']), 'expires_at' => now()->addHours(CompanyTransfer::TTL_HOURS)->toIso8601String(),
        ];
    }

    /** Lien public du paquet (secret, 24 h). Les secrets du paquet restent illisibles sans le code de transfert. */
    public function download(string $token)
    {
        $p = CompanyTransfer::packagePath($token);
        abort_unless($p, 404, 'Lien de transfert expiré ou inconnu : refaites l\'export.');

        return response()->download($p, 'transfert-societe.zip', ['Content-Type' => 'application/zip', 'Cache-Control' => 'no-store']);
    }

    /** Serveur du client : récupère le paquet (lien ou fichier), vérifie le code puis remplace la société de l'installation. */
    public function import(Request $r)
    {
        abort_unless(config('erp.mode') === 'single', 422, 'L\'import d\'une société se fait sur une installation chez le client.');
        $v = $r->validate([
            'url' => 'nullable|url|max:500', 'file' => 'nullable|file|max:2097152', 'key' => 'required|string|max:100',
            'confirm' => 'required|string|in:REMPLACER', 'dry_run' => 'sometimes|boolean',
        ]);
        abort_unless(! empty($v['url']) || $r->hasFile('file'), 422, 'Donnez le lien de transfert ou le fichier du paquet.');
        @set_time_limit(0);
        $tmp = storage_path('app/transfers/import-'.bin2hex(random_bytes(8)).'.zip');
        @mkdir(dirname($tmp), 0775, true);
        try {
            if ($r->hasFile('file')) {
                $r->file('file')->move(dirname($tmp), basename($tmp));
            } else {
                $url = (string) $v['url'];
                abort_unless(preg_match('#^https://[^/]+/transfer/[A-Za-z0-9]{48}$#', $url), 422, 'Lien de transfert invalide : copiez-le tel qu\'affiché sur la plateforme.');
                $res = Http::timeout(600)->withOptions(['sink' => $tmp])->get($url);
                abort_unless($res->successful(), 422, 'Téléchargement du paquet refusé (code '.$res->status().') : le lien a peut-être expiré.');
            }
            try {
                if ($r->boolean('dry_run')) {
                    $m = $this->transfer->inspect($tmp);
                    $this->transfer->verify($m, (string) $v['key']);

                    return ['manifest' => collect($m)->except('check')->all()];
                }

                $out = $this->transfer->import($tmp, (string) $v['key'], (int) $r->user()->id);
            } catch (\DomainException $e) {
                abort(422, $e->getMessage());
            }

            return $out + ['message' => 'Société « '.$out['company'].' » importée.'];
        } finally {
            @unlink($tmp);
        }
    }
}
