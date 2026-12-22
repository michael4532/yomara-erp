<?php

namespace App\Support;

/**
 * Compression des fichiers déposés (Documents, YoChat) : des fichiers plus légers s'ouvrent plus vite, surtout en 4G.
 *
 * - Photos (JPEG, PNG, WebP) : ramenées à 2560 px au plus et réenregistrées en qualité 82 (invisible à l'œil).
 * - Word, Excel, PowerPoint (docx, xlsx, pptx, odt, ods, odp) : images intégrées compressées de la même façon,
 *   archive recompressée au maximum. Le contenu (texte, mise en forme, formules) n'est pas touché.
 * - PDF : réécrit par Ghostscript (images à 150-200 ppp) quand il est installé sur le serveur, sinon optimisé sans perte
 *   par qpdf ; jamais pour un PDF signé électroniquement ou protégé par mot de passe.
 *
 * Le résultat n'est gardé que s'il est nettement plus léger (8 % au moins) ; en cas de doute, le fichier d'origine reste.
 */
class FileOptimizer
{
    public const MIN_GAIN = 0.08;

    /** @return array{0:string,1:bool} octets (compressés ou d'origine) et « compressé ? » */
    public static function optimize(string $bytes, string $ext): array
    {
        $ext = strtolower($ext);
        if (strlen($bytes) < 60 * 1024 || ! config('erp.file_compression', true)) {
            return [$bytes, false];
        }
        try {
            $out = match (true) {
                in_array($ext, ['jpg', 'jpeg', 'png', 'webp'], true) => self::image($bytes, $ext),
                in_array($ext, ['docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp'], true) => self::office($bytes),
                $ext === 'pdf' => self::pdf($bytes),
                default => null,
            };
        } catch (\Throwable $e) {
            report($e);
            $out = null;
        }
        if ($out === null || $out === '' || strlen($out) > strlen($bytes) * (1 - self::MIN_GAIN)) {
            return [$bytes, false];
        }

        return [$out, true];
    }

    // ---------------------------------------------------------------- images

    public static function image(string $bytes, string $ext, int $max = 2560, int $quality = 82): ?string
    {
        if (! function_exists('imagecreatefromstring') || strlen($bytes) < 150 * 1024) {
            return null;
        }
        $info = @getimagesizefromstring($bytes);
        if (! $info || $info[0] * $info[1] > 40_000_000 || ! self::memoryFor($info[0] * $info[1] * 5 * 2)) {
            return null; // image géante, ou mémoire du serveur insuffisante : on garde l'original plutôt que d'échouer
        }
        // GIF animés et autres formats : laissés tels quels
        if (! in_array($info[2], [IMAGETYPE_JPEG, IMAGETYPE_PNG, IMAGETYPE_WEBP], true)) {
            return null;
        }
        $img = @imagecreatefromstring($bytes);
        if (! $img) {
            return null;
        }
        [$w, $h] = [imagesx($img), imagesy($img)];
        // Photo prise au téléphone : orientation EXIF appliquée (sinon elle s'afficherait couchée une fois réenregistrée)
        if ($info[2] === IMAGETYPE_JPEG && function_exists('exif_read_data')) {
            $o = (int) (@exif_read_data('data://image/jpeg;base64,'.base64_encode($bytes))['Orientation'] ?? 1);
            $rot = [3 => 180, 6 => -90, 8 => 90][$o] ?? 0;
            if ($rot) {
                $img = imagerotate($img, $rot, 0);
                [$w, $h] = [imagesx($img), imagesy($img)];
            }
        }
        $ratio = min(1, $max / max($w, $h));
        if ($ratio < 1) {
            $nw = max(1, (int) round($w * $ratio));
            $nh = max(1, (int) round($h * $ratio));
            $dst = imagecreatetruecolor($nw, $nh);
            imagealphablending($dst, false);
            imagesavealpha($dst, true);
            imagecopyresampled($dst, $img, 0, 0, 0, 0, $nw, $nh, $w, $h);
            $img = $dst;
        }
        ob_start();
        $ok = match ($info[2]) {
            IMAGETYPE_JPEG => imagejpeg($img, null, $quality),
            IMAGETYPE_WEBP => imagewebp($img, null, $quality),
            default => (function () use ($img) {
                imagesavealpha($img, true);

                return imagepng($img, null, 9);
            })(),
        };
        $out = (string) ob_get_clean();

        return $ok ? $out : null;
    }

    /** Assez de mémoire PHP libre pour cette opération ? */
    protected static function memoryFor(int $bytes): bool
    {
        $limit = (string) ini_get('memory_limit');
        if ($limit === '' || $limit === '-1') {
            return true;
        }
        $n = (int) $limit;
        $n *= match (strtolower(substr($limit, -1))) { 'g' => 1073741824, 'm' => 1048576, 'k' => 1024, default => 1 };

        return $n - memory_get_usage(true) > $bytes;
    }

    // ---------------------------------------------------------------- Word, Excel, PowerPoint

    public static function office(string $bytes): ?string
    {
        if (! class_exists(\ZipArchive::class)) {
            return null;
        }
        $in = tempnam(sys_get_temp_dir(), 'opt');
        $out = tempnam(sys_get_temp_dir(), 'opt');
        file_put_contents($in, $bytes);
        try {
            $src = new \ZipArchive;
            if ($src->open($in) !== true) {
                return null;
            }
            // Archive piégée (trop de fichiers, ou contenu décompressé démesuré) : on n'y touche pas
            $total = 0;
            for ($i = 0; $i < min($src->numFiles, 5001); $i++) {
                $total += (int) ($src->statIndex($i)['size'] ?? 0);
            }
            if ($src->numFiles > 5000 || $total > 300 * 1024 * 1024) {
                $src->close();

                return null;
            }
            // Document chiffré (mot de passe Office) : ce n'est pas une archive ordinaire, on n'y touche pas
            if ($src->locateName('[Content_Types].xml') === false && $src->locateName('mimetype') === false) {
                $src->close();

                return null;
            }
            @unlink($out);
            $dst = new \ZipArchive;
            if ($dst->open($out, \ZipArchive::CREATE) !== true) {
                return null;
            }
            for ($i = 0; $i < $src->numFiles; $i++) {
                $name = (string) $src->getNameIndex($i);
                $data = $src->getFromIndex($i);
                if ($data === false) {
                    return null;
                }
                // Images intégrées (word/media, xl/media, ppt/media, Pictures/…)
                if (preg_match('#(media|Pictures)/[^/]+\.(jpe?g|png)$#i', $name, $m)) {
                    $smaller = self::image($data, strtolower($m[2]), 1920, 80);
                    if ($smaller !== null && strlen($smaller) < strlen($data) * 0.9) {
                        $data = $smaller;
                    }
                }
                $dst->addFromString($name, $data);
                // OpenDocument : le fichier « mimetype » reste en premier et non compressé
                if ($name === 'mimetype') {
                    $dst->setCompressionName($name, \ZipArchive::CM_STORE);
                } else {
                    $dst->setCompressionName($name, \ZipArchive::CM_DEFLATE, 9);
                }
            }
            $src->close();
            if (! $dst->close()) {
                return null;
            }
            $res = (string) file_get_contents($out);
            // Contrôle : l'archive produite se relit entièrement
            $chk = new \ZipArchive;
            if ($chk->open($out, \ZipArchive::CHECKCONS) !== true) {
                return null;
            }
            $chk->close();

            return $res;
        } finally {
            @unlink($in);
            @unlink($out);
        }
    }

    // ---------------------------------------------------------------- PDF

    public static function pdf(string $bytes): ?string
    {
        if (! str_starts_with(ltrim(substr($bytes, 0, 1024)), '%PDF')) {
            return null;
        }
        // Signature électronique (elle serait invalidée) ou protection par mot de passe : intouchable
        if (str_contains($bytes, '/ByteRange') || preg_match('#/Encrypt\s#', $bytes)) {
            return null;
        }
        if (! function_exists('proc_open')) {
            return null;
        }
        $in = tempnam(sys_get_temp_dir(), 'pdf');
        $out = $in.'.out.pdf';
        file_put_contents($in, $bytes);
        try {
            // Formulaire PDF à remplir : Ghostscript perdrait les champs, seule l'optimisation sans perte s'applique
            if (strlen($bytes) > 400 * 1024 && ! str_contains($bytes, '/AcroForm') && ($gs = self::bin('gs'))) {
                // /ebook : images à 150 ppp (lecture à l'écran, impression correcte) ; /printer au-delà de 8 Mo n'apporte rien de plus
                self::run([$gs, '-q', '-dNOPAUSE', '-dBATCH', '-dSAFER', '-sDEVICE=pdfwrite', '-dCompatibilityLevel=1.6', '-dPDFSETTINGS=/ebook',
                    '-dDetectDuplicateImages=true', '-dCompressFonts=true', '-dPrinted=false', '-sOutputFile='.$out, $in], 120);
                if (is_file($out) && filesize($out) > 1000 && self::pageCount($out) === self::pageCount($in)) {
                    return (string) file_get_contents($out);
                }
                @unlink($out);
            }
            if ($qpdf = self::bin('qpdf')) {
                self::run([$qpdf, '--object-streams=generate', '--compress-streams=y', '--recompress-flate', '--compression-level=9', $in, $out], 60);
                if (is_file($out) && filesize($out) > 100) {
                    return (string) file_get_contents($out);
                }
            }

            return null;
        } finally {
            @unlink($in);
            @unlink($out);
        }
    }

    protected static function pageCount(string $path): int
    {
        try {
            return count((new \Smalot\PdfParser\Parser)->parseFile($path)->getPages());
        } catch (\Throwable) {
            return -1;
        }
    }

    /** Programme installé sur le serveur (Ghostscript, qpdf), ou null. */
    public static function bin(string $name): ?string
    {
        static $found = [];
        if (array_key_exists($name, $found)) {
            return $found[$name];
        }
        $env = env('ERP_BIN_'.strtoupper($name));
        foreach (array_filter([$env, '/usr/bin/'.$name, '/usr/local/bin/'.$name, '/bin/'.$name]) as $p) {
            if (@is_file($p) && @is_executable($p)) {
                return $found[$name] = $p;
            }
        }

        return $found[$name] = null;
    }

    protected static function run(array $cmd, int $timeout): int
    {
        $p = @proc_open($cmd, [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
        if (! is_resource($p)) {
            return -1;
        }
        fclose($pipes[0]);
        stream_set_blocking($pipes[1], false);
        stream_set_blocking($pipes[2], false);
        $end = microtime(true) + $timeout;
        while (($st = proc_get_status($p))['running']) {
            fread($pipes[1], 8192);
            fread($pipes[2], 8192);
            if (microtime(true) > $end) {
                proc_terminate($p, 9);
                break;
            }
            usleep(50_000);
        }
        fclose($pipes[1]);
        fclose($pipes[2]);
        proc_close($p);

        return $st['exitcode'] ?? -1;
    }
}
