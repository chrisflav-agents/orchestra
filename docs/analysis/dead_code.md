# Dead code analysis — 2026-12-06 (branch `analysis/cleanup-2026-12-06`, base `2c84c45`)

Static analysis only (no `lake`). Scripts live in `/tmp/scripts` (not in the repo):
`decls.py` (declaration extraction with namespace/section tracking, `private` detection),
`refs.py` (reference counting on comment-stripped sources, excluding the declaration line and
`@[test]` decls; plus private-decl same-file check), `imports.py` (module reachability from the
five roots), `cli.py`/`rev.py` (Cli flags declared vs. read), `fields.py` (structure fields).
Every CERTAIN item below was re-checked with `grep -rnw <bare-name>` over the whole repository
including `web/`, `docs/`, `examples/`, `docker/`, `ffi/`.

Method limitation: references are counted by the *last name component*. A dead declaration whose
short name collides with another live one (`run`, `parse`, `toJson`, …) is not detected, so
recall is incomplete; precision of the CERTAIN list is what was optimised.

## Summary

| # | Finding | Class | Location | Est. lines |
|---|---------|-------|----------|-----------:|
| 1 | Module `Orchestra.Basic` (`def hello := "world"`) never imported, not even built | CERTAIN | Orchestra/Basic.lean:1 | 1 (file) |
| 2 | `private def stripExt` unused | CERTAIN | Main.lean:51-54 | 5 |
| 3 | `private def renderTargetStr` unused | CERTAIN | Orchestra/Project/Cli.lean:339-340 | 3 |
| 4 | `StreamingSession.stderrSoFar` unused | CERTAIN | Orchestra/Sandbox.lean:553-557 | 6 |
| 5 | `StreamFormat.formatEvent` unused | CERTAIN | Orchestra/StreamFormat.lean:365-368 | 5 |
| 6 | `Utils.Http.getBearer` unused (`getBearerFull` is used) | CERTAIN | Orchestra/Utils/Http.lean:184-188 | 6 |
| 7 | `Project.rootIssues` unused | CERTAIN | Orchestra/Project/Basic.lean:1244-1247 | 5 |
| 8 | `RunSpec.orchestraGrants` unused | CERTAIN | Orchestra/Exec/Spec.lean:321-324 | 5 |
| 9 | `Concert.evalWithConfig` unused | CERTAIN | Orchestra/Concert/Evaluation.lean:109-111 | 4 |
| 10 | `Concert.whileM` unused | CERTAIN | Orchestra/Concert/Basic.lean:43-45 | 4 |
| 11 | `ApiClient.setClientsDirOverride` never called (not even by tests) | CERTAIN | Orchestra/ApiClient.lean:191-192 | 3 |
| 12 | Concert `while` op + Concert JSON (de)serialisation: no producer / no caller | LIKELY | Concert/Basic.lean:17; Evaluation.lean:16-22,34-36,40-47,104-106; Concert/Json.lean:70-143 | ~95 |
| 13 | `scripts/seed-dashboard-data.py` writes the pre-database JSON layout | LIKELY | scripts/seed-dashboard-data.py | 261 |
| 14 | `MigrateSqlite.lean` + `orchestra-migrate-sqlite` exe (SQLite era lasted 2 days) | LIKELY | MigrateSqlite.lean; lakefile.lean:105-113; docker/Dockerfile:59-64,126-129 | ~130 |
| 15 | Stale docs: storage described as SQLite | CERTAIN (stale) | docs/storage.md:3,49-57; README.md:300; docker/README.md:213 | doc edits |
| 16 | Library code used only by tests (17 decls) | test-only | see §3 | ~90 |
| 17 | Legacy shims (JSON import, `~/.agent` fallback, `orchestra migrate`, `mode` field) | UNSURE | see §5 | ~600 |
| 18 | Duplicated backend dispatch in Main | cleanup (not dead) | Main.lean:2164-2168 vs Orchestra/TaskRunner.lean:349-354 | 5 |

Totals (removable code lines, excluding docs): **CERTAIN ≈ 47** lines;
**CERTAIN + LIKELY ≈ 47 + 95 + 261 + 130 ≈ 533** lines.

No findings in: FFI (all 10 C exports bound and used), CLI flags (every declared flag is read),
agent backends (all four reachable), module graph (only #1).

---

## 1. Unused declarations (CERTAIN)

Script result: 3,450 top-level declarations; 34 with no non-test reference after comment
stripping; of those, 11 have zero references anywhere (incl. tests, docs, web/).

| Decl | file:line | Evidence |
|------|-----------|----------|
| `hello` | Orchestra/Basic.lean:1 | Module is imported by nothing (`grep -rn "Orchestra.Basic"` → 0 hits; not in Orchestra.lean). Bare `hello` hits are only string literals in tests. Lake template leftover. |
| `stripExt` (private) | Main.lean:51 | `grep -rnw stripExt` → only the definition. Private, so same-file is the only possible user. |
| `renderTargetStr` (private) | Orchestra/Project/Cli.lean:339 | Only the definition. |
| `stderrSoFar` | Orchestra/Sandbox.lean:557 | Only the definition (the field `stderrRef` is used elsewhere). |
| `formatEvent` | Orchestra/StreamFormat.lean:367 | Only the definition; callers use `parseEvent`/`format` directly. |
| `getBearer` | Orchestra/Utils/Http.lean:185 | Only the definition; `getBearerFull`/`postBearerFull` are used. |
| `rootIssues` | Orchestra/Project/Basic.lean:1245 | Only the definition (`childrenOf` beside it is used). |
| `orchestraGrants` | Orchestra/Exec/Spec.lean:323 | Only the definition; no `.orchestraGrants` dot-call anywhere. |
| `evalWithConfig` | Orchestra/Concert/Evaluation.lean:109 | Only the definition; Main.lean:102 calls `Concert.eval`, Daemon.lean:136,1414 `evalQueued`. |
| `whileM` | Orchestra/Concert/Basic.lean:44 | Only the definition; added in 8635b3d (#40) and never used. Workflows (Workflow.lean:263-435) loop inside `WorkflowM`, not via `whileM`. |
| `setClientsDirOverride` | Orchestra/ApiClient.lean:191 | Only the definition; tests never redirect the clients dir. The ref `clientsDirOverride` (ApiClient.lean:189) is then only ever read; it could be dropped with it (LIKELY, +4 lines in `clientsDir`). |

## 2. Concert `while` and Concert JSON (LIKELY, ~95 lines)

* `ConcertOp.while` (Concert/Basic.lean:17) is constructed only by `whileM` (dead, #10) and by
  `concertFromJson` (Concert/Json.lean:122-131).
* `instance ToJson (Concert α)` / `FromJson (Concert α)` (Concert/Json.lean:90, 140) with
  `concertToJson`/`concertFromJson` (74, 101): `grep` finds no `toJson`/`fromJson?` applied to a
  `Concert` anywhere in Orchestra/, Main.lean, Orchestrad.lean or tests (concert runs are persisted
  as `ConcertRun` rows, Queue.lean:63-99, not as programs). Instances are resolved implicitly, hence
  LIKELY rather than CERTAIN.
* If both go: `evalWhile` (Evaluation.lean:16-22), `evalQueuedWhile` (40-47) and the `.while`
  arms (34-36, 104-106) become dead.
* Keep `instance ToJson/FromJson (IOTask i o)` (Concert/Json.lean:15-68): only exercised by
  OrchestraTest/ExecutionImageTest.lean:120 (test-only), but it is the documented wire shape of a
  workflow step; UNSURE.

## 3. Library code used only by tests (test-only)

Not dead for the build, but no production caller. Recommend keeping intentional test hooks and
reviewing the rest.

| Decl | file:line | Notes |
|------|-----------|-------|
| `AppConfig.patLabelFor` | Orchestra/Config.lean:1630 | Docstring says "for diagnostics"; only GitHubPatTest. |
| `Manager.residentFailures` | Orchestra/Interactive.lean:1485 | Docstring claims "For `orchestra resident show`" but nothing in Main/Server calls it — either dead or a missing feature. |
| `Usage.parseUtilization` (+ private `legacyLimits`, Usage.lean:201) | Orchestra/Usage.lean:228 | Module doc (Usage.lean:10) says headers are the live path; UsageLimitTest only. |
| `Usage.pruneWindows` | Orchestra/Usage.lean:676 | UsageLimitTest; docs/storage.md:224 mentions it. |
| `Usage.saveHistory` | Orchestra/Usage.lean:734 | UsageLimitTest only. |
| `Server.residentToolNames` | Orchestra/Server.lean:544 | Tests only; production tool list is built separately — risk of drift. |
| `Dashboard.apiKinds` | Orchestra/Dashboard.lean:2827 | DashboardTest only. |
| `TaskStore.loadAllTasks` | Orchestra/TaskStore.lean:300 | Tests only; docs/storage.md:11,213,272 still list it. |
| `TaskStore.tasksInSeries` | Orchestra/TaskStore.lean:369 | QueryTest only; docs/storage.md:258. |
| `Time.sortNewestFirst` | Orchestra/Utils/Time.lean:155 | RebootOrderingTest only; ordering is now SQL (TaskStore.lean:299 comment). LIKELY removable with its test. |
| `Wire.endsTurn` | Orchestra/Interactive/Wire.lean:68 | InteractiveWireTest only. |
| `Project.deleteProject` | Orchestra/Project/Basic.lean:388 | Test teardown only. |
| `Zulip.lastPollOf` | Orchestra/Resident/Zulip.lean:212 | ResidentFeedTest only. |
| `Kubernetes.instanceSelector` | Orchestra/Exec/Kubernetes.lean:314 | KubernetesTest only ("for looking them up by hand"). |
| `Runner.attachArgs` | Orchestra/Exec/Runner.lean:306 | ReattachTest only; production builds the attach argv elsewhere — check for duplication. |
| Test hooks: `Skill.setSkillsDirOverride` (Skill.lean:57), `Identity.setIdentitiesDirOverride` (Identity.lean:328), `Listener.setListenersConfigDirOverride` (Listener.lean:732), `Dirs.setDataBaseOverride` (Dirs.lean:56), `Store.setUrlOverride`/`getUrlOverride` (Store/Connection.lean:69,73), `Project.setProjectsDirOverride` (Project/Basic.lean:1285), `setGlobalRolesDirOverride` (Project/Role.lean:189) | — | Intentional; keep. |

## 4. Modules

`imports.py` from roots Orchestra, Main, Orchestrad, TestDriver, OrchestraTest, MigrateSqlite:
* Unreachable: `Orchestra.Basic` (finding #1) and `docker/lake-verify.lean` — the latter is not a
  package module but a standalone script copied into the agent image (docker/agent.Dockerfile:156,
  docker/lean-cache-warm.sh:274,311). Keep.
* Every `Orchestra.*` module reachable from Main/Orchestrad is also in `Orchestra.lean`, and vice
  versa. Every OrchestraTest module is imported by OrchestraTest.lean.

## 5. Legacy code and compatibility shims

**MigrateSqlite (LIKELY removable; owner decision).** SQLite storage landed 2026-09-13 (dfeb38e,
#188) and was replaced by PostgreSQL two days later, 2026-09-15 (555e192, #189), which also added
MigrateSqlite.lean (only commit touching it). It is only useful to an installation that ran
between those two commits and has not migrated in the ~3 months since. Removal scope:
MigrateSqlite.lean (115), lakefile.lean:105-113, docker/Dockerfile:59-64 (`COPY MigrateSqlite.lean`,
`lake build … orchestra-migrate-sqlite`) and 126-129. The `db` dependency must stay (PostgreSQL), and
`leansqlite` stays in lake-manifest.json:44-49 regardless (pulled in by taxis/db), so no
dependency is dropped. The lakefile comment at lakefile.lean:56-59 would need a touch-up.

**Stale docs (CERTAIN stale).** docs/storage.md:3 ("rows of one SQLite database"), :49-57 (WAL,
`Sqlite.M`), :317-349 (leansqlite rationale); README.md:300 ("one SQLite file"); docker/README.md:213;
docker/docker-compose.yaml:97 comment. The code (Orchestra/Store/Connection.lean) is PostgreSQL.
Also Orchestra/Config.lean:745 / TaskStore.lean:66 docstrings list backends as "claude or vibe"
(pi and opencode exist).

**UNSURE (policy, not mechanically dead):**
* `Orchestra/Store/Import.lean` (398 lines) — one-time JSON-directory → database import, still run
  on every start (Main.lean:2324, Orchestrad.lean:218), plus `legacy*Dir` helpers
  (Queue.lean:415, Interactive/Store.lean:309, Usage.lean:401, TaskStore.lean:173-176,
  Listener.lean:746) and `LegacyImportRow` (Store/Schema.lean:356, still a live table). JSON layout
  ended 2026-09-13.
* `~/.agent` fallback with deprecation warning (Orchestra/Dirs.lean:20-37), `Orchestra/Migrate.lean`
  (94 lines, from 1d60190, 2026-05-10) and the `orchestra migrate` subcommand (Main.lean:1565-1576,
  registered at 2310; documented README.md:305-306, 2096; docs/storage.md:303,312).
  `.agent/.initialized` / `.agent` repo-config fallback: Repo.lean:364, 642; RepoConfig.lean:56.
* Deprecated task `mode` field (Config.lean:159-, 727; TaskRunner.lean:473-495, 987-996;
  Listener.lean:288,393; Queue.lean:169; README.md:684) — still documented as supported.
* `TODO: unify queue entry IDs and task IDs` — Orchestra/TaskRunner.lean:641 (referenced from
  Dashboard.lean:1252).

## 6. CLI subcommands, flags, config

* `cli.py` + `rev.py` over Main.lean, Orchestra/Project/Cli.lean, Orchestrad.lean: every declared
  flag is read, either directly (`p.flag?`/`hasFlag`) or via forwarding helpers
  (`passFlag`/`passNatFlag`/`passSwitch`, Main.lean:631-640; `str`/`opt` helpers, Main.lean:1315,
  1981-1985; OIDC flags through `pick` in Orchestra/Oidc.lean:474-481). No flag is read that is not
  declared (`limit`, `select`, `until` are declared with «guillemets»). No unused subcommand found.
* Structure-field scan (`fields.py`) over Config/Queue/Listener/Identity/ApiClient/Exec/Role/Feed
  found no field that is parsed but never read: every low-count field (e.g.
  `Kubernetes.Config.allowRepoImage`/`extraVolumes`/`extraMounts`, Exec/Kubernetes.lean:208-237) has a
  parse site and a use site in the same file. No dead config option found.

## 7. Agent backends

`agentDefOfBackend` (Orchestra/TaskRunner.lean:349-354) maps `pi`, `vibe`, `opencode`, default
`claude` to Orchestra/Agents/{Pi,Vibe,Opencode,Claude}.lean; all four reachable from config
`backend`. Non-agent backends `merger`/`triage` are handled in TaskRunner. There is no codex
backend. Main.lean:2164-2168 duplicates the same match instead of calling `agentDefOfBackend`
(cleanup, ~5 lines).

## 8. FFI

ffi/UnixSocket.c (7 exports `lean_uds_*`) ↔ Orchestra/Utils/UnixSocket.lean:10-31, and ffi/Signal.c
(3 exports) ↔ Orchestra/Utils/Signals.lean:17-30. Every binding is wrapped and every wrapper is used
(listen/accept/unlink/close: Daemon.lean:689-696,1619-1666, Server.lean:1354; connect/sendLine/recvLine:
Main.lean:357-359, Project/Cli.lean:317-329, Dashboard.lean:1750-1758, Daemon.lean:101,249;
install/count/exitNow: Daemon.lean:461,717,1561,1634). Nothing dead.

## 9. Scripts, docker, container, skills, examples, workflows

* `scripts/seed-dashboard-data.py` (LIKELY stale, 261 lines): its docstring writes "task records under
  `tasks/`, queue entries under `queue/`, concert runs under `concerts/`" — the JSON layout replaced
  by the database in #188/#189. Such files would be imported at most once (legacy_import marker) and
  otherwise ignored. Referenced from nowhere (`grep seed-dashboard` → only itself). Last touched
  36a911c (2026-07-23).
* docker/*: Dockerfile & docker-compose.yaml used by .github/workflows/docker.yml:86;
  agent.Dockerfile + lean-cache-*.sh by docker-agent.yml:20-26; lake-curl.sh, lake-cache-put.sh,
  lake-verify.lean referenced by agent.Dockerfile/lean-cache-warm.sh. All live.
* container/ (configuration.nix, nixos.yaml): not in CI, documented at README.md:2105-2117. UNSURE
  whether still maintained; not dead by reference.
* skills/skills/{orchestra-pull-requests,orchestra-taxis-issues}: live (installed as agent skills).
* examples/: exercised by OrchestraTest/ExamplesTest.lean. No issues found.

---

## Proposed independent PRs

1. **Remove unused declarations** — findings #1-#11. Files: Orchestra/Basic.lean (delete), Main.lean,
   Orchestra/Project/Cli.lean, Orchestra/Sandbox.lean, Orchestra/StreamFormat.lean,
   Orchestra/Utils/Http.lean, Orchestra/Project/Basic.lean, Orchestra/Exec/Spec.lean,
   Orchestra/Concert/{Basic,Evaluation}.lean, Orchestra/ApiClient.lean. ~47 lines. Risk: very low.
2. **Drop Concert `while` and Concert-program JSON** — finding #12. Files: Orchestra/Concert/*.lean.
   ~95 lines. Risk: low (a build confirms; keep the `IOTask` JSON instances).
3. **Retire the SQLite migrator** — finding #14. Files: MigrateSqlite.lean, lakefile.lean,
   docker/Dockerfile. ~130 lines. Risk: low-medium (only if an installation is still on the
   2026-09-13..15 SQLite layout; confirm with operators first).
4. **Fix stale storage docs** — finding #15 and backend docstrings. Files: docs/storage.md,
   README.md, docker/README.md, docker/docker-compose.yaml, Orchestra/Config.lean:745,
   Orchestra/TaskStore.lean:66. Docs only. Risk: none.
5. **Delete or port `scripts/seed-dashboard-data.py`** — finding #13. 261 lines. Risk: low (dev tool).
6. **Test-only API review** — §3: remove `sortNewestFirst` (+its test), decide on
   `residentFailures` (wire into `resident show` or delete), make `residentToolNames`/`attachArgs`
   the single source used by production. ~20-90 lines. Risk: low-medium.
7. **Legacy shim sunset (needs a decision)** — §5 UNSURE items: Store/Import.lean, `~/.agent`
   fallback + `orchestra migrate`, deprecated `mode`. ~600 lines. Risk: medium (breaks old
   installations/configs); do separately, with a release note.
