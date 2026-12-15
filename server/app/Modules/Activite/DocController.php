<?php

namespace App\Modules\Activite;

use App\Http\Controllers\Controller;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/** Rapports rédigés librement : rédaction, lecture, envoi, validation, modèles. */
class DocController extends Controller
{
    public function __construct(private DocService $svc) {}

    protected function run(callable $fn)
    {
        try {
            return DB::transaction($fn);
        } catch (\DomainException $e) {
            return response()->json(['message' => $e->getMessage()], 422);
        }
    }

    protected function rules(): array
    {
        return ['title' => 'nullable|string|max:200', 'subtitle' => 'nullable|string|max:255', 'period_start' => 'nullable|date', 'period_end' => 'nullable|date',
            'blocks' => 'nullable|array|max:300', 'template_id' => 'nullable'];
    }

    public function index(Request $r)
    {
        $box = in_array($r->query('box'), ['mine', 'received', 'all'], true) ? $r->query('box') : 'mine';

        return ['data' => $this->svc->list(app('tenant'), $r->user(), $box)];
    }

    public function show(Request $r, int $id)
    {
        return $this->run(function () use ($r, $id) {
            $d = $this->svc->find(app('tenant'), $id);
            abort_unless($this->svc->canRead($d, $r->user()), 404);
            $this->svc->markRead($d, $r->user());

            return ['data' => $this->svc->toApi($d, $r->user())];
        });
    }

    public function store(Request $r)
    {
        $d = $r->validate($this->rules());

        return $this->run(fn () => response()->json(['data' => $this->svc->toApi($this->svc->save(app('tenant'), $r->user(), null, $d), $r->user())], 201));
    }

    public function update(Request $r, int $id)
    {
        $d = $r->validate($this->rules());

        return $this->run(fn () => ['data' => $this->svc->toApi($this->svc->save(app('tenant'), $r->user(), $id, $d), $r->user())]);
    }

    public function destroy(Request $r, int $id)
    {
        return $this->run(function () use ($r, $id) {
            $d = $this->svc->find(app('tenant'), $id);
            if ((int) $d->user_id !== $r->user()->id || $d->status !== 'draft') {
                throw new \DomainException('Seul un brouillon peut être supprimé, par son auteur.');
            }
            DB::table('ra_doc_recipients')->where('doc_id', $id)->delete();
            DB::table('ra_docs')->where('id', $id)->delete();

            return ['ok' => true];
        });
    }

    public function duplicate(Request $r, int $id)
    {
        return $this->run(fn () => response()->json(['data' => $this->svc->toApi($this->svc->duplicate(app('tenant'), $r->user(), $id), $r->user())], 201));
    }

    public function send(Request $r, int $id)
    {
        $d = $r->validate(['supervisor_id' => 'nullable|integer', 'user_ids' => 'nullable|array|max:100', 'user_ids.*' => 'integer',
            'emails' => 'nullable|array|max:30', 'emails.*' => 'email|max:190', 'format' => 'nullable|in:pdf,word', 'message' => 'nullable|string|max:2000']);

        return $this->run(function () use ($r, $id, $d) {
            $x = $this->svc->send(app('tenant'), $r->user(), $id, $d);

            return ['data' => $this->svc->toApi($x['doc'], $r->user()), 'sent' => $x['sent'], 'failed' => $x['failed']];
        });
    }

    public function review(Request $r, int $id)
    {
        $d = $r->validate(['decision' => 'required|in:approved,returned', 'comment' => 'nullable|string|max:2000']);

        return $this->run(fn () => ['data' => $this->svc->toApi($this->svc->review(app('tenant'), $r->user(), $id, $d['decision'], $d['comment'] ?? null), $r->user())]);
    }

    public function file(Request $r, int $id, string $format)
    {
        $d = $this->svc->find(app('tenant'), $id);
        abort_unless($this->svc->canRead($d, $r->user()), 404);
        $name = Str::slug(Str::limit($d->title.($d->subtitle ? ' '.$d->subtitle : ''), 80, '')) ?: 'rapport';

        return $format === 'word'
            ? response($this->svc->word(app('tenant'), $d), 200, ['Content-Type' => 'application/msword', 'Content-Disposition' => 'attachment; filename="'.$name.'.doc"'])
            : response($this->svc->pdf(app('tenant'), $d), 200, ['Content-Type' => 'application/pdf', 'Content-Disposition' => 'inline; filename="'.$name.'.pdf"']);
    }

    /** Image insérée dans un rapport. */
    public function media(Request $r)
    {
        $r->validate(['file' => 'required|file|max:5120']);

        return $this->run(fn () => ['url' => url('mailbox/media/'.\App\Modules\Mailbox\Media::store($r->file('file')))]);
    }

    public function templates(Request $r)
    {
        return ['data' => $this->svc->templates(app('tenant'), $r->user())];
    }

    public function storeTemplate(Request $r)
    {
        $d = $r->validate(['name' => 'required|string|max:160', 'title' => 'nullable|string|max:200', 'subtitle' => 'nullable|string|max:255', 'blocks' => 'nullable|array|max:300', 'shared' => 'nullable|boolean']);

        return $this->run(function () use ($r, $d) {
            $this->svc->saveTemplate(app('tenant'), $r->user(), null, $d);

            return response()->json(['data' => $this->svc->templates(app('tenant'), $r->user())], 201);
        });
    }

    public function updateTemplate(Request $r, int $id)
    {
        $d = $r->validate(['name' => 'required|string|max:160', 'title' => 'nullable|string|max:200', 'subtitle' => 'nullable|string|max:255', 'blocks' => 'nullable|array|max:300', 'shared' => 'nullable|boolean']);

        return $this->run(function () use ($r, $id, $d) {
            $this->svc->saveTemplate(app('tenant'), $r->user(), $id, $d);

            return ['data' => $this->svc->templates(app('tenant'), $r->user())];
        });
    }

    public function destroyTemplate(Request $r, int $id)
    {
        return $this->run(function () use ($r, $id) {
            $this->svc->deleteTemplate(app('tenant'), $r->user(), $id);

            return ['data' => $this->svc->templates(app('tenant'), $r->user())];
        });
    }
}
