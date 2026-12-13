<?php

namespace App\Support;

use App\Models\AppNotification;
use App\Models\User;
use App\Platform\PlatformNotifier;
use Illuminate\Support\Facades\Cache;

/**
 * Alertes pour l'équipe de la plateforme (super administrateurs) : notification dans l'ERP, sur le téléphone (push)
 * et par e-mail (adresse de l'éditeur + super administrateurs).
 *
 * Options : module (écran ouvert), mail (false = pas d'e-mail), rows (tableau dans l'e-mail),
 * throttle (minutes : au plus un e-mail par clé throttle_key pendant ce délai ; le push part toujours).
 */
class AdminAlerts
{
    public static function notify(string $type, string $title, ?string $body = null, ?string $ref = null, array $o = []): void
    {
        $module = $o['module'] ?? 'admin_site';
        rescue(function () use ($type, $title, $body, $ref, $module) {
            User::withoutGlobalScopes()->where('is_super_admin', true)->where('is_active', true)->get(['id', 'company_id'])
                ->groupBy('company_id')
                ->each(fn ($users, $companyId) => AppNotification::send((int) $companyId, $users->pluck('id'), $type, $title, $body, $module, $ref));
        }, null, false);

        if (($o['mail'] ?? true) === false) {
            return;
        }
        $minutes = (int) ($o['throttle'] ?? 0);
        if ($minutes > 0 && ! Cache::add('admin-alert-mail:'.($o['throttle_key'] ?? $type.':'.$ref), 1, now()->addMinutes($minutes))) {
            return;
        }
        rescue(fn () => PlatformNotifier::mailAdmins($title, $body, (array) ($o['rows'] ?? []), $module), null, false);
    }

    /** Nouvelle société inscrite (site ou application). */
    public static function newCompany($company, $user, $plan, string $from): void
    {
        if (! $company) {
            return;
        }
        $trial = $company->status === 'trial' && $company->trial_ends_at ? 'essai jusqu\'au '.$company->trial_ends_at->format('d/m/Y') : ($company->status ?? '');
        self::notify('signup', 'Nouvelle inscription : '.$company->name, ($user?->name ?? '').' vient de créer son espace'.($plan ? ' (formule '.$plan->name.')' : '').'.', (string) $company->id, [
            'module' => 'admin_companies',
            'rows' => ['Société' => $company->name, 'Responsable' => $user?->name, 'E-mail' => $user?->email, 'Téléphone' => $company->phone ?: '—',
                'Formule' => $plan?->name ?? '—', 'Statut' => $trial, 'Inscrit depuis' => $from === 'app' ? 'l\'application' : 'le site'],
        ]);
    }

    /** Demande d'aide (support) : nouvelle conversation ou nouveau message d'une entreprise. */
    public static function support(int $convId, string $company, string $author, string $subject, string $body, bool $new, ?string $priority = null, ?string $category = null, string $via = 'ERP en ligne'): void
    {
        $rows = ['Société' => $company, 'De' => $author, 'Sujet' => $subject];
        if ($category) {
            $rows['Catégorie'] = $category;
        }
        if ($priority && $priority !== 'normal') {
            $rows['Priorité'] = ['low' => 'Basse', 'high' => 'Haute', 'urgent' => 'URGENTE'][$priority] ?? $priority;
        }
        $rows['Depuis'] = $via;
        self::notify('support', ($new ? 'Nouvelle demande d\'aide : ' : 'Support · ').$company.' — '.$subject, $author.' : '.\Illuminate\Support\Str::limit(trim($body), $new ? 600 : 400), (string) $convId, [
            'module' => 'admin_support', 'rows' => $rows,
            // nouvelle demande : e-mail à chaque fois ; réponses dans la même conversation : un e-mail au plus toutes les 10 min
            'throttle' => $new ? 0 : 10, 'throttle_key' => 'support:'.$convId,
        ]);
    }
}
