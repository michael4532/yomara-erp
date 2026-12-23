<?php

namespace App\Modules\Evenements\Models;

use App\Models\Concerns\Syncable;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Validation\Rule;

/** Espace d'un événement (hall, extérieur, étage…) avec son propre plan de masse, en mètres. */
class Hall extends Model
{
    use Syncable;

    protected $table = 'ev_halls';

    public static string $syncEntity = 'ev_halls';

    public static string $viewPermission = 'evenements.view|evenements.sell|evenements.manage|billetterie.scan|billetterie.sell|billetterie.manage';

    public static string $managePermission = 'evenements.manage|evenements.lead';

    protected $fillable = ['event_id', 'name', 'width', 'height', 'grid', 'sort'];

    protected $attributes = ['width' => 40, 'height' => 25, 'grid' => 1, 'sort' => 0];

    protected $hidden = ['company_id', 'deleted_at'];

    protected function casts(): array
    {
        return ['width' => 'integer', 'height' => 'integer', 'grid' => 'float', 'sort' => 'integer', 'version' => 'integer'];
    }

    public static function syncRules(): array
    {
        $c = app('tenant')->id;

        return [
            'event_id' => ['required', 'uuid', Rule::exists('ev_events', 'id')->where('company_id', $c)->whereNull('deleted_at')],
            'name' => 'required|string|max:80',
            'width' => 'integer|min:4|max:2000',
            'height' => 'integer|min:4|max:2000',
            'grid' => 'numeric|min:0.25|max:20',
            'sort' => 'nullable|integer|min:0|max:999',
        ];
    }

    public function beforeEntityWrite(array &$data, bool $creating): void
    {
        \App\Modules\Evenements\EventAccess::assertLeadWrite(Event::find($data['event_id'] ?? $this->event_id) ?? new Event(['name' => 'cet événement']), auth()->user());
        if (! $creating) {
            unset($data['event_id']);
            foreach (['width' => 'x + w', 'height' => 'y + h'] as $k => $expr) {
                if (isset($data[$k]) && (int) $data[$k] < (int) $this->{$k}) {
                    $max = max((float) Space::where('hall_id', $this->id)->max(\DB::raw($expr)), (float) PlanItem::where('hall_id', $this->id)->max(\DB::raw($expr)));
                    if ($max > (int) $data[$k] + 0.001) {
                        throw new \DomainException('Des éléments dépassent du plan : agrandissez-le ou déplacez-les d\'abord.');
                    }
                }
            }
        }
    }

    public function beforeEntityDelete(): void
    {
        \App\Modules\Evenements\EventAccess::assertLeadWrite(Event::find($this->event_id) ?? new Event(['name' => 'cet événement']), auth()->user());
        if (Space::where('hall_id', $this->id)->exists()) {
            throw new \DomainException('Cet espace contient des stands : déplacez-les ou supprimez-les d\'abord.');
        }
        PlanItem::where('hall_id', $this->id)->get()->each->delete();
    }

    public function toSyncArray(): array
    {
        return $this->toArray() + ['bg_url' => app(\App\Modules\Evenements\EventService::class)->planBgUrl($this->bg_path, $this->updated_at)];
    }
}
