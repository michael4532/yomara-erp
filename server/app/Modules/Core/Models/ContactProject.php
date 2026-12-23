<?php

namespace App\Modules\Core\Models;

use App\Models\Concerns\Syncable;
use App\Support\ProjectAccess;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * Projet (salon, événement, émission… ex. « SELAB Livestock Show », « Parlons Élevage ») : ses contacts, son équipe,
 * ses ventes et son chiffre d'affaires. Celui qui le crée en est le chef de projet et invite ses collaborateurs.
 * Projet terminé (archivé) : consultable, mais plus de nouveaux contacts ni de nouvelles ventes.
 */
class ContactProject extends Model
{
    use Syncable;

    public static string $syncEntity = 'ct_projects';

    public static string $viewPermission = 'core.contacts.view';

    // Écriture contrôlée dans les crochets : création = droit « Créer les projets », modification = chef de projet ou adjoint
    public static string $managePermission = 'core.contacts.view';

    public static string $deletePermission = 'core.contacts.projects';

    protected $table = 'ct_projects';

    protected $fillable = ['name', 'color', 'description', 'active'];

    protected function casts(): array
    {
        return ['active' => 'boolean', 'version' => 'integer', 'owner_id' => 'integer'];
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

    public function beforeEntityWrite(array &$data, bool $creating): void
    {
        $u = auth()->user();
        if ($creating) {
            if ($u && ! $u->hasPermission('core.contacts.projects')) {
                throw new \DomainException('Créer un projet demande le droit « Créer les projets ». Demandez-le à l\'administrateur.');
            }
            $this->owner_id = $u?->id;
        } elseif (! ProjectAccess::canManage($u, $this->id)) {
            throw new \DomainException('Seuls le chef de projet, ses adjoints et l\'administrateur modifient ce projet.');
        }
    }

    public function afterEntityWrite(array $data, bool $creating): void
    {
        // Le créateur devient chef de projet
        if ($creating && $this->owner_id && ProjectAccess::enabled()) {
            $mid = (string) Str::uuid();
            DB::table('ct_project_members')->insert(['id' => $mid, 'company_id' => $this->company_id, 'project_id' => $this->id, 'user_id' => $this->owner_id,
                'role' => 'manager', 'rights' => null, 'added_by' => $this->owner_id, 'version' => 1, 'created_at' => now(), 'updated_at' => now()]);
            DB::table('sync_changes')->insert(['company_id' => $this->company_id, 'entity' => 'ct_project_members', 'record_id' => $mid, 'op' => 'upsert', 'created_at' => now()]);
            ProjectAccess::flush();
        }
    }
}
