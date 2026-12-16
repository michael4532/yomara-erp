<?php

namespace App\Modules\Crm\Models;

use App\Models\Concerns\Syncable;
use Illuminate\Database\Eloquent\Model;

class Stage extends Model
{
    use Syncable;

    protected $table = 'crm_stages';

    public static string $syncEntity = 'crm_stages';

    public static string $viewPermission = 'crm.view|crm.manage';

    public static string $managePermission = 'crm.manage';

    protected $fillable = ['name', 'sequence', 'probability', 'kind', 'color', 'pipeline_id'];

    protected function casts(): array
    {
        return ['sequence' => 'integer', 'probability' => 'integer', 'version' => 'integer'];
    }

    public static function syncRules(): array
    {
        return [
            'name' => 'required|string|max:100',
            'sequence' => 'sometimes|integer|min:0|max:999',
            'probability' => 'sometimes|integer|min:0|max:100',
            'kind' => 'sometimes|in:open,won,lost',
            'color' => 'nullable|string|max:9',
            'pipeline_id' => ['nullable', 'uuid', \Illuminate\Validation\Rule::exists('crm_pipelines', 'id')->where('company_id', app('tenant')->id)->whereNull('deleted_at')],
        ];
    }

    protected static function booted(): void
    {
        static::saving(function (self $s) {
            $s->pipeline_id ??= Pipeline::defaultFor($s->company_id ?? app('tenant')->id)->id;
        });
    }

    /** Première étape « en cours » d'un pipeline (du pipeline par défaut si aucun n'est donné). */
    public static function firstOpen(?string $pipelineId = null, ?int $companyId = null): ?self
    {
        $companyId ??= app('tenant')->id;
        $pipelineId ??= Pipeline::defaultFor($companyId)->id;

        return static::withoutGlobalScopes()->where('company_id', $companyId)->where('pipeline_id', $pipelineId)->where('kind', 'open')->orderBy('sequence')->first();
    }

    /** Identifiant de la première étape du pipeline par défaut : entrée des prospects venus des sites, webinaires… */
    public static function defaultOpenId(?int $companyId = null): ?string
    {
        return static::firstOpen(null, $companyId)?->id;
    }

    public function pipeline()
    {
        return $this->belongsTo(Pipeline::class, 'pipeline_id');
    }

    public function beforeEntityDelete(): void
    {
        if (Lead::where('stage_id', $this->id)->exists()) {
            throw new \DomainException('Cette étape contient des opportunités : déplacez-les avant de la supprimer.');
        }
        if ($this->kind !== 'open' && static::where('kind', $this->kind)->where('pipeline_id', $this->pipeline_id)->count() <= 1) {
            throw new \DomainException('Il faut garder au moins une étape « gagné » et une étape « perdu » dans chaque pipeline.');
        }
        if ($this->kind === 'open' && static::where('kind', 'open')->where('pipeline_id', $this->pipeline_id)->count() <= 1) {
            throw new \DomainException('Il faut garder au moins une étape en cours dans chaque pipeline.');
        }
    }
}
