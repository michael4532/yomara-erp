<?php

namespace App\Modules\Core\Models;

use App\Models\Concerns\Syncable;
use Illuminate\Database\Eloquent\Model;

/**
 * Membre de l'équipe d'un projet. Lecture seule pour la synchronisation : l'équipe se règle par
 * PUT contact-projects/{id}/members (chef de projet, adjoint ou administrateur).
 */
class ContactProjectMember extends Model
{
    use Syncable;

    public static string $syncEntity = 'ct_project_members';

    public static string $viewPermission = 'core.contacts.view';

    public static string $managePermission = 'core.contacts.project-members.never';

    protected $table = 'ct_project_members';

    protected $fillable = ['project_id', 'user_id', 'role', 'rights'];

    protected function casts(): array
    {
        return ['rights' => 'array', 'user_id' => 'integer', 'version' => 'integer'];
    }

    public static function syncRules(): array
    {
        return [];
    }
}
