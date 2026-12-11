<?php

namespace App\Support;

use App\Models\AppNotification;
use App\Models\User;

/** Alertes pour l'équipe de la plateforme (super administrateurs) : notification dans l'ERP et sur le téléphone. */
class AdminAlerts
{
    public static function notify(string $type, string $title, ?string $body = null, ?string $ref = null): void
    {
        rescue(function () use ($type, $title, $body, $ref) {
            User::where('is_super_admin', true)->where('is_active', true)->get(['id', 'company_id'])
                ->groupBy('company_id')
                ->each(fn ($users, $companyId) => AppNotification::send((int) $companyId, $users->pluck('id'), $type, $title, $body, 'admin_site', $ref));
        }, null, false);
    }
}
