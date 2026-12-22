<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

// YoBusiness : date de la dernière reprise de l'historique du téléphone
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('wa_settings', 'history_imported_at')) {
            Schema::table('wa_settings', fn (Blueprint $t) => $t->timestamp('history_imported_at')->nullable());
        }
    }

    public function down(): void
    {
        Schema::table('wa_settings', fn (Blueprint $t) => $t->dropColumn('history_imported_at'));
    }
};
