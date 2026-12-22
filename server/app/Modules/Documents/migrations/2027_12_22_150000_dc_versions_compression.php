<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

// Compression des documents : taille d'origine (gain affiché) et date du passage du compresseur
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('dc_versions', function (Blueprint $t) {
            if (! Schema::hasColumn('dc_versions', 'original_size')) {
                $t->unsignedBigInteger('original_size')->nullable();
            }
            if (! Schema::hasColumn('dc_versions', 'optimized_at')) {
                $t->timestamp('optimized_at')->nullable();
            }
        });
    }

    public function down(): void
    {
        Schema::table('dc_versions', function (Blueprint $t) {
            $t->dropColumn(['original_size', 'optimized_at']);
        });
    }
};
