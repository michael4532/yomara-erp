<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\PlatformSetting;
use Illuminate\Http\Request;

/**
 * Tutoriels vidéo YouTube de l'ERP : identifiant de la vidéo de chaque tuto (1 à 94) et des playlists
 * par espace. Les valeurs livrées avec le serveur (resources/tutorials/youtube.json) sont complétées par
 * celles enregistrées par l'éditeur (Plateforme), sans attendre une mise à jour du serveur.
 */
class TutorialsController extends Controller
{
    public static function data(): array
    {
        $file = resource_path('tutorials/youtube.json');
        $base = is_file($file) ? (json_decode((string) file_get_contents($file), true) ?: []) : [];
        $over = (array) PlatformSetting::get('tutorials.youtube', []);

        // Une valeur effacée par l'éditeur revient à celle livrée avec le serveur
        $ok = fn ($v) => is_string($v) && $v !== '';
        $merge = fn (string $k) => array_filter(array_replace(array_filter((array) ($base[$k] ?? []), $ok), array_filter((array) ($over[$k] ?? []), $ok)), $ok);

        return [
            'channel' => $over['channel'] ?? $base['channel'] ?? null,
            'videos' => $merge('videos'),
            'playlists' => $merge('playlists'),
        ];
    }

    public function index()
    {
        return ['data' => self::data()];
    }

    /** Éditeur : complète ou corrige les identifiants (une valeur vide revient à celle livrée avec le serveur). */
    public function update(Request $r)
    {
        $d = $r->validate([
            'channel' => 'nullable|url|max:200',
            'videos' => 'nullable|array|max:200',
            'videos.*' => ['nullable', 'string', 'regex:/^[A-Za-z0-9_-]{11}$/'],
            'playlists' => 'nullable|array|max:40',
            'playlists.*' => ['nullable', 'string', 'regex:/^[A-Za-z0-9_-]{10,64}$/'],
        ]);
        foreach (array_keys($d['videos'] ?? []) as $k) {
            abort_unless(ctype_digit((string) $k) && (int) $k >= 1 && (int) $k <= 500, 422, 'Numéro de tutoriel invalide : '.$k);
        }
        foreach (array_keys($d['playlists'] ?? []) as $k) {
            abort_unless(preg_match('/^[a-z_]{2,30}$/', (string) $k), 422, 'Espace invalide : '.$k);
        }
        $cur = (array) PlatformSetting::get('tutorials.youtube', []);
        $cur['videos'] = array_replace((array) ($cur['videos'] ?? []), $d['videos'] ?? []);
        $cur['playlists'] = array_replace((array) ($cur['playlists'] ?? []), $d['playlists'] ?? []);
        if (array_key_exists('channel', $d)) {
            $cur['channel'] = $d['channel'];
        }
        PlatformSetting::put('tutorials.youtube', $cur);

        return ['data' => self::data()];
    }
}
