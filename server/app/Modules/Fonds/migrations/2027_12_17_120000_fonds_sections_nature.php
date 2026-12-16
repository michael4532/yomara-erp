<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Budgets type « devis matériel » : sections avec sous-totaux, nature (achat, location, en stock), prix à confirmer, événement. */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('af_lines', function (Blueprint $t) {
            $t->string('section', 120)->nullable();
            $t->string('nature', 12)->nullable(); // purchase, rental, stock, service
            $t->boolean('price_pending')->default(false);
        });
        Schema::table('af_requests', function (Blueprint $t) {
            $t->string('event_id', 40)->nullable()->index();
        });
    }

    public function down(): void
    {
        Schema::table('af_lines', fn (Blueprint $t) => $t->dropColumn(['section', 'nature', 'price_pending']));
        Schema::table('af_requests', fn (Blueprint $t) => $t->dropColumn('event_id'));
    }
};
