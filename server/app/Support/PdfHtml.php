<?php

namespace App\Support;

use Illuminate\Support\Facades\Http;

/**
 * HTML confié à TCPDF : TCPDF (version 6) télécharge lui-même les images distantes et suit les redirections, même vers
 * le réseau interne. Les images distantes sont donc récupérées ici, sous contrôle (serveurs publics, sans redirection,
 * taille limitée), puis intégrées ; les autres sources non sûres sont retirées.
 */
class PdfHtml
{
    public static function safe(string $html): string
    {
        if (stripos($html, '<img') === false) {
            return $html;
        }
        $cache = [];

        return (string) preg_replace_callback('#<img\b[^>]*>#i', function ($m) use (&$cache) {
            $tag = $m[0];
            if (! preg_match('#\bsrc\s*=\s*(["\'])(.*?)\1#is', $tag, $s)) {
                return $tag;
            }
            $src = html_entity_decode(trim($s[2]), ENT_QUOTES);
            if ($src === '' || str_starts_with($src, '@') || preg_match('#^data:image/(png|jpe?g|gif|webp);base64,#i', $src)) {
                return $tag;
            }
            if (preg_match('#^https?://#i', $src)) {
                $data = $cache[$src] ??= self::fetch($src);

                return $data === null ? '' : str_replace($s[0], 'src="@'.base64_encode($data).'"', $tag);
            }
            // Fichier local : seulement une image de l'application (dossier public, ou fichier déposé dans storage/app)
            $path = is_file($src) ? realpath($src) : realpath(public_path(ltrim(parse_url($src, PHP_URL_PATH) ?? '', '/')));
            $inside = fn ($dir) => ($d = realpath($dir)) && str_starts_with((string) $path, $d.DIRECTORY_SEPARATOR);
            if ($path && ($inside(public_path()) || $inside(storage_path('app'))) && preg_match('#\.(png|jpe?g|gif|webp)$#i', $path)) {
                return str_replace($s[0], 'src="@'.base64_encode((string) file_get_contents($path)).'"', $tag);
            }

            return '';
        }, $html);
    }

    protected static function fetch(string $url): ?string
    {
        // Image de l'application elle-même (logo déposé…) : lue sur le disque
        $app = parse_url((string) config('app.url'), PHP_URL_HOST);
        if ($app && strcasecmp((string) parse_url($url, PHP_URL_HOST), $app) === 0) {
            $path = realpath(public_path(ltrim((string) parse_url($url, PHP_URL_PATH), '/')));
            if ($path && str_starts_with($path, realpath(public_path()).DIRECTORY_SEPARATOR) && is_file($path)) {
                return (string) file_get_contents($path);
            }
        }
        try {
            $r = Http::withOptions(UrlGuard::pinned($url))->timeout(8)->get($url);
            $body = $r->successful() ? $r->body() : '';

            return $body !== '' && strlen($body) < 5 * 1024 * 1024 && @getimagesizefromstring($body) ? $body : null;
        } catch (\Throwable) {
            return null;
        }
    }
}
