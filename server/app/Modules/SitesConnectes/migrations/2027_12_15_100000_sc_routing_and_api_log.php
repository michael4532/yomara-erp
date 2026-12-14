<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Routage des formulaires (étape, commercial, segment par formulaire) et journal des appels de l'API serveur. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('sc_sites', 'routing')) {
            Schema::table('sc_sites', fn (Blueprint $t) => $t->json('routing')->nullable());
        }
        if (! Schema::hasColumn('sc_forms', 'contact_id')) {
            Schema::table('sc_forms', function (Blueprint $t) {
                $t->string('contact_id', 64)->nullable();
                $t->string('external_ref', 64)->nullable()->index();
            });
        }
        if (! Schema::hasTable('sc_api_calls')) {
            Schema::create('sc_api_calls', function (Blueprint $t) {
                $t->id();
                $t->foreignId('company_id')->index();
                $t->unsignedBigInteger('site_id')->index();
                $t->string('form', 120)->nullable();
                $t->string('external_ref', 64)->nullable();
                $t->unsignedSmallInteger('status');
                $t->string('result', 20)->nullable(); // created, updated, test, invalid
                $t->string('error', 500)->nullable();
                $t->unsignedBigInteger('form_id')->nullable();
                $t->string('lead_id', 64)->nullable();
                $t->string('contact_id', 64)->nullable();
                $t->string('ip', 45)->nullable();
                $t->timestamp('created_at')->nullable();
                $t->index(['site_id', 'id']);
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('sc_api_calls');
    }
};
