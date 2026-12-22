<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

// Campagnes WhatsApp (API Cloud de Meta) : modèle approuvé, langue et variables
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('mk_campaigns', function (Blueprint $t) {
            if (! Schema::hasColumn('mk_campaigns', 'wa_template')) {
                $t->string('wa_template', 120)->nullable();
                $t->string('wa_language', 12)->nullable();
                $t->json('wa_params')->nullable();
            }
        });
    }

    public function down(): void
    {
        Schema::table('mk_campaigns', fn (Blueprint $t) => $t->dropColumn(['wa_template', 'wa_language', 'wa_params']));
    }
};
