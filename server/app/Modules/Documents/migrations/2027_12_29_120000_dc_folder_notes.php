<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Documents : note / consignes affichées en tête d'un dossier pour les personnes qui y ont accès. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('dc_folders', 'note')) {
            Schema::table('dc_folders', function (Blueprint $t) {
                $t->text('note')->nullable();
                $t->string('note_by', 120)->nullable();
                $t->timestamp('note_at')->nullable();
            });
        }
    }

    public function down(): void
    {
        Schema::table('dc_folders', fn (Blueprint $t) => $t->dropColumn(['note', 'note_by', 'note_at']));
    }
};
