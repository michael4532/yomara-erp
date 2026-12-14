<?php

namespace App\Modules\Mailbox\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Support\Facades\Crypt;

/** Compte de messagerie : IMAP, POP3, Microsoft 365 (Graph) ou Google (IMAP + OAuth). */
class Account extends Model
{
    use BelongsToCompany;

    protected $table = 'mb_accounts';

    protected $guarded = ['id', 'company_id'];

    protected $hidden = ['credentials'];

    public const PROVIDERS = ['imap' => 'IMAP / SMTP', 'pop3' => 'POP3 / SMTP', 'microsoft' => 'Microsoft 365 / Outlook', 'google' => 'Gmail / Google Workspace'];

    /** Date à partir de laquelle les messages sont gardés ; null = tous (« Indéfini », réglage par défaut). */
    public function since(): ?\Illuminate\Support\Carbon
    {
        return $this->sync_days > 0 ? now()->subDays($this->sync_days) : null;
    }

    protected function casts(): array
    {
        return ['settings' => 'array', 'state' => 'array', 'shared_with' => 'array', 'user_id' => 'integer', 'sync_days' => 'integer', 'calendar_sync' => 'boolean',
            'last_sync_at' => 'datetime', 'next_sync_at' => 'datetime'];
    }

    public function folders(): HasMany
    {
        return $this->hasMany(Folder::class, 'account_id');
    }

    public function secret(): array
    {
        return $this->credentials ? (json_decode(rescue(fn () => Crypt::decryptString($this->credentials), '{}', false), true) ?: []) : [];
    }

    public function setSecret(array $v): static
    {
        $this->credentials = Crypt::encryptString(json_encode($v));

        return $this;
    }

    public function setting(string $k, $default = null)
    {
        return $this->settings[$k] ?? $default;
    }

    public function stateValue(string $k, $default = null)
    {
        return $this->state[$k] ?? $default;
    }

    public function putState(array $v): void
    {
        $this->state = array_merge($this->state ?? [], $v);
    }

    public function isOAuth(): bool
    {
        return in_array($this->provider, ['microsoft', 'google'], true);
    }

    /** L'utilisateur peut-il lire cette boîte ? (la sienne ou une boîte partagée qui lui est attribuée) */
    public function readableBy(int $userId): bool
    {
        return $this->user_id === $userId || ($this->user_id === null && in_array($userId, array_map('intval', $this->shared_with ?? []), true));
    }

    /**
     * Boîte déjà connectée dans la société (par cet utilisateur, partagée, ou par un collègue) : message expliquant
     * quoi faire, sinon null. Une même adresse n'est connectée qu'une fois (sinon messages en double).
     */
    public static function duplicateMessage(string $email, int $userId, ?int $companyId = null, ?int $exceptId = null): ?string
    {
        $q = static::withoutGlobalScopes()->where('company_id', $companyId ?? app('tenant')->id)->where('email', mb_strtolower(trim($email)));
        if ($exceptId) {
            $q->where('id', '!=', $exceptId);
        }
        $a = $q->orderByRaw('user_id = ? desc', [$userId])->first();
        if (! $a) {
            return null;
        }
        if ((int) $a->user_id === $userId) {
            return 'La boîte '.$a->email.' est déjà ajoutée dans vos comptes.';
        }
        if ($a->user_id === null) {
            return $a->readableBy($userId)
                ? 'La boîte '.$a->email.' est déjà partagée avec vous : elle figure dans vos comptes.'
                : 'La boîte '.$a->email.' est déjà connectée comme boîte partagée : demandez à un gestionnaire de la boîte mail de vous y donner accès.';
        }
        $owner = \App\Models\User::withoutGlobalScopes()->whereKey($a->user_id)->value('name');

        return 'La boîte '.$a->email.' est déjà connectée par '.($owner ?: 'un collègue').' : demandez-lui de la partager avec vous plutôt que de l\'ajouter une seconde fois.';
    }

    public static function forUser(int $userId)
    {
        return static::query()->where(fn ($q) => $q->where('user_id', $userId)->orWhere(fn ($q) => $q->whereNull('user_id')->whereJsonContains('shared_with', $userId)));
    }
}
