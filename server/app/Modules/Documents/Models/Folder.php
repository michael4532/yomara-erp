<?php

namespace App\Modules\Documents\Models;

use App\Models\Concerns\Syncable;
use App\Modules\Documents\DocumentAccess;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Validation\Rule;

class Folder extends Model
{
    use Syncable;

    protected $table = 'dc_folders';

    public static string $syncEntity = 'dc_folders';

    public static string $viewPermission = 'documents.view|documents.manage|documents.admin';

    public static string $managePermission = 'documents.manage|documents.admin';

    protected $fillable = ['parent_id', 'name', 'color', 'access', 'role_ids', 'note'];

    protected function casts(): array
    {
        return ['role_ids' => 'array', 'version' => 'integer', 'owner_id' => 'integer', 'note_at' => 'datetime'];
    }

    protected static function booted(): void
    {
        static::saved(fn () => DocumentAccess::flush());
        static::deleted(fn () => DocumentAccess::flush());
        static::restored(fn () => DocumentAccess::flush());
    }

    public static function syncRules(): array
    {
        return [
            'parent_id' => ['nullable', 'uuid', Rule::exists('dc_folders', 'id')->where('company_id', app('tenant')->id)->whereNull('deleted_at')],
            'name' => 'required|string|max:120',
            'color' => 'nullable|string|max:9',
            'access' => 'nullable|in:inherit,all,roles,private',
            'role_ids' => 'nullable|array',
            'role_ids.*' => 'integer',
            'note' => 'nullable|string|max:5000',
        ];
    }

    public static function syncVisibility(Builder $q, $user): void
    {
        $ids = DocumentAccess::visibleFolderIds($user);
        if ($ids !== null) {
            $q->whereIn('id', $ids ?: ['00000000-0000-0000-0000-000000000000']);
        }
    }

    public function beforeEntityWrite(array &$data, bool $creating): void
    {
        $user = auth()->user();
        $data['name'] = trim((string) ($data['name'] ?? $this->name));
        $parent = array_key_exists('parent_id', $data) ? $data['parent_id'] : $this->parent_id;
        if (! $creating && ! DocumentAccess::canSee($user, $this->id)) {
            throw new \DomainException('Dossier inaccessible.');
        }
        if (! DocumentAccess::canSee($user, $parent)) {
            throw new \DomainException('Vous n\'avez pas accès au dossier de destination.');
        }
        if (! $creating && $parent && DocumentAccess::within($parent, $this->id)) {
            throw new \DomainException('Un dossier ne peut pas être déplacé dans l\'un de ses sous-dossiers.');
        }
        if (! $creating && $this->system_key && array_key_exists('parent_id', $data) && $data['parent_id'] !== $this->parent_id) {
            throw new \DomainException('Ce dossier est géré par l\'application : il ne peut pas être déplacé.');
        }
        $access = $data['access'] ?? ($creating ? 'inherit' : $this->access);
        $changingAccess = $creating ? $access !== 'inherit' : ($access !== $this->access || (array_key_exists('role_ids', $data) && array_map('intval', (array) $data['role_ids']) != array_map('intval', (array) $this->role_ids)));
        if ($changingAccess && ! DocumentAccess::isAdmin($user) && ! ($access === 'private' && ($creating || (int) $this->owner_id === (int) $user?->id))) {
            throw new \DomainException('Seul un administrateur des documents modifie les droits d\'un dossier (vous pouvez créer un dossier privé).');
        }
        if ($access === 'roles' && empty($data['role_ids'] ?? $this->role_ids)) {
            throw new \DomainException('Choisissez au moins un rôle autorisé.');
        }
        $dup = static::where('name', $data['name'])->where(fn ($q) => $parent ? $q->where('parent_id', $parent) : $q->whereNull('parent_id'));
        if (! $creating) {
            $dup->where('id', '!=', $this->id);
        }
        if ($dup->exists()) {
            throw new \DomainException('Un dossier porte déjà ce nom ici.');
        }
        if ($creating) {
            $this->owner_id = $user?->id;
            $data['access'] = $access;
        }
        // Note / consignes du dossier : auteur et date tenus par le serveur
        if (array_key_exists('note', $data)) {
            $note = trim((string) $data['note']);
            $data['note'] = $note === '' ? null : $note;
            if ($data['note'] !== $this->note) {
                $this->note_by = $data['note'] === null ? null : $user?->name;
                $this->note_at = $data['note'] === null ? null : now();
            }
        }
    }

    public function beforeEntityDelete(): void
    {
        if ($this->system_key) {
            throw new \DomainException('Ce dossier est géré par l\'application et ne peut pas être supprimé.');
        }
        if (! DocumentAccess::canSee(auth()->user(), $this->id)) {
            throw new \DomainException('Dossier inaccessible.');
        }
        // Comme sur Google Drive : le contenu part à la corbeille avec le dossier (fichiers restaurables 30 jours,
        // à la racine si le dossier n'existe plus). Avant, un dossier non vide refusait d'être supprimé.
        $user = auth()->user();
        $ids = [$this->id];
        for ($level = [$this->id]; $level; ) {
            $level = static::whereIn('parent_id', $level)->pluck('id')->all();
            $ids = array_merge($ids, $level);
        }
        if (static::whereIn('id', $ids)->whereNotNull('system_key')->exists()) {
            throw new \DomainException('Ce dossier contient un dossier géré par l\'application : déplacez-le d\'abord.');
        }
        foreach (DocFile::whereIn('folder_id', $ids)->get() as $f) {
            if (! $f->canEdit($user)) {
                throw new \DomainException('« '.$f->name.' » est verrouillé : déverrouillez-le ou déplacez-le avant de supprimer le dossier.');
            }
        }
        foreach (DocFile::whereIn('folder_id', $ids)->get() as $f) {
            $f->deleted_by = $user?->id;
            $f->saveQuietly();
            $f->delete(); // corbeille (suppression douce, synchronisée vers les appareils)
        }
        foreach (array_reverse(array_slice($ids, 1)) as $sub) {
            static::find($sub)?->delete();
        }
    }
}
