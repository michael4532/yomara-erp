<?php

namespace App\Support;

/** Vignettes JPEG (480 px) : images avec GD, première image d'une vidéo avec ffmpeg quand le serveur en dispose. */
class Thumbnailer
{
    public const SIZE = 480;

    public static function image(string $local): ?string
    {
        if (! function_exists('imagecreatefromstring') || filesize($local) > 40 * 1048576) {
            return null;
        }
        // Image énorme (ex. 20 000 × 20 000 px) : GD la décompresserait entièrement en mémoire, l'icône suffit
        $info = @getimagesize($local);
        if (! $info || ($info[0] * $info[1]) > 40_000_000) {
            return null;
        }
        $img = @imagecreatefromstring((string) file_get_contents($local));

        return $img ? self::jpeg($img) : null;
    }

    public static function videoFrame(string $local): ?string
    {
        $ffmpeg = self::ffmpeg();
        if (! $ffmpeg || ! function_exists('proc_open')) {
            return null;
        }
        $out = tempnam(sys_get_temp_dir(), 'thumb').'.jpg';
        try {
            foreach (['00:00:01', '00:00:00'] as $at) {
                $cmd = [$ffmpeg, '-hide_banner', '-loglevel', 'error', '-y', '-ss', $at, '-i', $local, '-frames:v', '1', '-vf', 'scale='.self::SIZE.':-2', '-q:v', '5', $out];
                $p = @proc_open($cmd, [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
                if (! is_resource($p)) {
                    return null;
                }
                stream_get_contents($pipes[1]);
                stream_get_contents($pipes[2]);
                proc_close($p);
                if (is_file($out) && filesize($out) > 0) {
                    return (string) file_get_contents($out);
                }
            }

            return null;
        } finally {
            @unlink($out);
        }
    }

    protected static function ffmpeg(): ?string
    {
        foreach ([(string) config('erp.bin.ffmpeg', ''), '/usr/bin/ffmpeg', '/usr/local/bin/ffmpeg', '/opt/homebrew/bin/ffmpeg'] as $p) {
            if ($p !== '' && @is_executable($p)) {
                return $p;
            }
        }

        return null;
    }

    protected static function jpeg(\GdImage $img): string
    {
        $w = imagesx($img);
        $h = imagesy($img);
        $k = min(1, self::SIZE / max($w, $h));
        $tw = max(1, (int) round($w * $k));
        $th = max(1, (int) round($h * $k));
        $t = imagecreatetruecolor($tw, $th);
        imagefill($t, 0, 0, imagecolorallocate($t, 255, 255, 255)); // fond blanc pour les PNG transparents
        imagecopyresampled($t, $img, 0, 0, 0, 0, $tw, $th, $w, $h);
        ob_start();
        imagejpeg($t, null, 78);
        $jpg = (string) ob_get_clean();
        imagedestroy($img);
        imagedestroy($t);

        return $jpg;
    }
}
