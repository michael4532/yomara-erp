<?php

namespace App\Http\Controllers\Api\Licensing;

use App\Http\Controllers\Controller;
use App\Licensing\LicenseClient;
use App\Models\ActivityLog;
use Illuminate\Http\Request;

/** Licence de cette installation (mode installation unique). */
class LocalLicenseController extends Controller
{
    public function show()
    {
        return ['data' => LicenseClient::info()];
    }

    public function activate(Request $r)
    {
        abort_if(config('erp.mode') === 'saas', 404);
        $d = $r->validate(['key' => 'required_without:email|nullable|string|max:40', 'email' => 'required_without:key|nullable|email', 'password' => 'required_with:email|nullable|string',
            'challenge' => 'nullable|string|size:48', 'code' => 'nullable|string|max:20']);
        try {
            $info = ! empty($d['email'])
                ? LicenseClient::link($d['email'], $d['password'], app('tenant')->name, $d['challenge'] ?? null, $d['code'] ?? null)
                : LicenseClient::activate($d['key'], app('tenant')->name);
        } catch (\App\Licensing\TwoFactorRequired $e) {
            // Transmis à l'application : elle demande le code puis renvoie la demande avec le défi
            return response()->json(['two_factor' => true] + \Illuminate\Support\Arr::only($e->data, ['challenge', 'method', 'email_hint', 'message']), 409);
        } catch (\RuntimeException $e) {
            return response()->json(['message' => $e->getMessage()], 422);
        }
        ActivityLog::record('license.activated');

        return ['data' => $info];
    }

    public function check()
    {
        abort_if(config('erp.mode') === 'saas', 404);

        return ['data' => LicenseClient::check()];
    }

    /** Enregistrement de cette installation (licence gratuite, sans compte en ligne), à la demande de l'administrateur. */
    public function register(Request $r)
    {
        abort_if(config('erp.mode') === 'saas', 404);
        $r->validate(['consent' => 'accepted', 'phone' => 'nullable|string|max:40']);
        $u = $r->user();
        try {
            $info = LicenseClient::register((string) app('tenant')->name, (string) $u->email, (string) $u->name, $r->input('phone'));
        } catch (\RuntimeException $e) {
            return response()->json(['message' => $e->getMessage()], 422);
        }
        ActivityLog::record('license.registered');

        return ['data' => $info];
    }

    /** La plateforme signale un changement de modules : la licence est relue tout de suite (rien n'est reçu ici). */
    public function poke()
    {
        abort_if(config('erp.mode') === 'saas', 404);
        if (LicenseClient::key()) {
            $license = \Illuminate\Support\Facades\Cache::add('license-poke', 1, 15);
            $support = \Illuminate\Support\Facades\Cache::add('support-poke', 1, 5);
            app()->terminating(function () use ($license, $support) {
                if ($license) {
                    LicenseClient::check();
                    rescue(fn () => app(\App\Services\Updates\Updater::class)->check(), null, false);
                }
                if ($support) {
                    rescue(fn () => \App\Http\Controllers\Api\SupportController::hubPoked(), null, false); // réponse du support Yomara ?
                }
            });
        }

        return ['ok' => true];
    }

    // ------------------------------------------------------------------ boutique (via la plateforme)

    protected function hub(string $method, string $path, array $data = [])
    {
        abort_if(config('erp.mode') === 'saas', 404);
        try {
            return LicenseClient::hub($method, $path, $data);
        } catch (\RuntimeException $e) {
            abort(422, $e->getMessage());
        }
    }

    /** Après un paiement confirmé : les modules sont relus aussitôt. */
    protected function afterOrder(array $res): array
    {
        if (($res['activated'] ?? false) || data_get($res, 'order.status') === 'paid') {
            LicenseClient::check();
            $res['license'] = LicenseClient::info();
        }

        return $res;
    }

    public function store()
    {
        return $this->hub('POST', 'store/catalog');
    }

    public function order(Request $r)
    {
        $d = $r->validate(['module' => 'required|string|max:60', 'billing' => 'required|in:one_time,monthly,yearly', 'gateway_id' => 'nullable|integer', 'promo_code' => 'nullable|string|max:40']);
        $u = $r->user();
        $d['buyer'] = ['name' => $u->name, 'email' => $u->email, 'phone' => $u->phone ?? null];

        return response()->json($this->afterOrder($this->hub('POST', 'store/orders', $d)), 201);
    }

    public function declare(Request $r, int $id)
    {
        $d = $r->validate(['reference' => 'required|string|max:120', 'notes' => 'nullable|string|max:1000']);

        return $this->hub('POST', "store/orders/{$id}/declare", $d);
    }

    public function verify(int $id)
    {
        return $this->afterOrder($this->hub('POST', "store/orders/{$id}/verify"));
    }

    public function cancel(int $id)
    {
        return $this->hub('POST', "store/orders/{$id}/cancel");
    }
}
