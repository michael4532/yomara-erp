<?php

namespace App\Modules\Discussions;

use App\Licensing\LicenseClient;
use App\Models\User;
use Illuminate\Support\Facades\Http;

/**
 * Messagerie entre entreprises, côté serveur de l'entreprise. Plateforme Yomara (SaaS) : relais local.
 * Installation chez un client : relais de la plateforme, appelé avec la licence de l'installation.
 */
class ExternalChat
{
    public static function local(): bool
    {
        return config('erp.mode') === 'saas';
    }

    /** Raison pour laquelle le service n'est pas disponible sur ce serveur (null = disponible). */
    public static function unavailable(): ?string
    {
        if (self::local()) {
            return null;
        }

        return LicenseClient::key() ? null : 'Reliez d\'abord cette installation à votre compte Yomara (Société › Compte Yomara & modules) : la messagerie entre entreprises passe par la plateforme Yomara.';
    }

    public function call(User $u, string $op, array $data = []): array
    {
        $company = (string) ($u->company?->name ?? config('erp.name'));
        $payload = ['op' => $op, 'me' => ['id' => $u->id, 'name' => $u->name, 'job_title' => $u->job_title]] + $data;

        return $this->send((int) $u->company_id, $company, $payload);
    }

    /** Liste des employés ouverts par l'administrateur, envoyée au relais. */
    public function sync(int $companyId, string $company): array
    {
        $members = User::where('company_id', $companyId)->where('is_active', true)->where('xchat', true)->get(['id', 'name', 'job_title'])
            ->map(fn ($u) => ['id' => $u->id, 'name' => $u->name, 'job_title' => $u->job_title])->all();

        return $this->send($companyId, $company, ['op' => 'sync', 'members' => $members]);
    }

    protected function send(int $companyId, string $company, array $payload): array
    {
        if ($why = self::unavailable()) {
            throw new \DomainException($why);
        }
        if (self::local()) {
            return app(Hub::class)->handle('company', $companyId, $company, $payload);
        }
        try {
            $r = Http::timeout(15)->acceptJson()->withHeaders([
                'X-License-Key' => (string) LicenseClient::key(), 'X-License-Fingerprint' => LicenseClient::fingerprint(),
            ])->post(LicenseClient::server().'/api/hub/xchat', $payload + ['company' => $company]);
        } catch (\Throwable) {
            throw new \DomainException('Plateforme Yomara injoignable : vérifiez la connexion internet du serveur.');
        }
        if (! $r->successful()) {
            throw new \DomainException((string) ($r->json('message') ?: 'Messagerie entre entreprises indisponible (code '.$r->status().').'));
        }

        return (array) $r->json();
    }
}
