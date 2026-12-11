<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Discussions d'équipe : conversations (privées ou groupes), membres, messages (texte, vocal, fichier, réunion). */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('chat_conversations', function (Blueprint $t) {
            $t->uuid('id')->primary();
            $t->foreignId('company_id')->index();
            $t->string('type', 10)->default('direct'); // direct, group
            $t->string('name', 120)->nullable();
            $t->string('description', 500)->nullable();
            $t->string('color', 9)->nullable();
            $t->string('direct_key', 64)->nullable()->index(); // « idA-idB » pour retrouver une conversation privée
            $t->unsignedBigInteger('created_by')->nullable();
            $t->unsignedBigInteger('last_message_id')->nullable();
            $t->timestamp('last_message_at')->nullable()->index();
            $t->timestamps();
        });
        Schema::create('chat_members', function (Blueprint $t) {
            $t->id();
            $t->uuid('conversation_id')->index();
            $t->unsignedBigInteger('user_id')->index();
            $t->string('role', 10)->default('member'); // admin, member
            $t->unsignedBigInteger('last_read_id')->default(0);
            $t->boolean('muted')->default(false);
            $t->boolean('pinned')->default(false);
            $t->timestamp('left_at')->nullable();
            $t->timestamps();
            $t->unique(['conversation_id', 'user_id']);
        });
        Schema::create('chat_messages', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id')->index();
            $t->uuid('conversation_id');
            $t->unsignedBigInteger('user_id')->nullable();
            $t->string('kind', 10)->default('text'); // text, audio, image, file, meet, system
            $t->text('body')->nullable();
            $t->string('file_path')->nullable();
            $t->string('file_name')->nullable();
            $t->unsignedInteger('file_size')->nullable();
            $t->string('mime', 100)->nullable();
            $t->unsignedSmallInteger('duration')->nullable(); // vocal, en secondes
            $t->json('meta')->nullable();
            $t->unsignedBigInteger('reply_to_id')->nullable();
            $t->timestamp('edited_at')->nullable();
            $t->softDeletes();
            $t->timestamps();
            $t->index(['conversation_id', 'id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('chat_messages');
        Schema::dropIfExists('chat_members');
        Schema::dropIfExists('chat_conversations');
    }
};
