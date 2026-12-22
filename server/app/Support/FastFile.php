<?php

namespace App\Support;

use Illuminate\Http\Request;

/**
 * Envoi rapide d'un fichier déposé (Documents, YoChat) :
 * - empreinte (ETag) : un document déjà ouvert et inchangé n'est pas retéléchargé (réponse 304, quelques octets) ;
 * - compression gzip à l'envoi pour les formats qui s'y prêtent (PDF non compressés, CSV, texte, anciens .doc/.xls…),
 *   gardée en cache sur le serveur : elle n'est calculée qu'une fois par fichier.
 * Les lectures par morceaux (vidéo, audio) restent servies telles quelles.
 */
class FastFile
{
    /** Formats déjà compressés : rien à gagner. */
    protected const PACKED = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'avif', 'mp4', 'mov', 'webm', 'mkv', 'avi', 'mp3', 'ogg', 'oga', 'opus', 'm4a', 'aac',
        'zip', 'rar', '7z', 'gz', 'bz2', 'xz', 'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp', 'epub', 'apk', 'ipa', 'msix', 'dmg', 'woff', 'woff2'];

    public static function response(Request $r, string $local, array $headers, ?string $etag = null, bool $deleteAfter = false)
    {
        if ($etag) {
            $tag = '"'.substr(preg_replace('/[^A-Za-z0-9]/', '', $etag), 0, 64).'"';
            $headers['ETag'] = $tag;
            $headers['Cache-Control'] ??= 'private, no-cache';
            $match = array_map('trim', explode(',', (string) $r->headers->get('If-None-Match')));
            if (in_array($tag, $match, true) || in_array('W/'.$tag, $match, true)) {
                if ($deleteAfter) {
                    @unlink($local);
                }

                return response('', 304, array_intersect_key($headers, array_flip(['ETag', 'Cache-Control'])));
            }
        }
        $gz = self::gzipped($r, $local, $headers, $etag);
        if ($gz) {
            if ($deleteAfter) {
                @unlink($local);
            }

            return response()->file($gz, $headers + ['Content-Encoding' => 'gzip', 'Vary' => 'Accept-Encoding', 'Accept-Ranges' => 'none']);
        }
        $res = response()->file($local, $headers);

        return $deleteAfter ? $res->deleteFileAfterSend(true) : $res;
    }

    /** Version gzip en cache (créée si utile), ou null : client sans gzip, lecture par morceaux, format déjà compressé, gain trop faible. */
    protected static function gzipped(Request $r, string $local, array $headers, ?string $etag): ?string
    {
        if ($r->headers->has('Range') || ! str_contains(strtolower((string) $r->headers->get('Accept-Encoding')), 'gzip') || ! function_exists('gzencode')) {
            return null;
        }
        $name = '';
        if (preg_match('/filename="([^"]*)"/', (string) ($headers['Content-Disposition'] ?? ''), $m)) {
            $name = $m[1];
        }
        $ext = strtolower(pathinfo($name ?: $local, PATHINFO_EXTENSION));
        $size = @filesize($local) ?: 0;
        if (in_array($ext, self::PACKED, true) || $size < 4096 || $size > 40 * 1024 * 1024) {
            return null;
        }
        $mime = strtolower((string) ($headers['Content-Type'] ?? ''));
        if (preg_match('#^(image|video|audio)/#', $mime) && ! str_contains($mime, 'svg')) {
            return null;
        }
        $dir = storage_path('app/gzcache');
        $key = hash('sha256', ($etag ?: $local.'|'.@filemtime($local)).'|'.$size);
        $gz = $dir.'/'.$key.'.gz';
        if (is_file($gz)) {
            @touch($gz);

            return $gz;
        }
        if (is_file($gz.'.none')) {
            return null;
        }
        @mkdir($dir, 0775, true);
        $data = gzencode((string) file_get_contents($local), 6);
        if ($data === false || strlen($data) > $size * 0.9) {
            @file_put_contents($gz.'.none', '');

            return null;
        }
        $tmp = $gz.'.'.bin2hex(random_bytes(4));
        file_put_contents($tmp, $data);
        rename($tmp, $gz);

        return $gz;
    }

    /** Ménage : versions compressées non servies depuis une semaine. */
    public static function prune(int $days = 7): int
    {
        $n = 0;
        foreach (glob(storage_path('app/gzcache/*')) ?: [] as $f) {
            if (@filemtime($f) < time() - $days * 86400 && @unlink($f)) {
                $n++;
            }
        }

        return $n;
    }
}
