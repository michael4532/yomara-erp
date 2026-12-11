<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

/**
 * Mot de passe défini par un administrateur (création du compte, réinitialisation) : tant que l'employé n'a pas
 * choisi le sien, seuls le compte, la déconnexion, le changement de mot de passe et la double authentification
 * restent accessibles. Les clés d'API (intégrations) ne sont pas concernées.
 */
class RequirePasswordChange
{
    protected const OPEN = ['api/auth/me', 'api/auth/logout', 'api/auth/password', 'api/auth/2fa', 'api/auth/2fa/*', 'api/me/push-token'];

    public function handle(Request $request, Closure $next)
    {
        $u = $request->user();
        $token = $u?->currentAccessToken();
        $isApiKey = $token instanceof \Laravel\Sanctum\PersonalAccessToken && ! in_array('*', (array) $token->abilities, true);
        if ($u && ! $isApiKey && $u->must_change_password && ! $request->is(...self::OPEN)) {
            return response()->json([
                'code' => 'password_change_required',
                'message' => 'Choisissez votre mot de passe personnel pour continuer.',
            ], 403);
        }

        return $next($request);
    }
}
