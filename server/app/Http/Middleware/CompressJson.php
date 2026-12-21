<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Réponses JSON volumineuses compressées (gzip) quand le client l'accepte : navigateur et applications
 * décompressent d'eux-mêmes. Les hébergements mutualisés ne compressent pas toujours le JSON ;
 * une page de YoMail passe ainsi de 8 Mo à environ 1 Mo sur un téléphone en 4G.
 */
class CompressJson
{
    public function handle(Request $request, Closure $next): Response
    {
        $response = $next($request);
        if (! function_exists('gzencode')
            || $response->headers->has('Content-Encoding')
            || $response instanceof \Symfony\Component\HttpFoundation\StreamedResponse
            || $response instanceof \Symfony\Component\HttpFoundation\BinaryFileResponse
            || ! str_contains((string) $request->header('Accept-Encoding'), 'gzip')
            || ! str_contains((string) $response->headers->get('Content-Type'), 'json')) {
            return $response;
        }
        $body = $response->getContent();
        if (! is_string($body) || strlen($body) < 32_768) {
            return $response;
        }
        $gz = gzencode($body, 5);
        if ($gz === false) {
            return $response;
        }
        $response->setContent($gz);
        $response->headers->set('Content-Encoding', 'gzip');
        $response->headers->set('Content-Length', (string) strlen($gz));
        $response->headers->set('Vary', trim(($response->headers->get('Vary') ? $response->headers->get('Vary').', ' : '').'Accept-Encoding', ', '));

        return $response;
    }
}
