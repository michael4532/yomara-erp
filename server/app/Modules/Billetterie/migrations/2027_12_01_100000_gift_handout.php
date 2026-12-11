<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Remise de cadeaux scannée à la borne : un cadeau par visiteur (billet, téléphone ou e-mail). */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('ev_checkins', function (Blueprint $t) {
            $t->string('purpose', 10)->default('entry');
        });
        Schema::table('ev_tickets', function (Blueprint $t) {
            $t->timestamp('gift_at')->nullable();
            $t->string('gift_gate', 60)->nullable();
        });
    }

    public function down(): void
    {
        Schema::table('ev_tickets', fn (Blueprint $t) => $t->dropColumn(['gift_at', 'gift_gate']));
        Schema::table('ev_checkins', fn (Blueprint $t) => $t->dropColumn('purpose'));
    }
};
