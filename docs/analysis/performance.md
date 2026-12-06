# Performance hot spots (analysis, 2026-12-06)

Scope: daemon, queue, dashboard HTTP + SSE, storage, listeners. Ranked by impact x likelihood.
"Confirmed" means the code path was read end to end. "Suspected" means the cost depends on
deployment shape or was not traced all the way.

**Not covered (budget ran out):** the task runner (TaskRunner.lean), git and process handling
(Repo.lean, Exec/*, Sandbox.lean), Kleis/GitHub token minting, Interactive/Store event
storage, Server.lean (MCP), StreamFormat, and OIDC/session maps. Audit these separately.

Past fixes, so these aren't reported again: the libpq result leak (#193, #196: the dashboard reached
~37 GiB in 32 h because SSE re-ran queries every 2 s). Usage polling under `claimMutex` and the
history rewrite on every poll (#194). The MCP listener reference cycle (#229). The overview no
longer reads the whole queue (#196 era). Pattern: **anything an SSE stream does is multiplied by
open tabs x 0.5 Hz, forever.** Most of the findings below are that pattern again.

## Ranked findings

### 1. `tasks/<id>` SSE re-reads and re-splits the whole task log every 2 s (confirmed)
- `Orchestra/Dashboard.lean:1225-1256` (`loadTaskLog`) is called from `taskDetailApi` (`:1258`),
  which `renderApi` (`:1603-1610`) serves to `sseLoop` (`:2597`, re-run every `sseIntervalMs` = 2000 ms, `:2578`).
- Every tick it runs `IO.FS.readFile` on `<id>.log` and every `<id>.retryN.log`, then `splitOn "\n"`,
  `filter trimAscii`, `List.flatten`, `length` and `drop`, and `Json.parse` on up to `logLimit` lines
  (default 500, max 10000). It then `Json.compress`es the whole payload, which also carries the prompt,
  only to compare it with the last payload as a string.
- Impact: O(log size) per tick per open tab. A 20 MB agent log (large tool results are common)
  costs roughly 40-100 ms of CPU and about 60 MB of allocation every 2 s, for as long as a task page
  is open, even after the task has finished.
- Fix: cache by `(path, size, mtime)` and return the cached tail when nothing changed. Read the
  tail by seeking from the end instead of reading the whole file. Stop the stream, or slow it to
  ~30 s, once the task status is terminal.

### 2. Overview SSE opens about 25-30 PostgreSQL connections per tick (confirmed)
- `Store.run` opens a fresh connection per call and sends 3 `SET` round trips
  (`Orchestra/Store/Connection.lean:120-133`, `:191-194`).
- Per tick, `overviewApi` (`Dashboard.lean:843-869`) does:
  - `countByStatus`: 1 connection, 6 COUNTs.
  - `activeEntries`: 1.
  - `loadAllConcertRuns`: 1, reading every concert run ever only to count the running ones (`:850`, `:852`).
  - `TaskStore.recent`: 1.
  - `TaskStore.count`: 1 (a full count each tick).
  - `authCounts` (`:711-724`): **one `Usage.loadState` (one connection) per configured auth
    source**. That is ~23 Claude sources on fuxi, per commit 6395513.
  - It also re-parses `config.json` and `secrets.json` twice per tick (`loadAppConfig` in
    `authCounts` and in `taxisUrl`, `:838-841`), and re-reads every listener file (`:849`).
- Impact: about 30 TCP+auth handshakes (SCRAM is CPU-heavy on both sides) plus ~100 round trips
  every 2 s per open overview tab, i.e. ~15 conn/s per tab. `/auth` (`authApi`, `:680`) and `/usage` (`:819`) have the same
  per-source shape.
- Fixes, in rising order of effort:
  - (a) Load all `usage_source` rows in one query.
  - (b) Run the whole overview inside a single `Store.run`.
  - (c) Count running concerts in SQL.
  - (d) Cache the parsed config by mtime.
  - (e) Longer term: a small connection pool or pgbouncer, which the Connection.lean doc already anticipates.

### 3. Daemon startup runs N+1 over every queue entry ever (confirmed)
- `Queue.reconcileStaleTaskRecords` (`Orchestra/Queue.lean:1634-1642`, called at
  `Daemon.lean:507`) loads all entries, then calls `markTaskUnfinished` (`:1163`, which does
  `TaskStore.loadTask` on its own connection) for **every non-running entry with a task id**.
- `cancelStaleConcertEntries` (`:1646`) and `resumeInterrupted` (`:1576`) also each run
  `loadAllEntries`, which is `SELECT *` including the prompts.
- Impact: 3,451+ entries means ~3.4k connections at roughly 3-10 ms each. That is 10-35 s of extra
  startup, growing linearly forever.
- Fix: one statement, `UPDATE task SET status='unfinished' WHERE status='running' AND id IN
  (SELECT task_id FROM queue_entry WHERE status <> 'running')`. Share one filtered
  `loadAllEntries` between the three sweeps.

### 4. API client queue listing loads the whole queue (confirmed)
- `Queue.clientEntriesPage` (`Queue.lean:643-646`) runs `loadAllEntries` (`SELECT *` with prompts,
  over every entry ever) and filters in memory. It is used by `clientQueueApi` (`Dashboard.lean:878`) for
  every `GET /api/v1/queue` and every `/sse/v1/queue` tick made by an API client (new in #230/#235).
- Impact: O(all entries) per request. At 10k entries with ~4 KB prompts that is ~40 MB transferred and decoded per
  request, or per 2 s on a client SSE stream.
- Fix: filter in SQL with `api_client = $1 OR spawned_by LIKE 'resident-<r>@%'`, plus a LIMIT/OFFSET
  and a COUNT. The unique `(api_client, external_id)` index already serves the `api_client` arm.
  The LIKE prefix needs a `text_pattern_ops` index on `spawned_by` in PostgreSQL, or else store a
  `resident` column.

### 5. Project endpoints: N+1 `curl` spawns, each downloading the whole tracker (confirmed; low usage)
- `projectsApi` (`Dashboard.lean:1189-1191`) calls `loadIssues` per project. `loadIssues`
  (`Project/Basic.lean:703`) runs `Taxis.listIssues` with no filter, i.e. **every issue in the
  tracker**, and each call is a `curl` process (`.lake/packages/Taxis/Taxis/Http/Client.lean:32`).
- `projectDetailApi` (`:1193-1208`) calls `loadIssues` twice, the second time via `loadClaims`
  (`Project/Claim.lean:96-102`). It then makes one `getIssueDetail` curl per issue. On top of that
  it runs `claims.find?` inside `issues.map`, which is quadratic.
- Both are SSE-able. The web UI currently has no projects page, so likelihood is low. The
  listener `projectDispatcher` (`Listener.lean:1744-1755`) pays the same `loadIssues` plus
  per-issue detail calls (`withAttachedPRs`) on every tick.
- Fix: load the issue list once and group by root ancestor. Turn claims into a HashMap. Ask taxis for
  a descendants filter or a bulk-detail endpoint. Refuse SSE for `projects*`.

### 6. Listener `processedIds` grows without bound and is scanned linearly (confirmed)
- `Listener.nextProcessedIds` (`Listener.lean:580-584`) appends forever for the `githubIssues`,
  `githubPrReviews` and `githubComments` sources. Only `githubLabels` prunes (`:2019`).
- Each poll does `state.processedIds.contains` per item (`:1547`, `:1599`, `:1642`, `:1987`), which is
  O(items x ids). The whole array is then re-serialised into `listener_state.processed_ids` on every
  `modifyListenerState` (`Daemon.lean:1209`, `:1438-1450`). The dashboard's listener list
  (`Dashboard.lean:1003-1005`) parses every listener's full array on every SSE tick just to print `.size`.
- Impact: slow. It is bounded by dispatched events, so thousands of ids over years and kilobytes to
  hundreds of KB per row. It never shrinks.
- Fix: use a `HashSet` for the membership test. Cap the array (keep the last N, or prune to ids
  still visible, as `githubLabels` does). Store a count column for the dashboard.

### 7. Listener PR-review and labelled-comment sources fan out one `gh` spawn per PR/issue per tick (confirmed; impact depends on config)
- `githubPrReviews` (`Listener.lean:1566-1624`) runs one `gh api .../reviews` per open PR per tick.
  Labelled `githubComments` (`:1693-1726`) runs **two** per labelled issue. All of them use `--paginate`
  and no conditional requests.
- Impact: with 50 open PRs at a 60 s interval that is ~3,000 requests/h per repo, against the PAT's
  5,000/h limit. Every request is also a `gh` process.
- Fix: use `/repos/{r}/pulls/comments?since=` and `issues/comments?since=` repo-wide (already
  done for the unlabelled path) and filter by number locally. Use ETags (`If-None-Match`), whose
  304 responses do not count against the rate limit.
- Side note (suspected correctness issue): `gh api --paginate` without `--slurp` emits concatenated
  arrays (`[..][..]`) when there is more than one page. `Json.parse` then fails and the tick silently sees nothing.

### 8. Missing index on `queue_entry.continues_from` (confirmed query, minor)
- `Queue.continuationOf` (`Queue.lean:834-845`) filters on `continues_from`. No index covers that
  column (`Store/Migrations/Initial.lean`, index list at the end).
- It is hit per `queue/<id>` request and SSE tick (`Dashboard.lean:892`), so each is a seq scan over the queue.
- Fix: `createIndex "queue_entry" idx_queue_entry_continues_from`.

### 9. `hasActiveEntryForListener` loads every active entry to test one listener name (confirmed, minor)
- `Queue.lean:1073-1074`, called per event for `githubLabelCount` (`Daemon.lean:1224-1227`).
- Fix: an indexed `COUNT ... WHERE listener_name = $1 AND status IN (...) LIMIT 1`. The index exists.

### 10. Blocking IO inside `Async` SSE loops (suspected)
- `sseLoop` and `transcriptLoop` (`Dashboard.lean:2597`, `:2691`) call `renderApi`, which is plain
  blocking `IO` (libpq, file reads, curl), from `Async`. Many open tabs times many streams could
  occupy every worker thread of the async pool and stall unrelated requests.
- Fix: run renders through a dedicated task (`IO.asTask (prio := .dedicated)`). Better, compute each
  stream kind once per tick in a shared cache that all subscribers read. That also turns cost per
  tab into cost per kind.

### 11. Overview payload carries the full prompt of every active entry (confirmed, minor)
- `queueEntryJson` includes `prompt` (`Dashboard.lean:542`). `activeEntries` is `SELECT *`.
- Fix: a summary JSON (truncated prompt) for list views. Select only the needed columns.

## Looks expensive but is fine
- `Usage.planHistoryWrite` `kept.contains` inside a loop (`Usage.lean:~700`) is quadratic, but n ≤ 480 windows.
- `Queue.claimOrder` qsorts only the pending set, and `pendingEntries` filters in SQL.
- `TaskStore.page` and `Queue.entriesPage` use LIMIT/OFFSET with the `(created_at, id)` indexes.
  The extra COUNT per page is cheap at 10^4 rows.
- `findEntry`'s `id = $1 OR task_id = $1` is a BitmapOr over two indexes.
- `sseLoop` only sends when the payload changed. The CPU cost is the render, not the network.
- The transcript stream at 300 ms uses a cursor (`after`), so it is not quadratic.
  The per-tick `loadSession` and `readEvents` cost belongs to the not-yet-audited Interactive/Store.
- `loadAllListenerConfigs` per listener tick: a handful of small files at minute intervals.
- Listener rate-limit stamps are pruned (`pruneDispatches`).

## Proposed independent PRs
1. **Task-log tail cache** (`Dashboard.lean` `loadTaskLog`/`taskDetailApi`): cache by mtime and
   size, read the tail by seeking, stop or slow the stream for terminal tasks. Risk: low.
   Gain: removes the largest steady CPU and allocation cost of an open task tab.
2. **One connection per overview/auth/usage render** (`Dashboard.lean`, `Usage.lean`): batch
   `loadState` into one query, wrap each render in a single `Store.run`, count running concerts in
   SQL, cache `loadAppConfig` by mtime. Risk: low-medium (needs a `Usage.loadStates`).
   Gain: ~30 → 1-2 connections per tick per tab.
3. **Startup reconcile as one UPDATE** (`Queue.lean:1634`, `Daemon.lean:500-507`). Risk: low.
   Gain: 10-35 s off daemon startup at today's size, and it stops growing.
4. **SQL-side API client queue page** (`Queue.clientEntriesPage`, plus a migration for a
   `spawned_by` pattern index or a `resident` column). Risk: medium (resident prefix semantics).
   Gain: O(page) instead of O(all entries) per client request.
5. **Bound `processedIds`** (`Listener.lean`, `Daemon.lean`, `Dashboard.lean`): HashSet lookup,
   cap or prune, count column. Risk: low-medium (a too-small cap re-dispatches old events).
   Gain: flat listener state size.
6. **Listener GitHub fan-out** (`Listener.lean` `githubPrReviews`/`githubComments`): repo-wide
   `since=` endpoints, ETags, `--slurp`. Risk: medium (behaviour change). Gain: up to ~50x fewer
   GitHub requests on busy repos, and it fixes multi-page parsing.
7. **Index `queue_entry.continues_from`**, plus an indexed `hasActiveEntryForListener` (new
   migration, `Queue.lean`). Risk: very low. Gain: small, removes seq scans.
8. **Projects endpoints** (`Dashboard.lean`, `Project/Claim.lean`): one `listIssues` per request,
   HashMap claims, no SSE. Risk: low. Gain: large if anyone uses it.
9. **Shared per-kind SSE render cache** run off the async pool (`Dashboard.lean`).
   Risk: medium. Gain: cost per kind instead of per tab, and no async pool starvation.

---

## Addendum: sub-audit results (task runner / git / interactive / MCP / streams)

These came from the two sub-audits, which returned after the sections above were written. Their line numbers were checked against the tree when written. Items already covered above (`reconcileStaleTaskRecords`, `processedIds`, the `continues_from` index) are not repeated.

### Missing from the ranking above, ranked

1. **The claim loop opens about one PostgreSQL connection per pending entry per auth source, every second, while it holds `claimMutex`.** Confirmed.
   - **Code path:** `Daemon.lean:1543-1553` (`workerLoop`) → `claimNextEntry`, `Daemon.lean:798-813` → `Queue.claimDecision`, `Queue.lean:1029-1071` → `resolveEntryAuth`, `Daemon.lean:766-797` → `Usage.resolveLabel`/`selectSource`, `Usage.lean:1224,1674` → `loadState` once per label, each a fresh `Store.run`. Every `Store.run` is a new connection plus 3 `SET`s (`Store/Connection.lean:111-114,177`).
   - **Impact:** with 9 pending entries and 23 sources, one claim attempt is about 210 connections, roughly 0.6–2 s, all under the mutex. Up to 9 idle workers retry every second.
   - **Knock-on:** `releaseEntry` (`:872`), `withdrawPending` (`:615`), the reaper (`:589`) and interactive slot reservation (`:630,:638`) all stall behind it.
   - **Fix:** in one `Store.run` per claim attempt, batch-load every `usage_source` row into the `ClaimContext`. Back off for 5–10 s, or wait for an enqueue/release event, when every entry is in `wait`. Let only one idle worker poll.
   - **Rank:** this is probably the #1 daemon hot spot.
2. **Each interactive transcript event costs 2 new DB connections, made while the session lock is held.** Confirmed.
   - **Where:** `Interactive.lean:268-279`. `append` calls `appendEvent` (`Interactive/Store.lean:493-501`) and then `saveSession`, which rewrites the whole row including `system_prompt` (`Store.lean:408-410`).
   - **Fix:** a single `Store.run` that inserts the event and updates only `last_event_seq` and `last_activity_at`.
3. **The transcript SSE opens 2–3 connections every 300 ms per open chat tab.** Confirmed.
   - **Where:** `Dashboard.lean:1359-1368` (`interactiveEventsApi`), called from `transcriptLoop` at `Dashboard.lean:2691-2733`.
   - **Fix:** check that the session exists once, then fetch events and status in one `Store.run`.
4. **The residents SSE costs about 6 connections, a config re-parse and an identity read per resident every 2 s.** Confirmed.
   - **Where:** `Dashboard.lean:1395-1441`.
   - **Also:** `Resident/Inbox.lean:98-105` (`ready`) loads every unconfirmed inbox row, payloads included, only to count them.
   - **Fix:** parse the config once per tick, batch the queries, and use `COUNT` plus `LIMIT 1`.
5. **The MCP line buffer is quadratic, has no cap, and can crash the server.** Confirmed.
   - **Where:** `Server.lean:1201-1210`. The code does `buf ++ String.fromUTF8! bytes` and then `splitOn "\n"` over the whole buffer on every 64 KiB receive.
   - **Correctness bug:** `fromUTF8!` panics on a multi-byte UTF-8 character split across two receives.
   - **Fix:** keep a `ByteArray`, scan only the newly received bytes for newlines, and cap the buffer size.
6. **A DB connect runs while the global `sessions` mutex is held.**
   - **Where:** `Interactive.lean:1135-1138`.
   - **Fix:** load the session first, then re-check inside the mutex.
7. **The headless agent run keeps all of stderr in memory.**
   - **Where:** `Sandbox.lean:446-454`. `stderrRef.modify (· ++ line)` has no cap.
   - **Fix:** apply the existing `maxStderrChars` cap (`Sandbox.lean:698-700`).
8. **Minting the per-task GitHub token spawns about 6 processes.**
   - **Where:** `TaskRunner.lean:751-765` and `GitHub.createJWT` (`GitHub.lean:178-192`): bash/openssl for the JWT, then 2 curls.
   - **Fix:** cache `owner → installationId` and the JWT (for about 9 minutes).
9. **Each task on a reused slot runs about 11 git spawns.**
   - **Where:** `Repo.lean:358-395`.
   - **Fix:** run `configureClone` once per slot instead of once per task.
   - **Not a concern:** slots are not re-cloned per task; they use `clone --local`.
10. **Interactive events and confirmed inbox rows are never pruned.** Suspected.
    - **Where:** the `interactive_event` and `resident_inbox` tables.
    - **Fix:** a retention job.
11. **The Zulip feed loop re-reads config, state and identity on every long-poll iteration.**
    - **Where:** `Resident/Zulip.lean:~391-407`.
    - **Fix:** re-read on a timer instead.
12. **`authWaitNoted` keeps ids of cancelled waiting entries.**
    - **Where:** `Daemon.lean:765-795`.
    - **Impact:** negligible.

### Cross-cutting fix
Many of the items above multiply one cost: `Store.run` opens a fresh connection per call. A small connection pool in `Store.run`, or pgbouncer, would cut it everywhere. The `Store/Connection.lean` module docs already suggest this.

### Additional proposed PRs
- **Batch auth resolution and claim back-off:** `Daemon.lean`, `Queue.lean`, `Usage.lean`. Medium risk; the largest daemon win.
- **One connection per interactive operation:** event append and transcript tick. `Interactive.lean`, `Interactive/Store.lean`, `Dashboard.lean`. Low risk.
- **Residents SSE batching:** `Dashboard.lean`, `Resident/Inbox.lean`. Low risk.
- **MCP `ByteArray` buffer with a cap:** `Server.lean`. Low risk; also fixes the UTF-8 panic.
- **Cap stderr in the headless run:** `Sandbox.lean`. Low risk.
- **Cache the installation id and JWT:** `GitHub.lean`, `TaskRunner.lean`. Low risk.
