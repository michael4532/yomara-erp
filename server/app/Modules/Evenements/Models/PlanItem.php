<?php

namespace App\Modules\Evenements\Models;

use App\Models\Concerns\Syncable;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Validation\Rule;

/** Élément du plan de masse qui n'est pas un stand : entrée, scène, toilettes, restauration, allée, mur, texte, zone… */
class PlanItem extends Model
{
    use Syncable;

    protected $table = 'ev_plan_items';

    public static string $syncEntity = 'ev_plan_items';

    public static string $viewPermission = 'evenements.view|evenements.sell|evenements.manage|billetterie.scan|billetterie.sell|billetterie.manage';

    public static string $managePermission = 'evenements.manage|evenements.lead';

    public const KINDS = [
        'entree' => 'Entrée', 'sortie' => 'Sortie de secours', 'scene' => 'Scène', 'toilettes' => 'Toilettes', 'restauration' => 'Restauration',
        'accueil' => 'Accueil', 'parking' => 'Parking', 'allee' => 'Allée', 'mur' => 'Mur', 'pilier' => 'Pilier', 'secours' => 'Poste de secours',
        'salle' => 'Salle', 'texte' => 'Texte', 'zone' => 'Zone',
    ];

    protected $fillable = ['event_id', 'hall_id', 'kind', 'label', 'x', 'y', 'w', 'h', 'rotation', 'color', 'sort'];

    protected $attributes = ['kind' => 'zone', 'x' => 0, 'y' => 0, 'w' => 2, 'h' => 2, 'rotation' => 0, 'sort' => 0];

    protected $hidden = ['company_id', 'deleted_at'];

    protected function casts(): array
    {
        return ['x' => 'float', 'y' => 'float', 'w' => 'float', 'h' => 'float', 'rotation' => 'integer', 'sort' => 'integer', 'version' => 'integer'];
    }

    public static function syncRules(): array
    {
        $c = app('tenant')->id;

        return [
            'event_id' => ['required', 'uuid', Rule::exists('ev_events', 'id')->where('company_id', $c)->whereNull('deleted_at')],
            'hall_id' => ['nullable', 'uuid', Rule::exists('ev_halls', 'id')->where('company_id', $c)->whereNull('deleted_at')],
            'kind' => 'in:'.implode(',', array_keys(self::KINDS)),
            'label' => 'nullable|string|max:120',
            'x' => 'numeric|min:0|max:2000',
            'y' => 'numeric|min:0|max:2000',
            'w' => 'numeric|min:0.1|max:2000',
            'h' => 'numeric|min:0.1|max:2000',
            'rotation' => 'integer|min:-360|max:360',
            'color' => ['nullable', 'regex:/^#[0-9A-Fa-f]{6}$/'],
            'sort' => 'nullable|integer|min:0|max:9999',
        ];
    }

    public function beforeEntityWrite(array &$data, bool $creating): void
    {
        \App\Modules\Evenements\EventAccess::assertLeadWrite(Event::find($data['event_id'] ?? $this->event_id) ?? new Event(['name' => 'cet événement']), auth()->user());
        if (! $creating) {
            unset($data['event_id']);
        }
        $eventId = $data['event_id'] ?? $this->event_id;
        $hallId = array_key_exists('hall_id', $data) ? $data['hall_id'] : $this->hall_id;
        [$W, $H] = app(\App\Modules\Evenements\EventService::class)->planSize($eventId, $hallId);
        $x = (float) ($data['x'] ?? $this->x);
        $y = (float) ($data['y'] ?? $this->y);
        $w = (float) ($data['w'] ?? $this->w ?? 2);
        $h = (float) ($data['h'] ?? $this->h ?? 2);
        if ($x + $w > $W + 0.01 || $y + $h > $H + 0.01) {
            throw new \DomainException('L\'élément dépasse du plan ('.$W.' × '.$H.' m).');
        }
        if (isset($data['rotation'])) {
            $data['rotation'] = ((int) $data['rotation'] % 360 + 360) % 360;
        }
    }
}
