<?php

use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;
use Illuminate\Support\Facades\Route;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        api: __DIR__.'/../routes/api.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
        then: function () {
            // Assistant d'installation : hors du groupe "web" (pas de session ni
            // de cookies chiffrés, car APP_KEY n'existe pas encore à ce stade).
            Route::middleware([])->group(base_path('routes/install.php'));
        },
    )
    ->withMiddleware(function (Middleware $middleware): void {
        // Désinscription « en un clic » depuis les messageries (RFC 8058) : pas de jeton CSRF
        $middleware->validateCsrfTokens(except: ['m/u/*', 'c/u/*', 'f/*', 'site/*', 'avis/*', 'note/*', 'q/*', 'lp/*']);
        // Sites vitrines servis par sous-domaine ou par le domaine du client (avant le routage)
        $middleware->append(\App\Http\Middleware\ServeSiteByHost::class);
        $middleware->prepend(\App\Http\Middleware\SecurityHeaders::class);
        // Pas de page de connexion Laravel : un invité reçoit un 401 JSON (API) ou est renvoyé vers l'application
        $middleware->redirectGuestsTo(fn ($request) => $request->is('api/*') ? null : url('/app/'));
        $middleware->api(append: [\App\Http\Middleware\ApiKeyScope::class, \App\Http\Middleware\SetLocale::class, \App\Http\Middleware\Idempotency::class]);
        $middleware->api(prepend: [\App\Http\Middleware\CompressJson::class]); // en dernier sur la réponse : rien ne la relit après
        $middleware->alias([
            'installed' => \App\Http\Middleware\EnsureInstalled::class,
            'tenant' => \App\Http\Middleware\SetTenant::class,
            'presence' => \App\Http\Middleware\TrackPresence::class,
            'twofactor' => \App\Http\Middleware\RequireTwoFactorSetup::class,
            'pwchange' => \App\Http\Middleware\RequirePasswordChange::class,
            'module' => \App\Http\Middleware\RequireModule::class,
            'perm' => \App\Http\Middleware\RequirePermission::class,
            'superadmin' => \App\Http\Middleware\SuperAdminOnly::class,
            'weblang' => \App\Http\Middleware\WebLocale::class,
            'throttle' => \App\Http\Middleware\ThrottlePerRoute::class, // un compteur par route, pas un seul pour toutes
        ]);
        $middleware->web(prepend: [\App\Http\Middleware\EnsureInstalled::class]);
        // L'app Flutter (bureau / web sur un autre domaine) appelle l'API : CORS ouvert sur /api.
        // Proxys de confiance : seulement ceux déclarés (TRUSTED_PROXIES, ex. adresses Cloudflare). Sinon, les en-têtes
        // X-Forwarded-* d'un visiteur sont ignorés : impossible de changer d'adresse IP pour contourner les limites.
        $proxies = array_values(array_filter(array_map('trim', explode(',', (string) env('TRUSTED_PROXIES', '')))));
        if ($proxies) {
            $middleware->trustProxies(at: $proxies === ['*'] ? '*' : $proxies,
                headers: \Illuminate\Http\Request::HEADER_X_FORWARDED_FOR | \Illuminate\Http\Request::HEADER_X_FORWARDED_PROTO | \Illuminate\Http\Request::HEADER_X_FORWARDED_PORT);
        }
    })
    ->withExceptions(function (Exceptions $exceptions): void {
        $exceptions->shouldRenderJsonWhen(fn ($request) => $request->is('api/*') || $request->expectsJson());
        // « No query results for model … » : message compréhensible (l'élément a été supprimé entre-temps)
        $exceptions->render(function (\Symfony\Component\HttpKernel\Exception\NotFoundHttpException $e, $request) {
            if ($e->getPrevious() instanceof \Illuminate\Database\Eloquent\ModelNotFoundException && ($request->is('api/*') || $request->expectsJson())) {
                return response()->json(['message' => 'Élément introuvable : il a peut-être été supprimé entre-temps. Actualisez l\'écran.'], 404);
            }
        });
        // « Too Many Attempts. » : message en français avec le délai d'attente
        $exceptions->render(function (\Illuminate\Http\Exceptions\ThrottleRequestsException $e, $request) {
            if ($request->is('api/*') || $request->expectsJson()) {
                $wait = max(1, (int) ($e->getHeaders()['Retry-After'] ?? 60));
                $when = $wait >= 60 ? (int) ceil($wait / 60).' min' : $wait.' s';

                return response()->json(['message' => 'Trop de demandes en peu de temps pour cette action : réessayez dans '.$when.'.'], 429, $e->getHeaders());
            }
        });
    })->create();
