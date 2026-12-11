<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Schema;

/** Réglages de la plateforme (clé → valeur JSON). */
class PlatformSetting extends Model
{
    protected $primaryKey = 'key';

    public $incrementing = false;

    protected $keyType = 'string';

    protected $fillable = ['key', 'value'];

    protected function casts(): array
    {
        return ['value' => 'array'];
    }

    /**
     * Valeurs lues récemment, gardées dans l'application en cours (une lecture par clé et par requête au lieu de
     * dizaines) ; rafraîchies après 10 s pour les processus qui durent (files d'attente).
     */
    protected static function memo(): \ArrayObject
    {
        if (! app()->bound('platform_settings.memo')) {
            app()->instance('platform_settings.memo', new \ArrayObject);
        }

        return app('platform_settings.memo');
    }

    public static function get(string $key, $default = null)
    {
        $memo = static::memo();
        $now = microtime(true);
        if (isset($memo[$key]) && $memo[$key][1] > $now) {
            $row = $memo[$key][0];
        } else {
            if (! isset($memo["\0table"])) {
                if (! Schema::hasTable('platform_settings')) {
                    return $default; // installation en cours : on revérifiera
                }
                $memo["\0table"] = [true, INF];
            }
            $row = static::query()->whereKey($key)->value('value');
            $row = is_string($row) ? json_decode($row, true) : $row;
            $memo[$key] = [$row, $now + 10];
        }

        return is_array($row) ? ($row['v'] ?? $default) : $default;
    }

    public static function put(string $key, $value): void
    {
        static::updateOrCreate(['key' => $key], ['value' => ['v' => $value]]);
        unset(static::memo()[$key]);
    }
}
