<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

// Brouillons : contenu tel que saisi dans l'éditeur (destinataires, objet, HTML) pour rouvrir le message à l'identique
return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('mb_messages') && ! Schema::hasColumn('mb_messages', 'draft_payload')) {
            Schema::table('mb_messages', function (Blueprint $t) {
                $t->longText('draft_payload')->nullable();
            });
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('mb_messages', 'draft_payload')) {
            Schema::table('mb_messages', fn (Blueprint $t) => $t->dropColumn('draft_payload'));
        }
    }
};
