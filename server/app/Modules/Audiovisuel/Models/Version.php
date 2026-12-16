<?php

namespace App\Modules\Audiovisuel\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;

class Version extends Model
{
    use BelongsToCompany;

    protected $table = 'av_versions';

    protected $guarded = ['id', 'company_id'];

    protected function casts(): array
    {
        return ['sent_at' => 'datetime', 'decided_at' => 'datetime'];
    }

    public function production()
    {
        return $this->belongsTo(Production::class, 'production_id');
    }
}
