<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Partage d'un document avec des collègues (lecteur ou éditeur), même hors de leurs dossiers. */
return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('dc_file_members')) {
            return;
        }
        Schema::create('dc_file_members', function (Blueprint $t) {
            $t->id();
            $t->unsignedBigInteger('company_id')->index();
            $t->uuid('file_id');
            $t->unsignedBigInteger('user_id');
            $t->string('role', 10)->default('viewer');
            $t->unsignedBigInteger('added_by')->nullable();
            $t->timestamps();
            $t->unique(['file_id', 'user_id']);
            $t->index(['company_id', 'user_id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('dc_file_members');
    }
};
