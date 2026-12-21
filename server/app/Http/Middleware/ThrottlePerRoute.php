<?php

namespace App\Http\Middleware;

use Illuminate\Routing\Middleware\ThrottleRequests;

/**
 * « throttle:10,1 » compté par route : par défaut, Laravel partage un seul compteur entre toutes les routes
 * limitées d'un même utilisateur (ou d'une même adresse IP). L'enregistrement du jeton push, le profil, la licence,
 * l'assistant… remplissaient alors le quota de « Renvoyer l'e-mail de bienvenue » et donnaient « Too Many Attempts »
 * à un administrateur qui configurait simplement son équipe. Les limiteurs nommés (login, 2FA…) ne changent pas.
 */
class ThrottlePerRoute extends ThrottleRequests
{
    protected function resolveRequestSignature($request)
    {
        $route = $request->route();

        return parent::resolveRequestSignature($request).'|'.sha1($request->method().' '.($route?->uri() ?? $request->path()));
    }
}
