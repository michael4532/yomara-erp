<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Équipe de l'événement (qui voit quelles listes), espace exposant activable avec suivi des connexions,
 * avantages des formules livrés, fil d'activité et messages du support, programme de l'événement.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('ev_events', function (Blueprint $t) {
            $t->unsignedBigInteger('created_by')->nullable();
            $t->boolean('restricted')->default(false);
            $t->json('team')->nullable();
            $t->string('program_pdf_path')->nullable();
            $t->string('program_pdf_name')->nullable();
            $t->boolean('program_public')->default(true);
        });

        Schema::table('ev_bookings', function (Blueprint $t) {
            $t->string('category', 20)->default('exposant');
            $t->boolean('space_enabled')->default(false);
            $t->timestamp('space_invited_at')->nullable();
            $t->string('space_invited_via', 20)->nullable();
            $t->timestamp('space_last_login_at')->nullable();
            $t->unsignedInteger('space_login_count')->default(0);
            $t->json('benefits_done')->nullable();
            $t->unsignedInteger('unread_messages')->default(0);
        });
        // Les liens d'espace déjà transmis restent valables
        DB::table('ev_bookings')->whereIn('status', ['option', 'confirmed'])->update(['space_enabled' => true]);

        Schema::create('ev_program_items', function (Blueprint $t) {
            $t->uuid('id')->primary();
            $t->foreignId('company_id')->index();
            $t->uuid('event_id')->index();
            $t->date('day');
            $t->string('start_time', 5)->nullable();
            $t->string('end_time', 5)->nullable();
            $t->string('kind', 20)->default('session');
            $t->string('title');
            $t->string('speaker')->nullable();
            $t->string('place', 120)->nullable();
            $t->text('description')->nullable();
            $t->unsignedSmallInteger('sort')->default(0);
            $t->unsignedInteger('version')->default(0);
            $t->timestamps();
            $t->softDeletes();
        });

        Schema::create('ev_activity', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id')->index();
            $t->uuid('event_id')->index();
            $t->uuid('booking_id')->nullable()->index();
            $t->unsignedBigInteger('user_id')->nullable();
            $t->string('actor', 160)->nullable();
            $t->string('type', 20); // login, message, reply, profile, update, access_on, access_off, invite, benefit, partner, program
            $t->text('body')->nullable();
            $t->timestamp('created_at')->nullable();
            $t->index(['booking_id', 'type']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('ev_activity');
        Schema::dropIfExists('ev_program_items');
        Schema::table('ev_bookings', fn (Blueprint $t) => $t->dropColumn(['category', 'space_enabled', 'space_invited_at', 'space_invited_via', 'space_last_login_at', 'space_login_count', 'benefits_done', 'unread_messages']));
        Schema::table('ev_events', fn (Blueprint $t) => $t->dropColumn(['created_by', 'restricted', 'team', 'program_pdf_path', 'program_pdf_name', 'program_public']));
    }
};
