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

    protected $fillable = ['name', 'channel', 'subject', 'preheader', 'blocks', 'html', 'text', 'style'];

    protected function casts(): array
    {
        return ['blocks' => 'array', 'style' => 'array'];
    }
}
