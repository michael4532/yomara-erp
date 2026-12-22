<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Profil YoChat : petite présentation, e-mail de contact et liens sociaux affichés aux collègues. */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('users', function (Blueprint $t) {
            if (! Schema::hasColumn('users', 'bio')) {
                $t->string('bio', 200)->nullable();
            }
            if (! Schema::hasColumn('users', 'contact_email')) {
                $t->string('contact_email', 160)->nullable();
            }
            if (! Schema::hasColumn('users', 'socials')) {
                $t->json('socials')->nullable();
            }
        });
    }

    public function down(): void
    {
        Schema::table('users', fn (Blueprint $t) => $t->dropColumn(['bio', 'contact_email', 'socials']));
    }
};
