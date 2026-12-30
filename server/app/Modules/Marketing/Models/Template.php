<?php

namespace App\Modules\Marketing\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\SoftDeletes;

class Template extends Model
{
    use BelongsToCompany, SoftDeletes;

    /** Jours passés dans la corbeille avant la suppression définitive */
    public const TRASH_DAYS = 30;

    protected $table = 'mk_templates';

    protected $fillable = ['name', 'channel', 'subject', 'preheader', 'blocks', 'html', 'text', 'style', 'category'];

    /** Contenu recopié dans les campagnes liées au modèle */
    public const CONTENT = ['subject', 'preheader', 'blocks', 'html', 'text', 'style'];

    protected function casts(): array
    {
        return ['blocks' => 'array', 'style' => 'array', 'collaborators' => 'array'];
    }

    /** Collègue ajouté au modèle : il peut l'ouvrir et le modifier sans droit sur le module Marketing. */
    public function isCollaborator(?\App\Models\User $u): bool
    {
        return $u !== null && in_array($u->id, array_map('intval', $this->collaborators ?? []), true);
    }
}
