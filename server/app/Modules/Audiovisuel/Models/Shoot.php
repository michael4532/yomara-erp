<?php

namespace App\Modules\Audiovisuel\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;

class Shoot extends Model
{
    use BelongsToCompany;

    protected $table = 'av_shoots';

    protected $guarded = ['id', 'company_id'];

    protected function casts(): array
    {
        return ['date' => 'date:Y-m-d', 'crew' => 'array', 'equipment' => 'array'];
    }

    public function production()
    {
        return $this->belongsTo(Production::class, 'production_id');
    }
}
