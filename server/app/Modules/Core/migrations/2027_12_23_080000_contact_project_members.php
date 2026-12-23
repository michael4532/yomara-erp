<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Équipes de projet : le créateur d'un projet (ou d'un salon) en est le chef ; il invite des collaborateurs
 * (chef de projet adjoint, commercial projet, observateur) et choisit ce que chacun peut faire dans le projet.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('ct_project_members')) {
            Schema::create('ct_project_members', function (Blueprint $t) {
                $t->uuid('id')->primary();
                $t->foreignId('company_id')->index();
                $t->uuid('project_id')->index();
                $t->unsignedBigInteger('user_id')->index();
                $t->string('role', 20)->default('sales'); // manager · co_manager · sales · viewer
                $t->json('rights')->nullable();
                $t->unsignedBigInteger('added_by')->nullable();
                $t->unsignedInteger('version')->default(0);
                $t->timestamps();
                $t->softDeletes();
                $t->index(['project_id', 'user_id']);
            });
        }
        if (! Schema::hasColumn('ct_projects', 'owner_id')) {
            Schema::table('ct_projects', fn (Blueprint $t) => $t->unsignedBigInteger('owner_id')->nullable());
        }
        if (Schema::hasTable('ev_bookings') && ! Schema::hasColumn('ev_bookings', 'sold_by')) {
            Schema::table('ev_bookings', fn (Blueprint $t) => $t->unsignedBigInteger('sold_by')->nullable());
        }
        // Accès « ses projets » réglés la veille : deviennent des membres (commercial projet voyant tous les contacts du projet)
        if (Schema::hasColumn('users', 'contact_project_ids')) {
            foreach (DB::table('users')->where('contact_scope', 'projects')->get(['id', 'company_id', 'contact_project_ids']) as $u) {
                foreach ((array) json_decode((string) $u->contact_project_ids, true) as $pid) {
                    if (DB::table('ct_projects')->where('id', $pid)->exists() && ! DB::table('ct_project_members')->where('project_id', $pid)->where('user_id', $u->id)->exists()) {
                        $mid = (string) Str::uuid();
                        DB::table('ct_project_members')->insert(['id' => $mid, 'company_id' => $u->company_id, 'project_id' => $pid, 'user_id' => $u->id,
                            'role' => 'sales', 'rights' => json_encode(['contacts' => 'all', 'revenue' => 'all']), 'version' => 1, 'created_at' => now(), 'updated_at' => now()]);
                        DB::table('sync_changes')->insert(['company_id' => $u->company_id, 'entity' => 'ct_project_members', 'record_id' => $mid, 'op' => 'upsert', 'created_at' => now()]);
                    }
                }
                DB::table('users')->where('id', $u->id)->update(['contact_scope' => 'own']);
            }
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('ct_project_members');
    }
};
