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

    public static function payload(User $u): array
    {
        return ['id' => $u->id, 'name' => $u->name, 'email' => $u->email, 'phone' => $u->phone, 'job_title' => $u->job_title, 'avatar_url' => self::avatarUrl($u->avatar_path)];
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
            'mail_sender' => 'boolean', // mettre aussi ce nom comme expéditeur de mes boîtes YoMail personnelles
        ]);
        abort_if(\App\Platform\StoreDemo::isDemoUser($u) && $v['name'] !== $u->name, 422, 'Le nom du compte de démonstration ne se change pas.');
        $u->forceFill(['name' => trim($v['name']), 'job_title' => isset($v['job_title']) ? trim($v['job_title']) ?: null : null, 'phone' => isset($v['phone']) ? trim($v['phone']) ?: null : $u->phone])->save();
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
        if (function_exists('imagecreatefromstring') && ($src = @imagecreatefromstring($data))) {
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
            $ext = strtolower($r->file('photo')->getClientOriginalExtension() ?: 'jpg');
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
