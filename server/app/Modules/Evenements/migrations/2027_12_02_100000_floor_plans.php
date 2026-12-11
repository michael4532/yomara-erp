<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Plans de masse modifiables : plusieurs espaces (halls, extérieur, étage) par événement, plan réel en fond,
 * positions et tailles en mètres (décimales), rotation, éléments du site (entrées, scène, toilettes…).
 * Le « plan principal » reste porté par l'événement (hall_id vide) : rien ne change pour les plans existants.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('ev_events', function (Blueprint $t) {
            $t->string('plan_name', 80)->nullable();
            $t->string('plan_bg_path')->nullable();
            $t->decimal('plan_grid', 5, 2)->default(1);
        });
        Schema::table('ev_spaces', function (Blueprint $t) {
            $t->decimal('x', 8, 2)->default(0)->change();
            $t->decimal('y', 8, 2)->default(0)->change();
            $t->decimal('w', 8, 2)->default(1)->change();
            $t->decimal('h', 8, 2)->default(1)->change();
            $t->uuid('hall_id')->nullable()->index();
            $t->smallInteger('rotation')->default(0);
        });
        Schema::create('ev_halls', function (Blueprint $t) {
            $t->uuid('id')->primary();
            $t->foreignId('company_id')->index();
            $t->uuid('event_id')->index();
            $t->string('name', 80);
            $t->unsignedSmallInteger('width')->default(40);
            $t->unsignedSmallInteger('height')->default(25);
            $t->decimal('grid', 5, 2)->default(1);
            $t->string('bg_path')->nullable();
            $t->unsignedSmallInteger('sort')->default(0);
            $t->unsignedInteger('version')->default(0);
            $t->timestamps();
            $t->softDeletes();
        });
        Schema::create('ev_plan_items', function (Blueprint $t) {
            $t->uuid('id')->primary();
            $t->foreignId('company_id')->index();
            $t->uuid('event_id')->index();
            $t->uuid('hall_id')->nullable()->index();
            $t->string('kind', 20)->default('zone');
            $t->string('label', 120)->nullable();
            $t->decimal('x', 8, 2)->default(0);
            $t->decimal('y', 8, 2)->default(0);
            $t->decimal('w', 8, 2)->default(2);
            $t->decimal('h', 8, 2)->default(2);
            $t->smallInteger('rotation')->default(0);
            $t->string('color', 9)->nullable();
            $t->unsignedSmallInteger('sort')->default(0);
            $t->unsignedInteger('version')->default(0);
            $t->timestamps();
            $t->softDeletes();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('ev_plan_items');
        Schema::dropIfExists('ev_halls');
        Schema::table('ev_spaces', fn (Blueprint $t) => $t->dropColumn(['hall_id', 'rotation']));
        Schema::table('ev_events', fn (Blueprint $t) => $t->dropColumn(['plan_name', 'plan_bg_path', 'plan_grid']));
    }
};
