<?php

namespace App\Modules\Documents\Models;

use App\Models\Concerns\BelongsToCompany;
use Illuminate\Database\Eloquent\Model;

class DocShare extends Model
{
    use BelongsToCompany;

    protected $table = 'dc_shares';

    protected $fillable = ['file_id', 'folder_id', 'expires_at', 'max_downloads'];

    protected $hidden = ['token', 'token_hash', 'password_hash', 'company_id'];

    protected $appends = ['has_password'];

    protected function casts(): array
    {
        return ['token' => 'encrypted', 'expires_at' => 'datetime', 'revoked_at' => 'datetime', 'last_access_at' => 'datetime', 'downloads' => 'integer', 'max_downloads' => 'integer'];
    }

    public function getHasPasswordAttribute(): bool
    {
        return (bool) $this->password_hash;
    }

    /** Lien direct du fichier (balise <img> d'un e-mail ou d'un modèle HTML) : fichier seul, image ou média, sans mot de passe. */
    public function directUrl(): ?string
    {
        if (! $this->file_id || $this->password_hash) {
            return null;
        }
        $f = DocFile::withoutGlobalScopes()->find($this->file_id);
        if (! $f || ! isset(\App\Modules\Documents\ShareController::DIRECT[strtolower((string) $f->extension)])) {
            return null;
        }

        return $this->url().'/img/'.rawurlencode((string) $f->name);
    }

    public function url(): string
    {
        return rtrim(config('app.url'), '/').'/d/'.$this->token;
    }

    public function active(): bool
    {
        return ! $this->revoked_at && (! $this->expires_at || $this->expires_at->isFuture()) && (! $this->max_downloads || $this->downloads < $this->max_downloads);
    }
}
