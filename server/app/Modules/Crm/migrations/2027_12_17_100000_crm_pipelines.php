<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Plusieurs pipelines CRM (un par activité : salon, émission, partenariats…), chacun avec ses étapes
 * et son équipe. Les étapes et opportunités existantes passent dans le « Pipeline principal ».
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('crm_pipelines', function (Blueprint $t) {
            $t->uuid('id')->primary();
            $t->foreignId('company_id')->index();
            $t->string('name', 100);
            $t->string('description', 255)->nullable();
            $t->string('color', 9)->nullable();
            $t->unsignedSmallInteger('sequence')->default(0);
            $t->boolean('is_default')->default(false);
            $t->json('member_ids')->nullable(); // équipe : utilisateurs qui y travaillent (vide = tout le monde)
            $t->string('template', 20)->nullable(); // modèle d'étapes à la création
            $t->unsignedInteger('version')->default(0);
            $t->timestamps();
            $t->softDeletes();
        });
        foreach (['crm_stages', 'crm_leads'] as $table) {
            Schema::table($table, fn (Blueprint $t) => $t->uuid('pipeline_id')->nullable()->index());
        }

        $now = now();
        foreach (DB::table('crm_stages')->distinct()->pluck('company_id') as $company) {
            $id = (string) Str::uuid();
            DB::table('crm_pipelines')->insert(['id' => $id, 'company_id' => $company, 'name' => 'Pipeline principal', 'color' => '#1F6FEB',
                'sequence' => 10, 'is_default' => true, 'version' => 1, 'created_at' => $now, 'updated_at' => $now]);
            DB::table('sync_changes')->insert(['company_id' => $company, 'entity' => 'crm_pipelines', 'record_id' => $id, 'op' => 'upsert', 'created_at' => $now]);
            foreach (['crm_stages', 'crm_leads'] as $table) {
                DB::table($table)->where('company_id', $company)->update(['pipeline_id' => $id, 'version' => DB::raw('version + 1')]);
                // Les appareils hors ligne reçoivent le rattachement à la prochaine synchronisation
                DB::table($table)->where('company_id', $company)->whereNull('deleted_at')->orderBy('id')->select('id')
                    ->chunk(500, function ($rows) use ($company, $table, $now) {
                        DB::table('sync_changes')->insert($rows->map(fn ($r) => ['company_id' => $company, 'entity' => $table, 'record_id' => $r->id, 'op' => 'upsert', 'created_at' => $now])->all());
                    });
            }
        }
    }

    public function down(): void
    {
        foreach (['crm_stages', 'crm_leads'] as $table) {
            Schema::table($table, fn (Blueprint $t) => $t->dropColumn('pipeline_id'));
        }
        Schema::dropIfExists('crm_pipelines');
    }
};
