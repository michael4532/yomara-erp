<?php

namespace App\Modules\Audiovisuel\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;

class Production extends Model
{
    use BelongsToCompany;

    protected $table = 'av_productions';

    protected $guarded = ['id', 'company_id'];

    use \Illuminate\Database\Eloquent\SoftDeletes;

    protected function casts(): array
    {
        return ['due_date' => 'date:Y-m-d', 'delivered_at' => 'datetime', 'deliverables' => 'array', 'budget' => 'float', 'priority' => 'integer', 'manager_id' => 'integer'];
    }

    public function shoots()
    {
        return $this->hasMany(Shoot::class, 'production_id')->orderBy('date')->orderBy('start');
    }

    public function tasks()
    {
        return $this->hasMany(Task::class, 'production_id')->orderBy('sort')->orderBy('id');
    }

    public function versions()
    {
        return $this->hasMany(Version::class, 'production_id')->orderBy('number');
    }
}
