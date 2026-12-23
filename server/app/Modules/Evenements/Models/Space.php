<?php

namespace App\Modules\Evenements\Models;

use App\Models\Concerns\Syncable;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Validation\Rule;

/** Stand / emplacement d'un événement, placé sur le plan (grille). */
class Space extends Model
{
    use Syncable;

    protected $table = 'ev_spaces';

    public static string $syncEntity = 'ev_spaces';

    public static string $viewPermission = 'evenements.view|evenements.sell|evenements.manage';

    public static string $managePermission = 'evenements.manage|evenements.lead';

    protected $fillable = ['event_id', 'code', 'category', 'zone', 'area', 'price', 'x', 'y', 'w', 'h', 'features', 'blocked', 'notes', 'width_m', 'depth_m', 'hall_id', 'rotation'];

    protected $attributes = ['x' => 0, 'y' => 0, 'w' => 1, 'h' => 1, 'price' => 0, 'blocked' => false, 'rotation' => 0];

    protected $hidden = ['company_id', 'deleted_at'];

    protected function casts(): array
    {
        return ['area' => 'float', 'width_m' => 'float', 'depth_m' => 'float', 'price' => 'float', 'x' => 'float', 'y' => 'float', 'w' => 'float', 'h' => 'float', 'rotation' => 'integer', 'blocked' => 'boolean', 'version' => 'integer'];
    }

    public static function syncRules(): array
    {
        $c = app('tenant')->id;

        return [
            'event_id' => ['required', 'uuid', Rule::exists('ev_events', 'id')->where('company_id', $c)->whereNull('deleted_at')],
            'code' => 'required|string|max:20',
            'category' => 'nullable|string|max:80',
            'zone' => 'nullable|string|max:80',
            'area' => 'nullable|numeric|min:0|max:100000',
            'price' => 'numeric|min:0',
            'x' => 'numeric|min:0|max:2000',
            'y' => 'numeric|min:0|max:2000',
            'w' => 'numeric|min:0.5|max:2000',
            'h' => 'numeric|min:0.5|max:2000',
            'hall_id' => ['nullable', 'uuid', Rule::exists('ev_halls', 'id')->where('company_id', $c)->whereNull('deleted_at')],
            'rotation' => 'integer|min:-360|max:360',
            'features' => 'nullable|string|max:255',
            'blocked' => 'boolean',
            'notes' => 'nullable|string|max:255',
            'width_m' => 'nullable|numeric|min:0.5|max:1000',
            'depth_m' => 'nullable|numeric|min:0.5|max:1000',
        ];
    }

    public function beforeEntityWrite(array &$data, bool $creating): void
    {
        \App\Modules\Evenements\EventAccess::assertLeadWrite(Event::find($data['event_id'] ?? $this->event_id) ?? new Event(['name' => 'cet événement']), auth()->user());
        if (! $creating) {
            unset($data['event_id']);
        }
        // Dimensions réelles : la surface en découle
        $w = array_key_exists('width_m', $data) ? $data['width_m'] : $this->width_m;
        $d = array_key_exists('depth_m', $data) ? $data['depth_m'] : $this->depth_m;
        if ($w && $d && (array_key_exists('width_m', $data) || array_key_exists('depth_m', $data))) {
            $data['area'] = round((float) $w * (float) $d, 2);
        }
        $eventId = $data['event_id'] ?? $this->event_id;
        $event = Event::find($eventId);
        $code = trim((string) ($data['code'] ?? $this->code));
        $data['code'] = $code;
        if (static::where('event_id', $eventId)->where('id', '<>', (string) $this->id)->whereRaw('lower(code) = ?', [mb_strtolower($code)])->exists()) {
            throw new \DomainException('Le code « '.$code.' » est déjà utilisé sur ce plan.');
        }
        [$x, $y, $w, $h] = [(float) ($data['x'] ?? $this->x), (float) ($data['y'] ?? $this->y), (float) ($data['w'] ?? $this->w ?? 1), (float) ($data['h'] ?? $this->h ?? 1)];
        $hallId = array_key_exists('hall_id', $data) ? $data['hall_id'] : $this->hall_id;
        [$W, $H] = app(\App\Modules\Evenements\EventService::class)->planSize($eventId, $hallId);
        if ($x + $w > $W + 0.01 || $y + $h > $H + 0.01) {
            throw new \DomainException('L\'emplacement '.$code.' dépasse du plan ('.$W.' × '.$H.' m).');
        }
        if (isset($data['rotation'])) {
            $data['rotation'] = ((int) $data['rotation'] % 360 + 360) % 360;
        }
        $rot = (int) ($data['rotation'] ?? $this->rotation ?? 0);
        // Chevauchement entre stands d'un même espace (stands droits ; tolérance de 1 cm)
        if ($rot % 180 === 0) {
            foreach (static::where('event_id', $eventId)->where('id', '<>', (string) $this->id)->where(fn ($q) => $hallId ? $q->where('hall_id', $hallId) : $q->whereNull('hall_id'))->get(['code', 'x', 'y', 'w', 'h', 'rotation']) as $o) {
                if ((int) $o->rotation % 180 !== 0) {
                    continue;
                }
                if ($x < $o->x + $o->w - 0.01 && $o->x < $x + $w - 0.01 && $y < $o->y + $o->h - 0.01 && $o->y < $y + $h - 0.01) {
                    throw new \DomainException('L\'emplacement '.$code.' chevauche '.$o->code.' sur le plan.');
                }
            }
        }
        // Prix et surface par défaut : ceux de la catégorie
        if ($creating && $event && ! empty($data['category'])) {
            $cat = collect($event->categories ?? [])->firstWhere('name', $data['category']);
            if ($cat && ! isset($data['price']) && isset($cat['price'])) {
                $data['price'] = $cat['price'];
            }
            if ($cat && ! isset($data['area']) && isset($cat['area'])) {
                $data['area'] = $cat['area'];
            }
        }
    }

    public function beforeEntityDelete(): void
    {
        \App\Modules\Evenements\EventAccess::assertLeadWrite(Event::find($this->event_id) ?? new Event(['name' => 'cet événement']), auth()->user());
        $b = Booking::activeWithSpace($this->event_id, $this->id);
        if ($b) {
            throw new \DomainException('L\'emplacement '.$this->code.' figure dans la réservation '.$b->number.'.');
        }
    }
}
