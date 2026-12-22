<?php

namespace App\Modules\Core\Models;

use App\Models\Concerns\Syncable;
use Illuminate\Database\Eloquent\Model;

/** Projet de contacts (ex. « SELAB Livestock Show ») : sert à ranger les contacts sans les mélanger. */
class ContactProject extends Model
{
    use Syncable;

    public static string $syncEntity = 'ct_projects';

    public static string $viewPermission = 'core.contacts.view';

    public static string $managePermission = 'core.contacts.projects';

    protected $table = 'ct_projects';

    protected $fillable = ['name', 'color', 'description', 'active'];

    protected function casts(): array
    {
        return ['active' => 'boolean', 'version' => 'integer'];
    }

    public static function syncRules(): array
    {
        return [
            'name' => 'required|string|max:120',
            'color' => ['nullable', 'string', 'regex:/^#[0-9A-Fa-f]{6,8}$/'],
            'description' => 'nullable|string|max:500',
            'active' => 'sometimes|boolean',
        ];
    }
}
