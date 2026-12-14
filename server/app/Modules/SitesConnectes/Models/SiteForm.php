<?php

namespace App\Modules\SitesConnectes\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;

class SiteForm extends Model
{
    use BelongsToCompany;

    protected $table = 'sc_forms';

    protected $guarded = ['id', 'company_id'];

    protected $hidden = ['company_id'];

    /** Résultat du passage vers le CRM (prospect, contact, mise à jour, erreur) : non enregistré. */
    public ?array $routed = null;

    protected function casts(): array
    {
        return ['data' => 'array', 'handled_at' => 'datetime'];
    }
}
