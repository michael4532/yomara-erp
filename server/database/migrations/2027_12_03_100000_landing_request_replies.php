<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Réponses envoyées depuis l'ERP aux demandes du site (contact, devis, suppression de compte…). */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('landing_requests', function (Blueprint $t) {
            $t->json('replies')->nullable();
        });
    }

    public function down(): void
    {
        Schema::table('landing_requests', fn (Blueprint $t) => $t->dropColumn('replies'));
    }
};
