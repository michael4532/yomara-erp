<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

// Photo de profil choisie par chaque utilisateur (discussions, e-mails, menus)
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('users', 'avatar_path')) {
            Schema::table('users', fn (Blueprint $t) => $t->string('avatar_path', 255)->nullable());
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('users', 'avatar_path')) {
            Schema::table('users', fn (Blueprint $t) => $t->dropColumn('avatar_path'));
        }
    }
};
