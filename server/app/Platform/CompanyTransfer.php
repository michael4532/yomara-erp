<?php

namespace App\Platform;

use App\Models\Company;
use Illuminate\Encryption\Encrypter;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

/**
 * Déménagement d'une société de la plateforme Yomara vers le serveur du client (installation unique).
 *
 * Export (plateforme) : toutes les lignes de la société (tables avec company_id, et tables liées par leur parent),
 * les fichiers qu'elles citent, dans un paquet .zip. Les secrets chiffrés avec la clé de la plateforme
 * (mots de passe de boîtes mail, clés d'API…) sont rechiffrés avec un code de transfert à usage unique.
 *
 * Import (serveur du client) : la société créée à l'installation est remplacée par celle du paquet,
 * avec ses identifiants d'origine ; les employés gardent leurs comptes et leurs mots de passe.
 */
class CompanyTransfer
{
    public const FORMAT = 1;

    public const TTL_HOURS = 24;

    /** Tables propres à la plateforme (facturation Yomara, journaux, appareils, files d'attente…) : jamais transférées. */
    protected const SKIP = [
        'companies', 'migrations', 'cache', 'cache_locks', 'jobs', 'job_batches', 'failed_jobs', 'sessions', 'password_reset_tokens',
        'personal_access_tokens', 'two_factor_pending', 'modules', 'plans', 'licenses', 'license_events', 'module_orders', 'module_usage',
        'promo_codes', 'promo_redemptions', 'referral_rewards', 'landing_requests', 'site_visits', 'live_chats', 'live_chat_messages',
        'storage_backends', 'support_conversations', 'support_messages', 'sync_changes', 'sync_mutations', 'push_tokens',
        'mb_oauth_states', 'so_oauth_states', 'vis_provider_health', 'vis_credits', 'vis_usage', 'sqlite_sequence',
    ];

    protected const SKIP_PREFIXES = ['platform_', 'upd_', 'xc_'];

    /** Tables sans company_id, rattachées à une table de la société : [colonne, table parente, colonne parente]. */
    protected const CHILDREN = [
        'ag_event_links' => ['event_id', 'ag_events', 'id'],
        'ag_reminders' => ['event_id', 'ag_events', 'id'],
        'branch_user' => ['branch_id', 'branches', 'id'],
        'chat_members' => ['conversation_id', 'chat_conversations', 'id'],
        'mb_folders' => ['account_id', 'mb_accounts', 'id'],
        'mb_link_clicks' => ['token', 'mb_link_tracks', 'token'],
        'mk_list_contact' => ['list_id', 'mk_lists', 'id'],
        'tk_events' => ['ticket_id', 'tk_tickets', 'id'],
        'tk_files' => ['ticket_id', 'tk_tickets', 'id'],
        'trade_document_lines' => ['document_id', 'trade_documents', 'id'],
        'vis_feed' => ['meeting_id', 'vis_meetings', 'id'],
        'vis_polls' => ['meeting_id', 'vis_meetings', 'id'],
        'vis_questions' => ['meeting_id', 'vis_meetings', 'id'],
        'ws_visits' => ['site_id', 'ws_sites', 'id'],
        'compta_group_adjustments' => ['parent_id', 'companies', 'id'],
        'compta_group_members' => ['parent_id', 'companies', 'id'],
        'compta_group_snapshots' => ['parent_id', 'companies', 'id'],
        'compta_group_stakes' => ['group_member_id', 'compta_group_members', 'id'], // après compta_group_members
    ];

    protected const ENC_PREFIX = 'eyJpdiI6'; // base64 de {"iv": : valeur chiffrée par Laravel

    protected const XENC = 'yxenc:';

    public static function dir(): string
    {
        return storage_path('app/transfers');
    }

    public static function tables(): array
    {
        // MySQL : sans base précisée, Laravel liste les tables de toutes les bases visibles (autres sites du même compte)
        $schema = in_array(DB::getDriverName(), ['mysql', 'mariadb'], true) ? DB::getDatabaseName() : null;
        $names = array_values(array_unique(array_map(fn ($t) => is_array($t) ? $t['name'] : (string) $t, Schema::getTables($schema))));
        sort($names);

        return array_values(array_filter($names, function ($t) {
            if (in_array($t, self::SKIP, true)) {
                return false;
            }
            foreach (self::SKIP_PREFIXES as $p) {
                if (str_starts_with($t, $p)) {
                    return false;
                }
            }

            return true;
        }));
    }

    // ------------------------------------------------------------------ export

    /** @return array{token: string, key: string, path: string, size: int, counts: array<string,int>, files: int} */
    public function export(Company $c): array
    {
        @set_time_limit(0);
        @ini_set('memory_limit', '1024M');
        if (! is_dir(self::dir())) {
            mkdir(self::dir(), 0775, true);
        }
        $this->purge();
        $token = Str::random(48);
        $key = base64_encode(random_bytes(32));
        $enc = new Encrypter(base64_decode($key), 'aes-256-cbc');
        $path = self::dir().'/'.$token.'.zip';
        $tmp = self::dir().'/'.$token.'.tmp';
        @mkdir($tmp, 0775, true);

        $counts = [];
        $files = [];
        $ids = ['companies' => [$c->id]]; // identifiants exportés par table (pour les tables liées)
        $all = self::tables();
        $withCompany = [];
        foreach ($all as $t) {
            if (! isset(self::CHILDREN[$t]) && Schema::hasColumn($t, 'company_id')) {
                $withCompany[] = $t;
            }
        }
        $children = array_values(array_filter(array_keys(self::CHILDREN), fn ($t) => in_array($t, $all, true)));

        // La société elle-même
        $company = (array) DB::table('companies')->where('id', $c->id)->first();
        $plan = $company['plan_id'] ? DB::table('plans')->where('id', $company['plan_id'])->value('code') : null;
        $counts['companies'] = $this->dump($tmp, 'companies', [$company], $enc, $files);

        foreach ($withCompany as $t) {
            $counts[$t] = $this->dumpQuery($tmp, $t, DB::table($t)->where('company_id', $c->id), $enc, $files, $ids);
        }
        foreach ($children as $t) {
            [$col, $parent, $pcol] = self::CHILDREN[$t];
            $parentVals = $pcol === 'id' ? ($ids[$parent] ?? []) : DB::table($parent)->whereIn('id', $ids[$parent] ?? [0])->pluck($pcol)->all();
            if (! $parentVals) {
                $counts[$t] = 0;

                continue;
            }
            $n = 0;
            foreach (array_chunk($parentVals, 1000) as $chunk) {
                $n += $this->dumpQuery($tmp, $t, DB::table($t)->whereIn($col, $chunk), $enc, $files, $ids, true);
            }
            $counts[$t] = $n;
        }

        // Fichiers cités par les données (disques « local » et « public »), et documents des stockages externes
        $zip = new \ZipArchive;
        if ($zip->open($path, \ZipArchive::CREATE | \ZipArchive::OVERWRITE) !== true) {
            throw new \RuntimeException('Impossible de créer le paquet de transfert.');
        }
        foreach (glob($tmp.'/*.jsonl') as $f) {
            $zip->addFile($f, 'data/'.basename($f));
        }
        $nFiles = 0;
        foreach (array_keys($files) as $ref) {
            [$disk, $rel] = explode(':', $ref, 2);
            $abs = Storage::disk($disk)->path($rel);
            if (is_file($abs)) {
                $zip->addFile($abs, 'files/'.$disk.'/'.$rel);
                $nFiles++;
            }
        }
        $nFiles += $this->externalDocuments($zip, $c->id, $tmp);
        $zip->addFromString('manifest.json', json_encode([
            'format' => self::FORMAT, 'version' => config('erp.version'), 'exported_at' => now()->toIso8601String(),
            'company_id' => $c->id, 'company_name' => $c->name, 'plan_code' => $plan, 'counts' => $counts, 'files' => $nFiles,
            'check' => hash_hmac('sha256', 'yomara-transfer', base64_decode($key)), // le code de transfert saisi est vérifié avant tout
        ], JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE));
        $zip->close();
        $this->rrmdir($tmp);

        return ['token' => $token, 'key' => $key, 'path' => $path, 'size' => (int) filesize($path), 'counts' => array_filter($counts), 'files' => $nFiles];
    }

    protected function dumpQuery(string $dir, string $t, $q, Encrypter $enc, array &$files, array &$ids, bool $append = false): int
    {
        $hasId = Schema::hasColumn($t, 'id');
        $fh = fopen($dir.'/'.$t.'.jsonl', $append ? 'ab' : 'wb');
        $n = 0;
        foreach (($hasId ? $q->orderBy('id') : $q)->cursor() as $row) {
            $row = (array) $row;
            if ($hasId) {
                $ids[$t][] = $row['id'];
            }
            fwrite($fh, json_encode($this->prepare($row, $enc, $files), JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE)."\n");
            $n++;
        }
        fclose($fh);

        return $n;
    }

    protected function dump(string $dir, string $t, array $rows, Encrypter $enc, array &$files): int
    {
        $fh = fopen($dir.'/'.$t.'.jsonl', 'wb');
        foreach ($rows as $row) {
            fwrite($fh, json_encode($this->prepare($row, $enc, $files), JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE)."\n");
        }
        fclose($fh);

        return count($rows);
    }

    /** Rechiffre les secrets avec le code de transfert et relève les fichiers cités. */
    protected function prepare(array $row, Encrypter $enc, array &$files): array
    {
        foreach ($row as $k => $v) {
            if (is_string($v) && $v !== '') {
                $row[$k] = $this->walk($v, $enc, $files, 0);
            }
        }

        return $row;
    }

    protected function walk(string $v, Encrypter $enc, array &$files, int $depth): string
    {
        if (str_starts_with($v, self::ENC_PREFIX)) {
            try {
                return self::XENC.$enc->encryptString(Crypt::decryptString($v));
            } catch (\Throwable) {
                return $v; // chiffré avec une autre clé : laissé tel quel
            }
        }
        $first = $v[0];
        if (($first === '{' || $first === '[') && $depth < 3 && strlen($v) < 2_000_000) {
            $j = json_decode($v, true);
            if (is_array($j)) {
                $changed = false;
                array_walk_recursive($j, function (&$x) use ($enc, &$files, $depth, &$changed) {
                    if (is_string($x) && $x !== '') {
                        $y = $this->walk($x, $enc, $files, $depth + 1);
                        $changed = $changed || $y !== $x;
                        $x = $y;
                    }
                });

                return $changed ? json_encode($j, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) : $v;
            }
        }
        $this->noteFile($v, $files);

        return $v;
    }

    protected function noteFile(string $v, array &$files): void
    {
        if (strlen($v) > 400 || ! str_contains($v, '/') || str_contains($v, '..') || str_starts_with($v, '/') || str_contains($v, '://')
            || ! preg_match('#^[\w\-./ ()@+,]+\.[A-Za-z0-9]{1,6}$#u', $v)) {
            return;
        }
        foreach (['local', 'public'] as $disk) {
            if (! isset($files[$disk.':'.$v]) && is_file(Storage::disk($disk)->path($v))) {
                $files[$disk.':'.$v] = true;
            }
        }
    }

    /** Documents (GED) déposés sur un stockage externe de la plateforme : copiés dans le paquet comme fichiers locaux. */
    protected function externalDocuments(\ZipArchive $zip, int $companyId, string $tmp): int
    {
        if (! Schema::hasTable('dc_versions') || ! Schema::hasColumn('dc_versions', 'backend_id') || ! Schema::hasTable('storage_backends')) {
            return 0;
        }
        $n = 0;
        $pool = app(\App\Storage\StoragePool::class);
        $local = DB::table('storage_backends')->where('provider', 'local')->pluck('id')->all();
        foreach (DB::table('dc_versions')->where('company_id', $companyId)->whereNotNull('backend_id')->whereNotIn('backend_id', $local ?: [0])->get() as $v) {
            $path = (string) ($v->path ?? '');
            if ($path === '') {
                continue;
            }
            try {
                $f = $tmp.'/ext-'.$v->id;
                file_put_contents($f, $pool->get((int) $v->backend_id, $path));
                $zip->addFile($f, 'files/local/'.$path);
                $n++;
            } catch (\Throwable) {
                // document illisible : signalé par son absence
            }
        }

        return $n;
    }

    /** Paquets de plus de 24 h : supprimés. */
    public function purge(): void
    {
        foreach (glob(self::dir().'/*.zip') ?: [] as $f) {
            if (filemtime($f) < time() - self::TTL_HOURS * 3600) {
                @unlink($f);
            }
        }
    }

    public static function packagePath(string $token): ?string
    {
        if (! preg_match('/^[A-Za-z0-9]{48}$/', $token)) {
            return null;
        }
        $p = self::dir().'/'.$token.'.zip';

        return is_file($p) && filemtime($p) >= time() - self::TTL_HOURS * 3600 ? $p : null;
    }

    // ------------------------------------------------------------------ import

    /** Code de transfert et version du serveur : vérifiés avant toute modification. Renvoie la clé brute. */
    public function verify(array $m, string $key): string
    {
        $raw = base64_decode(trim($key), true);
        if ($raw === false || strlen($raw) !== 32 || ! hash_equals((string) ($m['check'] ?? ''), hash_hmac('sha256', 'yomara-transfer', $raw))) {
            throw new \DomainException('Code de transfert incorrect : copiez celui affiché sur la plateforme au moment de l\'export.');
        }
        if (version_compare((string) config('erp.version'), (string) ($m['version'] ?? '0'), '<')) {
            throw new \DomainException('Mettez d\'abord ce serveur à jour : le paquet vient de la version '.$m['version'].', ce serveur est en '.config('erp.version').'.');
        }

        return $raw;
    }

    /** Lecture du paquet sans rien modifier : société, version, volumes. */
    public function inspect(string $zipPath): array
    {
        $zip = new \ZipArchive;
        if ($zip->open($zipPath) !== true) {
            throw new \DomainException('Paquet de transfert illisible.');
        }
        $m = json_decode((string) $zip->getFromName('manifest.json'), true);
        $zip->close();
        if (! is_array($m) || ($m['format'] ?? 0) !== self::FORMAT) {
            throw new \DomainException('Ce fichier n\'est pas un paquet de transfert Yomara ERP.');
        }

        return $m;
    }

    /**
     * Remplace la ou les sociétés de cette installation par celle du paquet.
     *
     * @return array{company: string, counts: array<string,int>, files: int, super_admin: string}
     */
    public function import(string $zipPath, string $key, int $keepAdminId): array
    {
        abort_unless(config('erp.mode') === 'single', 422, 'L\'import d\'une société se fait sur une installation chez le client (mode installation unique).');
        @set_time_limit(0);
        @ini_set('memory_limit', '1024M');
        $m = $this->inspect($zipPath);
        $raw = $this->verify($m, $key);
        $enc = new Encrypter($raw, 'aes-256-cbc');
        $zip = new \ZipArchive;
        $zip->open($zipPath);

        $admin = (array) DB::table('users')->where('id', $keepAdminId)->first();
        $present = array_flip(self::tables());
        $tables = [];
        for ($i = 0; $i < $zip->numFiles; $i++) {
            $n = $zip->getNameIndex($i);
            if (preg_match('#^data/([a-z0-9_]+)\.jsonl$#', $n, $mm)) {
                $tables[] = $mm[1];
            }
        }
        $counts = [];
        $importedUsers = [];

        Schema::disableForeignKeyConstraints();
        try {
            DB::transaction(function () use ($zip, $tables, $present, $enc, $m, &$counts, &$importedUsers) {
                // On vide la société d'installation : toutes les tables que le paquet remplit (et ses tables liées)
                foreach (array_unique(array_merge(self::tables(), ['companies'])) as $t) {
                    if ($t === 'companies' || isset(self::CHILDREN[$t]) || Schema::hasColumn($t, 'company_id')) {
                        DB::table($t)->delete();
                    }
                }
                $planId = ! empty($m['plan_code']) ? DB::table('plans')->where('code', $m['plan_code'])->value('id') : null;
                $order = array_merge(['companies'], array_values(array_diff($tables, ['companies'])));
                foreach ($order as $t) {
                    if ($t !== 'companies' && ! isset($present[$t])) {
                        continue; // table absente de cette version : ignorée
                    }
                    $cols = array_flip(Schema::getColumnListing($t));
                    $batch = [];
                    $n = 0;
                    $stream = $zip->getStream('data/'.$t.'.jsonl');
                    while ($stream && ($line = fgets($stream)) !== false) {
                        $row = json_decode($line, true);
                        if (! is_array($row)) {
                            continue;
                        }
                        $row = array_intersect_key($row, $cols);
                        foreach ($row as $k => $v) {
                            if (is_string($v) && $v !== '') {
                                $row[$k] = $this->unwalk($v, $enc, 0);
                            }
                        }
                        if ($t === 'companies') {
                            $row['status'] = 'active';
                            $row['plan_id'] = $planId;
                            $row['subscription_ends_at'] = null;
                            $row['trial_ends_at'] = null;
                            foreach (['referred_by', 'referral_credit'] as $x) {
                                if (array_key_exists($x, $row)) {
                                    $row[$x] = $x === 'referral_credit' ? 0 : null;
                                }
                            }
                        }
                        if ($t === 'users') {
                            $row['is_super_admin'] = false;
                            $importedUsers[] = ['id' => $row['id'], 'email' => strtolower((string) $row['email'])];
                        }
                        $batch[] = $row;
                        $n++;
                        if (count($batch) >= 200) {
                            DB::table($t)->insert($batch);
                            $batch = [];
                        }
                    }
                    if ($stream) {
                        fclose($stream);
                    }
                    if ($batch) {
                        DB::table($t)->insert($batch);
                    }
                    $counts[$t] = $n;
                }
                // Documents d'un stockage externe : désormais sur le disque de ce serveur
                if (Schema::hasColumn('dc_versions', 'backend_id')) {
                    $local = Schema::hasTable('storage_backends') ? DB::table('storage_backends')->where('provider', 'local')->value('id') : null;
                    DB::table('dc_versions')->update(['backend_id' => $local]);
                }
            });
        } finally {
            Schema::enableForeignKeyConstraints();
        }

        // Super administrateur de l'installation : le compte de la société qui a la même adresse, sinon celui de l'installation
        $companyId = (int) $m['company_id'];
        $match = collect($importedUsers)->firstWhere('email', strtolower((string) ($admin['email'] ?? '')));
        if ($match) {
            DB::table('users')->where('id', $match['id'])->update(['is_super_admin' => true, 'is_active' => true]);
            $superName = (string) ($admin['email'] ?? '');
        } elseif ($admin) {
            $admin['company_id'] = $companyId;
            $admin['is_super_admin'] = true;
            if (DB::table('users')->where('id', $admin['id'])->exists()) {
                unset($admin['id']);
            }
            $admin = array_intersect_key($admin, array_flip(Schema::getColumnListing('users')));
            DB::table('users')->insert($admin);
            $superName = (string) $admin['email'];
        }
        DB::table('personal_access_tokens')->where('tokenable_type', \App\Models\User::class)
            ->whereNotIn('tokenable_id', DB::table('users')->pluck('id'))->delete();

        // Fichiers
        $nFiles = 0;
        for ($i = 0; $i < $zip->numFiles; $i++) {
            $n = $zip->getNameIndex($i);
            if (! preg_match('#^files/(local|public)/(.+)$#', $n, $mm) || str_contains($mm[2], '..') || str_ends_with($n, '/')) {
                continue;
            }
            $stream = $zip->getStream($n);
            if ($stream) {
                Storage::disk($mm[1])->writeStream($mm[2], $stream);
                if (is_resource($stream)) {
                    fclose($stream);
                }
                $nFiles++;
            }
        }
        $zip->close();
        app(\App\Support\ModuleRegistry::class)->flush();
        self::rebuildSyncLog($companyId);
        rescue(fn () => \Illuminate\Support\Facades\Cache::flush(), null, false);

        return ['company' => (string) ($m['company_name'] ?? ''), 'counts' => array_filter($counts), 'files' => $nFiles, 'super_admin' => $superName ?? ''];
    }

    /**
     * Journal de synchronisation : les appareils (web, PC, téléphones) reçoivent les fiches en le rejouant.
     * Après un import, il est reconstruit : une ligne par fiche existante de chaque entité synchronisée.
     */
    public static function rebuildSyncLog(int $companyId, bool $onlyMissing = false): int
    {
        $n = 0;
        $now = now()->toDateTimeString();
        foreach (app(\App\Support\ModuleRegistry::class)->syncEntities() as $entity => $class) {
            try {
                $m = new $class;
                $table = $m->getTable();
                $key = $m->getKeyName();
                if (! Schema::hasTable($table) || ! Schema::hasColumn($table, 'company_id')) {
                    continue;
                }
                // Requête du modèle (sans le filtre société, sans contexte ici) : garde ses autres filtres (ventes/achats, corbeille)
                $q = $class::query()->withoutGlobalScope('company')->where($table.'.company_id', $companyId)->toBase();
                if ($onlyMissing && DB::table('sync_changes')->where('company_id', $companyId)->where('entity', $entity)->exists()) {
                    continue; // journal déjà présent pour cette entité
                }
                $count = (clone $q)->count();
                if ($count === 0) {
                    continue;
                }
                $g = DB::getQueryGrammar();
                DB::table('sync_changes')->insertUsing(['company_id', 'entity', 'record_id', 'op', 'created_at'],
                    (clone $q)->selectRaw($g->wrap($table.'.company_id').', ?, '.$g->wrap($table.'.'.$key).", 'upsert', ?", [$entity, $now]));
                $n += $count;
            } catch (\Throwable $e) {
                report($e);
            }
        }

        return $n;
    }

    protected function unwalk(string $v, Encrypter $enc, int $depth): string
    {
        if (str_starts_with($v, self::XENC)) {
            try {
                return Crypt::encryptString($enc->decryptString(substr($v, strlen(self::XENC))));
            } catch (\Throwable) {
                return '';
            }
        }
        $first = $v[0];
        if (($first === '{' || $first === '[') && $depth < 3 && str_contains($v, self::XENC)) {
            $j = json_decode($v, true);
            if (is_array($j)) {
                array_walk_recursive($j, function (&$x) use ($enc, $depth) {
                    if (is_string($x) && $x !== '') {
                        $x = $this->unwalk($x, $enc, $depth + 1);
                    }
                });

                return json_encode($j, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
            }
        }

        return $v;
    }

    protected function rrmdir(string $d): void
    {
        foreach (glob($d.'/*') ?: [] as $f) {
            is_dir($f) ? $this->rrmdir($f) : @unlink($f);
        }
        @rmdir($d);
    }
}
