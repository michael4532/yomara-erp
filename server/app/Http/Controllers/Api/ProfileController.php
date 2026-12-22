<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\User;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

/** Mon profil : chaque utilisateur règle son nom, sa fonction, son téléphone et sa photo (discussions, e-mails, menus). */
class ProfileController extends Controller
{
    public static function avatarUrl(?string $path): ?string
    {
        return $path ? Storage::disk('public')->url($path) : null;
    }

    /** Réseaux proposés sur le profil (liens affichés aux collègues dans YoChat). */
    public const SOCIALS = ['linkedin', 'facebook', 'instagram', 'x', 'tiktok', 'youtube', 'whatsapp', 'website'];

    public static function payload(User $u): array
    {
        return ['id' => $u->id, 'name' => $u->name, 'email' => $u->email, 'phone' => $u->phone, 'job_title' => $u->job_title, 'avatar_url' => self::avatarUrl($u->avatar_path)] + self::card($u);
    }

    /** Ce que les collègues voient en ouvrant la fiche d'une personne. */
    public static function card($u): array
    {
        $soc = $u->socials ?? null;
        $soc = is_string($soc) ? (json_decode($soc, true) ?: []) : (array) $soc;

        return ['bio' => $u->bio ?? null, 'contact_email' => $u->contact_email ?? null, 'socials' => array_filter(array_intersect_key($soc, array_flip(self::SOCIALS)))];
    }

    /** Lien social nettoyé : URL complète en https, ou rien. */
    protected static function cleanLink(?string $v, string $net): ?string
    {
        $v = trim((string) $v);
        if ($v === '') {
            return null;
        }
        if ($net === 'whatsapp') {
            $d = preg_replace('/\D+/', '', $v);

            return strlen($d) >= 8 ? 'https://wa.me/'.$d : null;
        }
        if (! preg_match('#^https?://#i', $v)) {
            $v = 'https://'.ltrim($v, '/@');
        }

        return filter_var($v, FILTER_VALIDATE_URL) && preg_match('#^https?://#i', $v) ? mb_substr($v, 0, 300) : null;
    }

    public function show(Request $r)
    {
        return ['data' => self::payload($r->user())];
    }

    public function update(Request $r)
    {
        $u = $r->user();
        $v = $r->validate([
            'name' => 'required|string|min:2|max:120',
            'job_title' => 'nullable|string|max:120',
            'phone' => 'nullable|string|max:40',
            'mail_sender' => 'boolean',
            'bio' => 'nullable|string|max:200',
            'contact_email' => 'nullable|email|max:160',
            'socials' => 'nullable|array',
            'socials.*' => 'nullable|string|max:300', // mettre aussi ce nom comme expéditeur de mes boîtes YoMail personnelles
        ]);
        abort_if(\App\Platform\StoreDemo::isDemoUser($u) && $v['name'] !== $u->name, 422, 'Le nom du compte de démonstration ne se change pas.');
        $fill = ['name' => trim($v['name']), 'job_title' => isset($v['job_title']) ? trim($v['job_title']) ?: null : null, 'phone' => isset($v['phone']) ? trim($v['phone']) ?: null : $u->phone];
        if (Schema::hasColumn('users', 'socials')) {
            if ($r->has('bio')) {
                $fill['bio'] = trim((string) ($v['bio'] ?? '')) ?: null;
            }
            if ($r->has('contact_email')) {
                $fill['contact_email'] = $v['contact_email'] ?? null;
            }
            if ($r->has('socials')) {
                $soc = [];
                foreach (self::SOCIALS as $net) {
                    if ($link = self::cleanLink($v['socials'][$net] ?? null, $net)) {
                        $soc[$net] = $link;
                    }
                }
                $fill['socials'] = $soc ? json_encode($soc) : null;
            }
        }
        $u->forceFill($fill)->save();
        $boxes = 0;
        if (($v['mail_sender'] ?? false) && Schema::hasTable('mb_accounts')) {
            $boxes = DB::table('mb_accounts')->where('company_id', $u->company_id)->where('user_id', $u->id)->update(['display_name' => $u->name, 'updated_at' => now()]);
        }

        return ['data' => self::payload($u), 'mailboxes' => $boxes];
    }

    public function avatar(Request $r)
    {
        $r->validate(['photo' => 'required|file|image|mimes:jpg,jpeg,png,webp|max:6144']);
        $u = $r->user();
        $data = (string) file_get_contents($r->file('photo')->getRealPath());
        // Recadrée au carré et réduite (512 px) : légère partout, y compris dans les signatures d'e-mail
        if ($src = \App\Support\ImageGuard::open($data)) {
            $w = imagesx($src);
            $h = imagesy($src);
            $side = min($w, $h);
            $size = min(512, $side);
            $dst = imagecreatetruecolor($size, $size);
            imagecopyresampled($dst, $src, 0, 0, intdiv($w - $side, 2), intdiv($h - $side, 2), $size, $size, $side, $side);
            ob_start();
            imagejpeg($dst, null, 86);
            $data = (string) ob_get_clean();
            $ext = 'jpg';
        } else {
            abort(422, 'Image illisible ou trop grande (40 mégapixels au plus).');
        }
        $path = 'avatars/'.$u->company_id.'/'.$u->id.'-'.Str::random(10).'.'.$ext;
        Storage::disk('public')->put($path, $data);
        if ($u->avatar_path) {
            Storage::disk('public')->delete($u->avatar_path);
        }
        $u->forceFill(['avatar_path' => $path])->save();

        return ['data' => self::payload($u)];
    }

    public function removeAvatar(Request $r)
    {
        $u = $r->user();
        if ($u->avatar_path) {
            Storage::disk('public')->delete($u->avatar_path);
            $u->forceFill(['avatar_path' => null])->save();
        }

        return ['data' => self::payload($u)];
    }
}
