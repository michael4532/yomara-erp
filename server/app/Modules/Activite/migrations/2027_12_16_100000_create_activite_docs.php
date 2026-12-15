<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Rapports rédigés librement (titres, listes, tableaux, images), leurs destinataires et les modèles réutilisables. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('ra_docs')) {
            Schema::create('ra_docs', function (Blueprint $t) {
                $t->id();
                $t->foreignId('company_id')->index();
                $t->unsignedBigInteger('user_id')->index();
                $t->string('title', 200);
                $t->string('subtitle', 255)->nullable();
                $t->date('period_start')->nullable();
                $t->date('period_end')->nullable();
                $t->longText('blocks')->nullable(); // JSON
                $t->string('status', 10)->default('draft')->index(); // draft, sent, approved, returned
                $t->unsignedBigInteger('supervisor_id')->nullable()->index();
                $t->text('message')->nullable();
                $t->timestamp('sent_at')->nullable();
                $t->unsignedBigInteger('reviewed_by')->nullable();
                $t->timestamp('reviewed_at')->nullable();
                $t->text('review_comment')->nullable();
                $t->unsignedBigInteger('template_id')->nullable();
                $t->timestamps();
            });
        }
        if (! Schema::hasTable('ra_doc_recipients')) {
            Schema::create('ra_doc_recipients', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('doc_id')->index();
                $t->foreignId('company_id')->index();
                $t->string('kind', 12); // supervisor, user, email
                $t->unsignedBigInteger('user_id')->nullable()->index();
                $t->string('email', 190)->nullable();
                $t->string('name', 160)->nullable();
                $t->string('format', 6)->nullable(); // pdf, word (e-mail)
                $t->timestamp('sent_at')->nullable();
                $t->timestamp('read_at')->nullable();
                $t->string('error', 300)->nullable();
                $t->timestamps();
            });
        }
        if (! Schema::hasTable('ra_templates')) {
            Schema::create('ra_templates', function (Blueprint $t) {
                $t->id();
                $t->foreignId('company_id')->index();
                $t->unsignedBigInteger('user_id')->nullable();
                $t->string('name', 160);
                $t->string('title', 200)->nullable();
                $t->string('subtitle', 255)->nullable();
                $t->longText('blocks')->nullable();
                $t->boolean('shared')->default(true);
                $t->timestamps();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('ra_templates');
        Schema::dropIfExists('ra_doc_recipients');
        Schema::dropIfExists('ra_docs');
    }
};
