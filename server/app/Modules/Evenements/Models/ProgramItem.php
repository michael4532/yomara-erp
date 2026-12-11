<?php

namespace App\Modules\Evenements\Models;

use App\Models\Concerns\Syncable;
use App\Modules\Evenements\EventAccess;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Validation\Rule;

/** Élément du programme de l'événement (conférence, atelier, pause, cérémonie…), affiché aux visiteurs. */
class ProgramItem extends Model
{
    use Syncable;

    protected $table = 'ev_program_items';

    public static string $syncEntity = 'ev_program_items';

    public static string $viewPermission = 'evenements.view|evenements.sell|evenements.manage';

    // Écriture contrôlée par événement (créateur, responsable, membres désignés) : voir beforeEntityWrite
    public static string $managePermission = 'evenements.view|evenements.sell|evenements.manage';

    public const KINDS = ['session' => 'Conférence', 'atelier' => 'Atelier', 'ceremonie' => 'Cérémonie', 'pause' => 'Pause', 'animation' => 'Animation', 'visite' => 'Visite', 'autre' => 'Autre'];

    protected $fillable = ['event_id', 'day', 'start_time', 'end_time', 'kind', 'title', 'speaker', 'place', 'description', 'sort'];

    protected $attributes = ['kind' => 'session', 'sort' => 0];

    protected $hidden = ['company_id', 'deleted_at'];

    protected function casts(): array
    {
        return ['day' => 'date:Y-m-d', 'sort' => 'integer', 'version' => 'integer'];
    }

    public static function syncRules(): array
    {
        $c = app('tenant')->id;

        return [
            'event_id' => ['required', 'uuid', Rule::exists('ev_events', 'id')->where('company_id', $c)->whereNull('deleted_at')],
            'day' => 'required|date',
            'start_time' => ['nullable', 'regex:/^([01]\d|2[0-3]):[0-5]\d$/'],
            'end_time' => ['nullable', 'regex:/^([01]\d|2[0-3]):[0-5]\d$/'],
            'kind' => 'nullable|in:'.implode(',', array_keys(self::KINDS)),
            'title' => 'required|string|max:255',
            'speaker' => 'nullable|string|max:255',
            'place' => 'nullable|string|max:120',
            'description' => 'nullable|string|max:3000',
            'sort' => 'nullable|integer|min:0|max:9999',
        ];
    }

    protected function guardWrite(?Event $event): void
    {
        $u = auth()->user();
        if ($u && $event && ! EventAccess::canProgram($event, $u)) {
            throw new \DomainException('Seuls le créateur de l\'événement, le responsable et les personnes désignées modifient le programme.');
        }
    }

    public function beforeEntityWrite(array &$data, bool $creating): void
    {
        if (! $creating) {
            unset($data['event_id']);
        }
        $event = Event::find($data['event_id'] ?? $this->event_id);
        $this->guardWrite($event);
        $day = $data['day'] ?? $this->day?->toDateString();
        if ($event && $day && ($day < $event->start_date->toDateString() || $day > $event->end_date->toDateString())) {
            throw new \DomainException('Le jour doit être compris dans les dates de l\'événement ('.$event->start_date->format('d/m/Y').' au '.$event->end_date->format('d/m/Y').').');
        }
        $start = $data['start_time'] ?? $this->start_time;
        $end = $data['end_time'] ?? $this->end_time;
        if ($start && $end && $end < $start) {
            throw new \DomainException('L\'heure de fin précède l\'heure de début.');
        }
    }

    public function beforeEntityDelete(): void
    {
        $this->guardWrite(Event::find($this->event_id));
    }
}
