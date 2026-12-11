<?php

namespace App\Support;

/**
 * Ouverture d'images envoyées par les utilisateurs : refuse les « bombes » (petit fichier, image gigantesque
 * une fois décompressée) qui épuiseraient la mémoire du serveur.
 */
class ImageGuard
{
    public const MAX_PIXELS = 40_000_000; // 40 mégapixels (≈ 160 Mo en mémoire une fois ouverte)

    public static function safe(string $data, int $maxPixels = self::MAX_PIXELS): bool
    {
        $info = @getimagesizefromstring($data);

        return is_array($info) && $info[0] > 0 && $info[1] > 0 && $info[0] * $info[1] <= $maxPixels;
    }

    /** Image GD, ou null si illisible ou trop grande. */
    public static function open(string $data, int $maxPixels = self::MAX_PIXELS)
    {
        if (! function_exists('imagecreatefromstring') || ! self::safe($data, $maxPixels)) {
            return null;
        }

        return @imagecreatefromstring($data) ?: null;
    }
}
