<?php

namespace App\Payments\Gateways;

use App\Models\PaymentTransaction;
use App\Payments\Gateway;
use App\Payments\PaymentContext;
use App\Payments\PaymentException;
use Illuminate\Support\Facades\Http;

/**
 * FeexPay — Mobile Money (Côte d'Ivoire, Bénin, Togo, Sénégal, Burkina Faso, Congo) et cartes bancaires.
 * FeexPay n'a pas de page de paiement unique : le payeur choisit son pays, son réseau et son numéro sur notre page,
 * puis notre serveur envoie la demande (MTN, Moov… : validation sur le téléphone ; Wave, Orange… : page de l'opérateur).
 * La clé API reste sur le serveur (jamais dans le navigateur) et le statut est toujours revérifié auprès de FeexPay.
 */
class FeexPay extends Gateway
{
    /** Réseaux proposés par pays : libellé => [chemin de l'API, indicatif]. */
    public const NETWORKS = [
        'CI' => ['country' => 'Côte d\'Ivoire', 'code' => '225', 'networks' => ['mtn_ci' => 'MTN Mobile Money', 'orange_ci' => 'Orange Money', 'wave_ci' => 'Wave', 'moov_ci' => 'Moov Money', 'djamo_ci' => 'Djamo']],
        'BJ' => ['country' => 'Bénin', 'code' => '229', 'networks' => ['mtn' => 'MTN Mobile Money', 'moov' => 'Moov Money', 'celtiis_bj' => 'Celtiis Cash']],
        'TG' => ['country' => 'Togo', 'code' => '228', 'networks' => ['togocom_tg' => 'T-Money (Togocom)', 'moov_tg' => 'Flooz (Moov)']],
        'SN' => ['country' => 'Sénégal', 'code' => '221', 'networks' => ['orange_sn' => 'Orange Money', 'wave_sn' => 'Wave', 'free_sn' => 'Free Money']],
        'BF' => ['country' => 'Burkina Faso', 'code' => '226', 'networks' => ['orange_bf' => 'Orange Money', 'moov_bf' => 'Moov Money', 'wave_bf' => 'Wave']],
        'CG' => ['country' => 'Congo-Brazzaville', 'code' => '242', 'networks' => ['mtn_cg' => 'MTN Mobile Money']],
    ];

    public function base(): string
    {
        return $this->test() ? 'https://sandbox-api.feexpay.me' : 'https://api-v2.feexpay.me';
    }

    protected function client()
    {
        return Http::acceptJson()->asJson()->timeout(40)->withToken($this->key('api_key'));
    }

    /** Pays proposé en premier sur la page de paiement. */
    public function defaultCountry(): string
    {
        $c = strtoupper((string) $this->config->credential('country', 'CI'));

        return isset(self::NETWORKS[$c]) ? $c : 'CI';
    }

    /** Cartes bancaires (après validation du dossier KYB chez FeexPay). */
    public function cards(): bool
    {
        return in_array(strtolower(trim((string) $this->config->credential('cards', ''))), ['1', 'oui', 'yes', 'true'], true);
    }

    /** Numéro au format international sans « + » (07 07 00 00 00 en Côte d'Ivoire → 2250707000000). */
    public static function msisdn(string $phone, string $code): string
    {
        $d = preg_replace('/\D+/', '', $phone);
        if (str_starts_with($d, '00')) {
            $d = substr($d, 2);
        }

        return str_starts_with($d, $code) && strlen($d) > strlen($code) + 7 ? $d : $code.ltrim($d, '+');
    }

    public function initiate(PaymentTransaction $tx, PaymentContext $ctx): array
    {
        $this->key('shop_id');
        $this->key('api_key');
        if (! in_array(strtoupper($tx->currency), ['XOF', 'XAF'], true)) {
            throw new PaymentException('FeexPay encaisse en francs CFA uniquement.');
        }
        if ($tx->amount < 100) {
            throw new PaymentException('FeexPay : montant minimum 100 F CFA.');
        }

        // Le réseau et le numéro sont choisis par le payeur sur notre page ; la référence FeexPay arrive ensuite
        return ['url' => url('/payments/'.$tx->id.'/feexpay'), 'reference' => null, 'meta' => ['return_url' => $ctx->returnUrl, 'description' => $ctx->description,
            'name' => $ctx->customerName, 'email' => $ctx->customerEmail, 'phone' => $ctx->customerPhone]];
    }

    /**
     * Envoie la demande de paiement au réseau choisi.
     *
     * @return array{reference: string, payment_url: ?string}
     */
    public function requestToPay(PaymentTransaction $tx, string $country, string $network, string $phone, array $customer = []): array
    {
        $c = self::NETWORKS[$country] ?? null;
        if (! $c || ! isset($c['networks'][$network])) {
            throw new PaymentException('Choisissez votre pays et votre réseau Mobile Money.');
        }
        $msisdn = self::msisdn($phone, $c['code']);
        if (strlen($msisdn) < strlen($c['code']) + 8) {
            throw new PaymentException('Numéro de téléphone incomplet.');
        }
        [$first, $last] = self::names((string) ($customer['name'] ?? ''));
        $back = url('/payments/'.$tx->id.'/return');
        $res = $this->client()->post($this->base().'/api/transactions/public/requesttopay/'.$network, array_filter([
            'shop' => $this->key('shop_id'),
            'amount' => (int) round($tx->amount),
            'phoneNumber' => $msisdn,
            'first_name' => $first,
            'last_name' => $last,
            'email' => $customer['email'] ?? null,
            'description' => self::description((string) ($customer['description'] ?? '')),
            'callback_info' => (string) $tx->id,
            'return_url' => $back,
            'cancel_url' => $back.'?cancel=1',
        ], fn ($v) => $v !== null && $v !== ''));
        $j = (array) $res->json();
        $ref = $j['reference'] ?? $j['transref'] ?? $j['order_id'] ?? null;
        if (! $res->successful() || ! is_string($ref) || $ref === '') {
            throw new PaymentException('FeexPay : '.self::reason($j, $res->status()));
        }

        return ['reference' => $ref, 'payment_url' => is_string($j['payment_url'] ?? null) ? $j['payment_url'] : null];
    }

    /** Paiement par carte : page de saisie hébergée par FeexPay (3D Secure). */
    public function requestCard(PaymentTransaction $tx, array $d): array
    {
        $country = strtoupper((string) ($d['country'] ?? $this->defaultCountry()));
        $code = self::NETWORKS[$country]['code'] ?? '225';
        [$first, $last] = self::names((string) ($d['name'] ?? ''));
        $res = $this->client()->post($this->base().'/api/transactions/public/requesttopay/init', [
            'shop' => $this->key('shop_id'),
            'amount' => (string) (int) round($tx->amount),
            'currency' => 'XOF',
            'first_name' => $first ?: 'Client',
            'last_name' => $last ?: ($first ?: 'Client'),
            'email' => (string) ($d['email'] ?? ''),
            'phoneNumber' => self::msisdn((string) ($d['phone'] ?? ''), $code),
            'city' => (string) ($d['city'] ?? ''),
            'zip' => '00'.$code,
            'country' => $country,
            'description' => self::description((string) ($d['description'] ?? '')),
            'callback_info' => (string) $tx->id,
        ]);
        $j = (array) $res->json();
        if (! $res->successful() || empty($j['reference']) || empty($j['payment_url'])) {
            throw new PaymentException('FeexPay (carte) : '.self::reason($j, $res->status()));
        }

        return ['reference' => (string) $j['reference'], 'payment_url' => (string) $j['payment_url']];
    }

    public function verify(PaymentTransaction $tx): string
    {
        if (! $tx->reference) {
            return 'pending';
        }
        $state = $this->status($tx, $tx->reference);
        if ($state !== 'paid') {
            // Essai précédent (autre réseau, nouvel envoi) validé après coup par le client
            foreach (array_reverse((array) (($tx->meta ?? [])['refs'] ?? [])) as $old) {
                if (is_string($old) && $old !== '' && $old !== $tx->reference && $this->status($tx, $old) === 'paid') {
                    return 'paid';
                }
            }
        }

        return $state;
    }

    protected function status(PaymentTransaction $tx, string $reference): string
    {
        $j = (array) $this->client()->get($this->base().'/api/transactions/public/single/status/'.rawurlencode($reference))->json();
        $status = strtoupper((string) ($j['status'] ?? ''));
        if ($status === 'SUCCESSFUL') {
            // Paiement FeexPay rattaché à un autre achat (callback_info) : ne règle pas celui-ci
            $info = $j['callback_info'] ?? null;
            if (is_string($info) && $info !== '' && $info !== (string) $tx->id) {
                return 'failed';
            }
            $this->confirm($j['amount'] ?? 0, $tx->currency);

            return 'paid';
        }

        return in_array($status, ['FAILED', 'CANCELLED', 'CANCELED', 'EXPIRED'], true) ? 'failed' : 'pending';
    }

    public function check(): string
    {
        $res = $this->client()->get($this->base().'/api/balance/public/getByShop/'.rawurlencode($this->key('shop_id')));
        if (in_array($res->status(), [401, 403], true)) {
            throw new PaymentException('FeexPay refuse la clé API ('.($this->test() ? 'sandbox' : 'production').'). Vérifiez aussi que la clé correspond à ce mode.');
        }
        if ($res->status() === 404) {
            throw new PaymentException('FeexPay ne trouve pas cette boutique : vérifiez l\'identifiant (menu Développeurs).');
        }
        if (! $res->successful()) {
            throw new PaymentException('FeexPay : réponse inattendue (HTTP '.$res->status().').');
        }

        return 'Clé et boutique FeexPay valides ('.($this->test() ? 'sandbox' : 'production').').';
    }

    /** « Awa Koné » → [Awa, Koné] */
    protected static function names(string $name): array
    {
        $p = preg_split('/\s+/', trim($name), 2) ?: [];

        return [mb_substr($p[0] ?? '', 0, 60), mb_substr($p[1] ?? '', 0, 60)];
    }

    /** Sans caractères spéciaux, 40 caractères au plus (exigence de certains opérateurs). */
    protected static function description(string $s): string
    {
        $s = \Illuminate\Support\Str::ascii($s);

        return mb_substr(trim(preg_replace('/\s+/', ' ', preg_replace('/[^A-Za-z0-9 ]+/', ' ', $s) ?? '') ?? ''), 0, 40);
    }

    protected static function reason(array $j, int $status): string
    {
        $m = $j['message'] ?? $j['responsemsg'] ?? $j['error'] ?? null;
        if (is_array($m)) {
            $m = implode(' ', array_filter($m, 'is_string'));
        }

        return trim((is_string($m) && $m !== '' ? $m : 'demande refusée').' (HTTP '.$status.')');
    }
}
