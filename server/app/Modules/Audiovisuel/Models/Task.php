<?php

namespace App\Modules\Audiovisuel\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;

class Task extends Model
{
    use BelongsToCompany;

    protected $table = 'av_tasks';

    protected $guarded = ['id', 'company_id'];

    protected function casts(): array
    {
        return ['due_date' => 'date:Y-m-d', 'done_at' => 'datetime', 'hours' => 'float', 'assignee_id' => 'integer'];
    }

    public function production()
    {
        return $this->belongsTo(Production::class, 'production_id');
    }
}
