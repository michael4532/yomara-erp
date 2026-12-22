<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Projets de contacts : chaque contact est rangé dans un ou plusieurs projets (SELAB Livestock Show, SELAB Fisheries…),
 * et chaque utilisateur voit tous les contacts, ceux de ses projets, ou seulement les siens.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('ct_projects')) {
            Schema::create('ct_projects', function (Blueprint $t) {
                $t->uuid('id')->primary();
                $t->foreignId('company_id')->index();
                $t->string('name', 120);
                $t->string('color', 9)->nullable();
                $t->string('description', 500)->nullable();
                $t->boolean('active')->default(true);
                $t->unsignedInteger('version')->default(0);
                $t->timestamps();
                $t->softDeletes();
            });
        }
        if (! Schema::hasColumn('partners', 'project_ids')) {
            Schema::table('partners', fn (Blueprint $t) => $t->json('project_ids')->nullable());
        }
        Schema::table('users', function (Blueprint $t) {
            if (! Schema::hasColumn('users', 'contact_scope')) {
                $t->string('contact_scope', 10)->nullable(); // null/all : tous · projects : ses projets + les siens · own : les siens
            }
            if (! Schema::hasColumn('users', 'contact_project_ids')) {
                $t->json('contact_project_ids')->nullable();
            }
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('ct_projects');
    }
};
