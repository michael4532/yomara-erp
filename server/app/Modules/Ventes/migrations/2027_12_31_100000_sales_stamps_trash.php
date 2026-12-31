<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Ventes : cachets et signatures de la société (bibliothèque), apposés à la validation d'un devis ou d'une facture,
 * avec l'historique de chaque pose. Le document garde une copie figée de ce qui a été apposé.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('sales_stamps')) {
            Schema::create('sales_stamps', function (Blueprint $t) {
                $t->id();
                $t->foreignId('company_id')->index();
                $t->string('name', 120);
                $t->string('kind', 12)->default('stamp'); // stamp (cachet), signature
                $t->mediumText('image'); // PNG / JPEG en data URL (≤ 400 Ko), pour un PDF identique hors ligne
                $t->string('signer_name', 120)->nullable();
                $t->string('signer_title', 120)->nullable();
                $t->json('doc_types')->nullable(); // null : tous les documents
                $t->boolean('is_default')->default(false);
                $t->boolean('active')->default(true);
                $t->json('user_ids')->nullable(); // null : toute personne habilitée à valider ; sinon seulement ces personnes
                $t->foreignId('created_by')->nullable();
                $t->timestamps();
            });
        }
        if (! Schema::hasTable('sales_stamp_uses')) {
            Schema::create('sales_stamp_uses', function (Blueprint $t) {
                $t->id();
                $t->foreignId('company_id')->index();
                $t->foreignId('stamp_id')->index();
                $t->uuid('document_id')->index();
                $t->string('document_ref', 60)->nullable();
                $t->string('action', 12)->default('applied'); // applied, removed
                $t->foreignId('user_id')->nullable();
                $t->string('user_name', 120)->nullable();
                $t->string('ip', 45)->nullable();
                $t->timestamp('created_at')->nullable();
            });
        }
        // Image figée de chaque pose (par empreinte) : les documents n'en portent que la référence (synchronisation légère)
        if (! Schema::hasTable('sales_stamp_images')) {
            Schema::create('sales_stamp_images', function (Blueprint $t) {
                $t->string('sha', 40)->primary();
                $t->foreignId('company_id')->index();
                $t->mediumText('image');
                $t->timestamp('created_at')->nullable();
            });
        }
        if (! Schema::hasColumn('trade_documents', 'stamps')) {
            Schema::table('trade_documents', fn (Blueprint $t) => $t->json('stamps')->nullable());
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('sales_stamp_images');
        Schema::dropIfExists('sales_stamp_uses');
        Schema::dropIfExists('sales_stamps');
        if (Schema::hasColumn('trade_documents', 'stamps')) {
            Schema::table('trade_documents', fn (Blueprint $t) => $t->dropColumn('stamps'));
        }
    }
};
