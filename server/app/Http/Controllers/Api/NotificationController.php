<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\AppNotification;
use Illuminate\Http\Request;

class NotificationController extends Controller
{
    public function index(Request $r)
    {
        $q = AppNotification::where('user_id', $r->user()->id)->where('company_id', app('tenant')->id);

        return [
            'unread' => (clone $q)->whereNull('read_at')->count(),
            // Non lues par module : pastilles du menu
            'unread_by_module' => (object) (clone $q)->whereNull('read_at')->selectRaw("COALESCE(module, '') as m, COUNT(*) as n")->groupBy('module')->pluck('n', 'm')
                ->filter(fn ($n, $m) => $m !== '')->map(fn ($n) => (int) $n)->all(),
            'data' => $q->latest('id')->limit(40)->get(),
        ];
    }

    public function read(Request $r, ?int $id = null)
    {
        // Écran ouvert depuis le menu : ses notifications (modules donnés) sont lues
        $modules = array_values(array_filter(array_map('strval', (array) $r->input('modules', [])), fn ($m) => $m !== '' && strlen($m) <= 60));
        AppNotification::where('user_id', $r->user()->id)->when($id, fn ($q) => $q->where('id', $id))->when($modules, fn ($q) => $q->whereIn('module', array_slice($modules, 0, 30)))
            ->whereNull('read_at')->update(['read_at' => now()]);

        return ['ok' => true];
    }
}
