<?php

namespace App\Modules\Crm\Models;

use App\Models\Concerns\Syncable;
use Illuminate\Database\Eloquent\Model;

/**
 * Pipeline : une ligne d'activité commerciale avec ses propres étapes et son équipe
 * (ex. « Livestock Show — exposants », « Fisheries Expo », « Parlons Élevage — sponsors »).
 */
class Pipeline extends Model
{
    use Syncable;

    protected $table = 'crm_pipelines';

    public static string $syncEntity = 'crm_pipelines';

    public static string $viewPermission = 'crm.view|crm.manage';

    public static string $managePermission = 'crm.manage';

    protected $fillable = ['name', 'description', 'color', 'sequence', 'is_default', 'member_ids', 'template'];

    /** Modèles d'étapes proposés à la création : [nom, probabilité, type, couleur]. */
    public const TEMPLATES = [
        'vente' => ['Vente classique', [
            ['Nouveau', 10, 'open', '#5B6B85'], ['Qualifié', 25, 'open', '#1F6FEB'], ['Proposition envoyée', 50, 'open', '#8E44AD'],
            ['Négociation', 75, 'open', '#E8A317'], ['Gagné', 100, 'won', '#12A150'], ['Perdu', 0, 'lost', '#D93025'],
        ]],
        'salon' => ['Salon / vente de stands', [
            ['Contact', 10, 'open', '#5B6B85'], ['Intéressé', 25, 'open', '#1F6FEB'], ['Option posée', 50, 'open', '#8E44AD'],
            ['Contrat envoyé', 70, 'open', '#E8A317'], ['Acompte reçu', 90, 'open', '#0E9AA7'], ['Stand confirmé', 100, 'won', '#12A150'], ['Perdu', 0, 'lost', '#D93025'],
        ]],
        'sponsoring' => ['Sponsoring / partenariat', [
            ['Cible identifiée', 10, 'open', '#5B6B85'], ['Dossier envoyé', 25, 'open', '#1F6FEB'], ['Rendez-vous', 45, 'open', '#8E44AD'],
            ['Proposition de pack', 65, 'open', '#E8A317'], ['Accord de principe', 85, 'open', '#0E9AA7'], ['Contrat signé', 100, 'won', '#12A150'], ['Refus', 0, 'lost', '#D93025'],
        ]],
        'projet' => ['Nouveaux projets', [
            ['Idée / piste', 10, 'open', '#5B6B85'], ['Étude', 25, 'open', '#1F6FEB'], ['Présentation', 50, 'open', '#8E44AD'],
            ['Négociation', 75, 'open', '#E8A317'], ['Lancé', 100, 'won', '#12A150'], ['Abandonné', 0, 'lost', '#D93025'],
        ]],
    ];

    protected function casts(): array
    {
        return ['sequence' => 'integer', 'is_default' => 'boolean', 'member_ids' => 'array', 'version' => 'integer'];
    }

    public static function syncRules(): array
    {
        return [
            'name' => 'required|string|max:100',
            'description' => 'nullable|string|max:255',
            'color' => 'nullable|string|max:9',
            'sequence' => 'sometimes|integer|min:0|max:999',
            'is_default' => 'sometimes|boolean',
            'member_ids' => 'nullable|array|max:200',
            'member_ids.*' => 'integer',
            'template' => 'nullable|in:'.implode(',', array_keys(self::TEMPLATES)),
        ];
    }

    /** Pipeline par défaut de la société (créé s'il n'existe pas : premier usage, anciennes données). */
    public static function defaultFor(?int $companyId = null): self
    {
        $companyId ??= app('tenant')->id;
        $q = static::withoutGlobalScopes()->where('company_id', $companyId);
        $p = (clone $q)->where('is_default', true)->orderBy('sequence')->first() ?? (clone $q)->orderBy('sequence')->first();
        if ($p) {
            return $p;
        }
        $p = new static(['name' => 'Pipeline principal', 'color' => '#1F6FEB', 'sequence' => 10, 'is_default' => true]);
        $p->company_id = $companyId;
        $p->seedStages = Stage::withoutGlobalScopes()->where('company_id', $companyId)->exists() ? false : 'vente';
        $p->save();
        // Étapes et opportunités d'avant les pipelines
        Stage::withoutGlobalScopes()->where('company_id', $companyId)->whereNull('pipeline_id')->get()->each(fn ($s) => $s->forceFill(['pipeline_id' => $p->id])->save());
        Lead::withoutGlobalScopes()->where('company_id', $companyId)->whereNull('pipeline_id')->update(['pipeline_id' => $p->id]);

        return $p;
    }

    /** Modèle d'étapes à créer après l'insertion (false = aucune). */
    public string|false|null $seedStages = null;

    protected static function booted(): void
    {
        static::saving(function (self $p) {
            if ($p->is_default && $p->isDirty('is_default')) {
                static::withoutGlobalScopes()->where('company_id', $p->company_id)->where('id', '!=', $p->id ?? '')->where('is_default', true)
                    ->get()->each(fn ($o) => $o->forceFill(['is_default' => false])->save());
            }
        });
        static::created(function (self $p) {
            $tpl = $p->seedStages ?? ($p->template ?: 'vente');
            if ($tpl === false || ! isset(self::TEMPLATES[$tpl])) {
                return;
            }
            foreach (self::TEMPLATES[$tpl][1] as $i => [$name, $prob, $kind, $color]) {
                $s = new Stage(['name' => $name, 'probability' => $prob, 'kind' => $kind, 'color' => $color, 'sequence' => ($i + 1) * 10, 'pipeline_id' => $p->id]);
                $s->company_id = $p->company_id;
                $s->save();
            }
        });
        // Un pipeline supprimé emporte ses étapes (vides, vérifié avant)
        static::deleted(fn (self $p) => Stage::withoutGlobalScopes()->where('pipeline_id', $p->id)->get()->each->delete());
    }

    public function beforeEntityDelete(): void
    {
        if (Lead::where('pipeline_id', $this->id)->exists()) {
            throw new \DomainException('Ce pipeline contient des opportunités : déplacez-les dans un autre pipeline avant de le supprimer.');
        }
        if (static::count() <= 1) {
            throw new \DomainException('Il faut garder au moins un pipeline.');
        }
        if ($this->is_default) {
            throw new \DomainException('Choisissez d\'abord un autre pipeline par défaut.');
        }
    }

    public function stages()
    {
        return $this->hasMany(Stage::class, 'pipeline_id')->orderBy('sequence');
    }
}
