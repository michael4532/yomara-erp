<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Production audiovisuelle : productions, tournages, tâches de post-production et versions soumises au client. */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('av_productions', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id')->index();
            $t->string('number', 30)->nullable();
            $t->string('title', 200);
            $t->string('kind', 20)->default('reportage');
            $t->string('program', 120)->nullable(); // émission, événement ou campagne (Parlons Élevage, Livestock Show…)
            $t->string('partner_id', 40)->nullable();
            $t->string('client_name', 160)->nullable();
            $t->string('client_email', 160)->nullable();
            $t->text('brief')->nullable();
            $t->string('status', 15)->default('brief'); // brief, preparation, shooting, post, review, delivered, cancelled
            $t->unsignedTinyInteger('priority')->default(1);
            $t->date('due_date')->nullable();
            $t->foreignId('manager_id')->nullable();
            $t->decimal('budget', 15, 2)->nullable();
            $t->string('duration', 40)->nullable(); // durée cible : 30 s, 3 min, 26 min
            $t->json('deliverables')->nullable(); // [{label, format}] : 16:9 YouTube, 9:16 Reels…
            $t->string('rushes_location', 255)->nullable(); // disque, dossier réseau, lien
            $t->timestamp('delivered_at')->nullable();
            $t->foreignId('created_by')->nullable();
            $t->timestamps();
            $t->softDeletes();
        });
        Schema::create('av_shoots', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id')->index();
            $t->unsignedBigInteger('production_id')->index();
            $t->date('date')->index();
            $t->string('start', 5)->nullable();
            $t->string('end', 5)->nullable();
            $t->string('call_time', 5)->nullable(); // heure de rendez-vous de l'équipe
            $t->string('location', 200)->nullable();
            $t->json('crew')->nullable(); // [{user_id, name, role}]
            $t->json('equipment')->nullable(); // [{item_id, name}]
            $t->text('shot_list')->nullable(); // liste des plans / conducteur
            $t->string('contact', 160)->nullable(); // contact sur place
            $t->string('status', 12)->default('planned'); // planned, done, cancelled
            $t->string('rushes', 255)->nullable(); // où sont les rushes, volume
            $t->text('notes')->nullable();
            $t->timestamps();
        });
        Schema::create('av_tasks', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id')->index();
            $t->unsignedBigInteger('production_id')->index();
            $t->string('step', 20); // derush, edit, grade, sound, motion2d, motion3d, subtitles, export, other
            $t->string('title', 160)->nullable();
            $t->foreignId('assignee_id')->nullable()->index();
            $t->string('status', 10)->default('todo'); // todo, doing, review, done
            $t->date('due_date')->nullable();
            $t->decimal('hours', 6, 2)->nullable();
            $t->text('notes')->nullable();
            $t->unsignedSmallInteger('sort')->default(0);
            $t->timestamp('done_at')->nullable();
            $t->timestamps();
        });
        Schema::create('av_versions', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id')->index();
            $t->unsignedBigInteger('production_id')->index();
            $t->unsignedSmallInteger('number')->default(1);
            $t->string('label', 160)->nullable();
            $t->string('url', 500); // lien de visionnage (Drive, YouTube non répertorié, Vimeo, WeTransfer…)
            $t->text('message')->nullable();
            $t->string('token', 64)->unique();
            $t->string('status', 10)->default('draft'); // draft, sent, approved, changes
            $t->string('sent_to', 160)->nullable();
            $t->timestamp('sent_at')->nullable();
            $t->string('decided_by', 120)->nullable();
            $t->timestamp('decided_at')->nullable();
            $t->text('client_comment')->nullable();
            $t->foreignId('created_by')->nullable();
            $t->timestamps();
        });
        if (Schema::hasTable('plans')) {
            foreach (DB::table('plans')->whereIn('code', ['entreprise', 'sur_mesure'])->get() as $p) {
                $m = (array) json_decode((string) $p->modules, true);
                if (! in_array('audiovisuel', $m, true)) {
                    $m[] = 'audiovisuel';
                    DB::table('plans')->where('id', $p->id)->update(['modules' => json_encode(array_values($m))]);
                }
            }
        }
    }

    public function down(): void
    {
        foreach (['av_versions', 'av_tasks', 'av_shoots', 'av_productions'] as $t) {
            Schema::dropIfExists($t);
        }
    }
};
