<?php

namespace App\Modules\Documents;

use App\Modules\Documents\Models\Folder;
use Illuminate\Support\Collection;

/**
 * Droits d'accès aux dossiers : chaque dossier hérite de son parent, sauf s'il fixe
 * « tout le monde », « certains rôles » ou « privé » (son créateur seulement).
 * Les administrateurs des documents voient tout.
 */
class DocumentAccess
{
    protected static array $cache = [];

    protected static array $members = [];

    public static function flush(): void
    {
        static::$cache = [];
        static::$members = [];
    }

    /** Documents partagés avec cette personne : [id du fichier => 'viewer' | 'editor']. */
    public static function sharedWith($user): array
    {
        if (! $user || ! (static::$members['table'] ??= \Illuminate\Support\Facades\Schema::hasTable('dc_file_members'))) {
            return [];
        }

        $cid = app()->bound('tenant') ? app('tenant')->id : $user->company_id;

        return static::$members[$cid.':'.$user->id] ??= \Illuminate\Support\Facades\DB::table('dc_file_members')
            ->where('company_id', $cid)->where('user_id', $user->id)->pluck('role', 'file_id')->all();
    }

    /** Nombre de personnes avec qui chaque document est partagé : [id du fichier => n]. */
    public static function shareCounts(int $companyId): array
    {
        if (! (static::$members['table'] ??= \Illuminate\Support\Facades\Schema::hasTable('dc_file_members'))) {
            return [];
        }

        return static::$members['count:'.$companyId] ??= \Illuminate\Support\Facades\DB::table('dc_file_members')->where('company_id', $companyId)
            ->selectRaw('file_id, count(*) as n')->groupBy('file_id')->pluck('n', 'file_id')->map(fn ($n) => (int) $n)->all();
    }

    /** Le document est visible : son dossier l'est, ou il a été partagé avec la personne. */
    public static function canSeeFile($user, $file): bool
    {
        return static::canSee($user, $file->folder_id) || isset(static::sharedWith($user)[$file->id]);
    }

    /** Partagé avec la personne en éditeur (nouvelle version, renommage). */
    public static function sharedEditor($user, $file): bool
    {
        return (static::sharedWith($user)[$file->id] ?? null) === 'editor';
    }

    /** @return Collection<string, Folder> */
    public static function folders(): Collection
    {
        $key = app()->bound('tenant') ? app('tenant')->id : 0;

        return static::$cache[$key] ??= Folder::query()->get(['id', 'parent_id', 'access', 'role_ids', 'owner_id', 'name', 'system_key'])->keyBy('id');
    }

    public static function isAdmin($user): bool
    {
        return $user && $user->hasPermission('documents.admin');
    }

    /** Règle effective d'un dossier (null : racine, ouverte à tous). */
    public static function effective(?string $folderId): array
    {
        $all = static::folders();
        $seen = [];
        while ($folderId && ($f = $all->get($folderId)) && ! isset($seen[$folderId])) {
            $seen[$folderId] = true;
            if ($f->access && $f->access !== 'inherit') {
                return ['access' => $f->access, 'role_ids' => array_map('intval', (array) $f->role_ids), 'owner_id' => $f->owner_id, 'folder' => $f->id];
            }
            $folderId = $f->parent_id;
        }

        return ['access' => 'all', 'role_ids' => [], 'owner_id' => null, 'folder' => null];
    }

    public static function canSee($user, ?string $folderId): bool
    {
        if (! $user) {
            return false;
        }
        if ($folderId && ! static::folders()->has($folderId)) {
            return false;
        }
        if (static::isAdmin($user)) {
            return true;
        }
        $e = static::effective($folderId);

        return match ($e['access']) {
            'roles' => in_array((int) $user->role_id, $e['role_ids'], true),
            'private' => (int) $e['owner_id'] === (int) $user->id,
            default => true,
        };
    }

    /** Identifiants des dossiers visibles (null : tous). */
    public static function visibleFolderIds($user): ?array
    {
        if (static::isAdmin($user)) {
            return null;
        }

        return static::folders()->keys()->filter(fn ($id) => static::canSee($user, $id))->values()->all();
    }

    /** Le dossier $id est-il $ancestor ou l'un de ses sous-dossiers ? */
    public static function within(?string $id, string $ancestor): bool
    {
        $all = static::folders();
        $seen = [];
        while ($id && ! isset($seen[$id])) {
            if ($id === $ancestor) {
                return true;
            }
            $seen[$id] = true;
            $id = $all->get($id)?->parent_id;
        }

        return false;
    }

    public static function path(?string $folderId): string
    {
        $all = static::folders();
        $parts = [];
        $seen = [];
        while ($folderId && ($f = $all->get($folderId)) && ! isset($seen[$folderId])) {
            $seen[$folderId] = true;
            array_unshift($parts, $f->name);
            $folderId = $f->parent_id;
        }

        return implode(' / ', $parts);
    }
}
