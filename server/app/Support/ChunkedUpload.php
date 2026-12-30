<?php

namespace App\Support;

use Illuminate\Support\Str;

/**
 * Envoi d'un gros fichier par morceaux (4 Mo), repris après une coupure : chaque morceau est ajouté sur le disque,
 * le fichier n'est jamais chargé en mémoire. Les envois abandonnés sont effacés après 24 h.
 */
class ChunkedUpload
{
    public const CHUNK = 4 * 1048576;

    protected static function dir(string $scope): string
    {
        $dir = storage_path('app/uploads-tmp/'.$scope.'/'.app('tenant')->id);
        @mkdir($dir, 0775, true);
        foreach (glob($dir.'/*') ?: [] as $old) {
            if (@filemtime($old) < time() - 86400) {
                @unlink($old);
            }
        }

        return $dir;
    }

    public static function init(string $scope, int $userId, array $meta): array
    {
        $id = (string) Str::uuid();
        $dir = self::dir($scope);
        file_put_contents($dir.'/'.$id.'.json', json_encode($meta + ['user_id' => $userId]));
        touch($dir.'/'.$id.'.part');

        return ['id' => $id, 'chunk' => self::CHUNK, 'received' => 0];
    }

    /** @return array{0: array, 1: string} métadonnées et chemin du fichier en cours */
    public static function find(string $scope, string $id, int $userId): array
    {
        $dir = self::dir($scope);
        $meta = is_file($dir.'/'.$id.'.json') ? json_decode((string) file_get_contents($dir.'/'.$id.'.json'), true) : null;
        abort_unless(is_array($meta) && (int) ($meta['user_id'] ?? 0) === $userId, 404, 'Envoi introuvable ou expiré : recommencez.');

        return [$meta, $dir.'/'.$id.'.part'];
    }

    /** Ajoute un morceau à sa position ; renvoie le nombre d'octets reçus (409 si un morceau manque). */
    public static function append(string $scope, string $id, int $userId, int $offset, string $data)
    {
        [$meta, $part] = self::find($scope, $id, $userId);
        clearstatcache(true, $part);
        $have = (int) filesize($part);
        if ($offset > $have) {
            return response()->json(['message' => 'Morceau manquant.', 'received' => $have], 409);
        }
        if ($offset + strlen($data) > (int) $meta['size']) {
            return response()->json(['message' => 'Taille annoncée dépassée.', 'received' => $have], 422);
        }
        $h = fopen($part, 'c+b');
        flock($h, LOCK_EX);
        ftruncate($h, $offset);
        fseek($h, $offset);
        fwrite($h, $data);
        fflush($h);
        flock($h, LOCK_UN);
        fclose($h);
        clearstatcache(true, $part);

        return ['received' => (int) filesize($part)];
    }

    /** Fichier complet : [métadonnées, chemin] (à consommer puis effacer avec forget), sinon réponse 409. */
    public static function finish(string $scope, string $id, int $userId)
    {
        [$meta, $part] = self::find($scope, $id, $userId);
        clearstatcache(true, $part);
        if ((int) filesize($part) !== (int) $meta['size']) {
            return response()->json(['message' => 'Fichier incomplet : reprenez l\'envoi.', 'received' => (int) filesize($part)], 409);
        }

        return [$meta, $part];
    }

    public static function forget(string $scope, string $id): void
    {
        $dir = self::dir($scope);
        @unlink($dir.'/'.$id.'.json');
        @unlink($dir.'/'.$id.'.part');
    }
}
