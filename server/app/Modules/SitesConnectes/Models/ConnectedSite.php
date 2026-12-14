<?php

namespace App\Modules\SitesConnectes\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;

class ConnectedSite extends Model
{
    use BelongsToCompany;

    protected $table = 'sc_sites';

    protected $fillable = ['name', 'domain', 'active', 'capture_forms', 'forms_to_crm'];

    protected $hidden = ['company_id', 'secret'];

    protected function casts(): array
    {
        return ['routing' => 'array', 'active' => 'boolean', 'capture_forms' => 'boolean', 'forms_to_crm' => 'boolean', 'last_hit_at' => 'datetime', 'last_form_at' => 'datetime'];
    }
}
