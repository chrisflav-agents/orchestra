# Static review of the orchestra test suite (OrchestraTest/, 2026-12-06, branch analysis/cleanup-2026-12-06)

Analysis only: nothing in the repo was modified. All locations are `file:line` against HEAD 2c84c45. The measured timings (first section) come from one full run of the suite. The static sections (0–6) come from reading the code; their earlier timing estimates are superseded by the measurements.

## Measured run (2026-12-06)

The build and test numbers were measured in the sandbox on this branch's base commit, upstream 2c84c45. The setup was the Lean 4.31.0 toolchain, the toolchain's clang with Debian bookworm headers, libpq 15 and a local PostgreSQL 15.18. I ran `.lake/build/bin/orchestraTest` once with `ORCHESTRA_TEST_DATABASE_URL` set, as CI does (`.github/workflows/lean_action_ci.yml`). The runner prints one line per test after it finishes and records no time (`OrchestraTest/TestM.lean:246-259`). So I ran the binary under a pseudo-terminal and timestamped every line; a test's duration is the time between its line and the one before it.

- **Build:** a fresh `lake -R build` took about 28 min (787 jobs; most of it is the dependencies, Batteries and Taxis). An incremental `lake build` takes 31 s, and `lake build orchestraTest` 7 s.
- **Suite:** **124.4 s of wall time. 1075 passed, 2 failed, 27 skipped, out of 1104 tests.** Starting the process (loading the config, which is absent here) takes about 2 s before the first test runs.
- **Skipped (27):** 17 need a taxis instance (`ORCHESTRA_TEST_TAXIS_URL/TOKEN`). 7 are Kubernetes live tests (`ORCHESTRA_TEST_K8S_IMAGE`), 2 are kleis live tests (`ORCHESTRA_KLEIS_URL`, `..._ISSUER_TOKEN_FILE`), and 1 is `zulipFeedEndToEnd` (`ORCHESTRA_E2E_KLEIS_URL`).
- **Failed (2), and both are flaky:** `start_releasesItsPortEveryTime` (`OrchestraTest/ServerParseTest.lean:39`) and `start_releasesItsPortWhileShutdownIsHeld` (`:63`). Each failed with "no free port between P and P". Across three reruns of the three port-release tests alone (`ORCHESTRA_TEST_ONLY=start_releasesItsPort`), they passed 3/3, 2/3 and 3/3; in the failing rerun the one that failed was `start_releasesItsPortOnShutdown` (`:25`).
  - The cause: these tests rebind the same port immediately after `stop`. The libuv TCP binding closes the socket asynchronously, so the port is sometimes still bound when the second `start` probes it.
  - Upstream CI is green on 2c84c45, so this is an intermittent failure, not a regression. See §5 and the PRs in §6.
  - The fix: retry the rebind for up to about 1 s before failing, or wait on the close. This keeps the regression the tests guard (a leaked listener stays bound indefinitely) while removing the race.

### Time per module (sum of its tests, sorted descending; modules under 0.5 s are not listed)

| Module | Tests | Seconds |
|---|---:|---:|
| ReattachTest.lean | 26 | 45.18 |
| InteractiveStoreTest.lean | 15 | 11.89 |
| CheckoutTest.lean | 22 | 9.92 |
| StoreTest.lean | 19 | 8.97 |
| ResidentTest.lean | 25 | 8.34 |
| QueryTest.lean | 16 | 8.14 |
| InteractiveSessionTest.lean | 11 | 6.61 |
| UsageLimitTest.lean | 110 | 6.11 |
| StaleTaskTest.lean | 7 | 3.00 |
| ConfigApiTest.lean | 23 | 2.70 |
| ResidentTokenTest.lean | 12 | 2.64 |
| ResidentReviewTest.lean | 13 | 2.11 |
| RestartResumeTest.lean | 12 | 1.53 |
| ApiClientTest.lean | 36 | 1.46 |
| ResidentFeedTest.lean | 19 | 1.23 |
| ExecutionImageTest.lean | 28 | 1.03 |
| TaskResourcesTest.lean | 8 | 0.58 |

All other 38 modules together take under 0.5 s: 727 tests, mostly pure. The numbers sum to 122.4 s of the 124.4 s run.

**Where the time goes:**
1. **ReattachTest takes 45 s, 36% of the suite.** Four tests account for 34 s of it.
2. **PostgreSQL setup** is the floor for about 150 tests. The cheapest test that calls `withTempData` (`OrchestraTest/TestM.lean:115-140`) takes **0.33 s** (QueryTest's fastest is 0.326 s, StoreTest's 0.323 s). That is a `CREATE SCHEMA`, then every migration on a fresh connection, then a `DROP SCHEMA … CASCADE`, and every `Store.run` inside opens its own connection. With about 150 such tests, **about 50 s, 40% of the suite, is schema setup alone**.
3. **CheckoutTest's `git` spawns:** 22 tests in 9.9 s, about 0.45 s each on top of the schema.

### The 40 slowest tests

| Seconds | Test | Defined at | Result |
|---:|---|---|:-:|
| 20.75 | `OrchestraTest.Reattach.aStartThatIsStillGoingIsNotTakenOver` | ReattachTest.lean:429 | ✓ |
| 5.55 | `OrchestraTest.Reattach.theRelayKeepsInitializeAndWholeLinesAcrossAReconnect` | ReattachTest.lean:595 | ✓ |
| 4.48 | `OrchestraTest.Reattach.theRunHelperBehavesTheSameUnderDashAndBusybox` | ReattachTest.lean:552 | ✓ |
| 3.36 | `OrchestraTest.Reattach.theRelayDialsTheServerAgainWhenItComesBack` | ReattachTest.lean:188 | ✓ |
| 2.80 | `theCursorReturnsWhatFollowsItAndSaysHowMuchIsLeft` | InteractiveStoreTest.lean:103 | ✓ |
| 2.66 | `OrchestraTest.Residents.aRestartLeavesAPausedResidentPausedAndPutsAWarmOneToSleep` | ResidentTest.lean:345 | ✓ |
| 2.08 | `OrchestraTest.Reattach.theFollowerPicksADroppedConnectionUpWhereItStopped` | ReattachTest.lean:143 | ✓ |
| 1.78 | `aRestartPutsEverySessionToSleepRatherThanEndingIt` | InteractiveSessionTest.lean:32 | ✓ |
| 1.71 | `OrchestraTest.Reattach.aRunOutlivesWhateverWasFollowingIt` | ReattachTest.lean:76 | ✓ |
| 1.68 | `OrchestraTest.Reattach.killingARunStopsItsWholeProcessGroup` | ReattachTest.lean:125 | ✓ |
| 1.40 | `theImportSkipsATornLastLineAndKeepsTheRest` | InteractiveStoreTest.lean:210 | ✓ |
| 1.30 | `OrchestraTest.Reattach.theRunHelperStartsARunOnceAndReportsHowItEnded` | ReattachTest.lean:51 | ✓ |
| 1.30 | `OrchestraTest.Checkout.aPullRequestsHeadIsCheckedOutDetached` | CheckoutTest.lean:110 | ✓ |
| 1.27 | `usageHistory_comesBackInTheOrderItWasWritten` | UsageLimitTest.lean:1402 | ✓ |
| 1.25 | `OrchestraTest.Residents.aResidentHasOneSessionCreatedAsleepAndUniqueByName` | ResidentTest.lean:243 | ✓ |
| 1.20 | `theCapCountsSessionsThatAreStillStarting` | InteractiveSessionTest.lean:173 | ✓ |
| 1.17 | `OrchestraTest.ResidentTokens.theDeliveryLoopsRuntimeSurvivesARestart` | ResidentTokenTest.lean:203 | ✓ |
| 1.12 | `OrchestraTest.Checkout.aRefPlantedInTheSlotDoesNotVouchForACommit` | CheckoutTest.lean:186 | ✓ |
| 1.07 | `anEventIsHandedBackAsWrittenRatherThanReSerialised` | InteractiveStoreTest.lean:280 | ✓ |
| 1.05 | `OrchestraTest.Reattach.aRequestTheServerNeverAnsweredIsAnsweredByTheRelay` | ReattachTest.lean:461 | ✓ |
| 1.04 | `aSessionRoundTripsThroughTheDatabase` | InteractiveStoreTest.lean:31 | ✓ |
| 1.00 | `OrchestraTest.ApiClient.anExternalIdIsUniquePerClient` | ApiClientTest.lean:356 | ✓ |
| 0.97 | `theImportCarriesASessionAndItsTranscriptOver` | InteractiveStoreTest.lean:188 | ✓ |
| 0.97 | `OrchestraTest.ResidentReview.aPauseForFailuresLiftsAfterHalfAnHourAndOneMoreFailurePausesAgain` | ResidentReviewTest.lean:189 | ✓ |
| 0.93 | `OrchestraTest.ConfigApi.savingListenerStateTwiceLeavesOneRow` | ConfigApiTest.lean:315 | ✓ |
| 0.92 | `OrchestraTest.StoreTest.theImportCarriesTheFilesOver` | StoreTest.lean:372 | ✓ |
| 0.91 | `OrchestraTest.Checkout.aCommitsOwnOrchestraDirectoryIsIgnored` | CheckoutTest.lean:128 | ✓ |
| 0.90 | `OrchestraTest.Residents.spendAddsUpPerResidentAndDay` | ResidentTest.lean:228 | ✓ |
| 0.87 | `OrchestraTest.Reattach.aRunWhoseProcessesWereKilledFromOutsideIsSettled` | ReattachTest.lean:409 | ✓ |
| 0.87 | `OrchestraTest.QueryTest.countByStatusCountsEachStatusSeparately` | QueryTest.lean:89 | ✓ |
| 0.85 | `OrchestraTest.Checkout.aCommitOnABranchNeedsNoFetchRef` | CheckoutTest.lean:141 | ✓ |
| 0.85 | `usageImport_runsOnlyOnce` | UsageLimitTest.lean:1507 | ✓ |
| 0.83 | `OrchestraTest.Checkout.anIsolatedCheckoutHasNothingPastItsCommit` | CheckoutTest.lean:216 | ✓ |
| 0.83 | `usageImport_carriesStateAndHistoryOver` | UsageLimitTest.lean:1490 | ✓ |
| 0.83 | `OrchestraTest.ResidentTokens.aResidentWakesWithoutReadingTheGitHubAppKey` | ResidentTokenTest.lean:257 | ✓ |
| 0.80 | `aRestartTellsTheTranscriptTooAndKeepsTheCursorMonotone` | InteractiveSessionTest.lean:103 | ✓ |
| 0.79 | `OrchestraTest.Residents.nothingReadyIsNothingToDeliverAndAnUnknownResidentIsRefused` | ResidentTest.lean:330 | ✓ |
| 0.77 | `OrchestraTest.Residents.aResidentsTurnsGoThroughItsInbox` | ResidentTest.lean:290 | ✓ |
| 0.76 | `savingASessionTwiceLeavesOneSession` | InteractiveStoreTest.lean:72 | ✓ |
| 0.74 | `OrchestraTest.ResidentFeeds.watchesAreStoredOncePerKeyAndLapse` | ResidentFeedTest.lean:340 | ✓ |

### Why the slowest are slow

| Test | Seconds | Reason |
|---|---:|---|
| `Reattach.aStartThatIsStillGoingIsNotTakenOver` (`OrchestraTest/ReattachTest.lean:429`) | **20.75** | The time is spent inside the code under test, not the test's own sleeps. When the run directory already exists, `cmd_start` in the generated run helper polls `while [ ! -f "$d/pid" ] && [ ! -f "$d/exit" ] && [ $i -lt 50 ]; do nap 0.2` (`Orchestra/Exec/Runner.lean:140`), which is 10 s, before it looks at the `starter` file. The test calls `start` twice on such a directory (`:435`, `:439`), so it waits 10 s twice. Fix: make the wait budget a parameter or environment variable of the helper and set it to about 0.2 s in this test. Or check `alive starter` inside the wait loop, so that a dead starter ends the wait at once. That change would also help production: a retried start after a crash currently waits 10 s. |
| `Reattach.theRelayKeepsInitializeAndWholeLinesAcrossAReconnect` (`:595`) | 5.55 | Fixed `IO.sleep`s of 1000 ms (`:615`) and 2500 ms (`:625`), plus relay reconnect back-off. Fix: wait on a condition (a line received, a socket accepted) with a deadline. |
| `Reattach.theRunHelperBehavesTheSameUnderDashAndBusybox` (`:552`) | 4.48 | Runs the helper scenarios under two shells, using real `sleep` children (`:562`) and fixed sleeps (`:579`, `:585`, `:590`). |
| `Reattach.theRelayDialsTheServerAgainWhenItComesBack` (`:188`) | 3.36 | The relay's redial interval, plus fixed sleeps at `:205`, `:207` and `:226` that wait for the server to go and come back. |
| `InteractiveStore.theCursorReturnsWhatFollowsItAndSaysHowMuchIsLeft` (`OrchestraTest/InteractiveStoreTest.lean:103`) | 2.80 | One `appendEvent` per event, and each opens its own PostgreSQL connection (the pattern in `performance.md`). Fix: insert the fixture rows in one statement. |
| `Residents.aRestartLeavesAPausedResidentPausedAndPutsAWarmOneToSleep` (`OrchestraTest/ResidentTest.lean:345`) | 2.66 | Several schema round trips and a simulated restart. Every store call is a new connection. |
| `Reattach.theFollowerPicksADroppedConnectionUpWhereItStopped` (`:143`), `aRunOutlivesWhateverWasFollowingIt` (`:76`), `killingARunStopsItsWholeProcessGroup` (`:125`), `theRunHelperStartsARunOnceAndReportsHowItEnded` (`:51`) | 1.3–2.1 each | Real detached `sh` and `sleep` processes, which are the behaviour under test, plus 100–500 ms fixed sleeps (`:115`, `:129`, `:153`, `:159`). The process work itself is legitimate; the fixed sleeps could become polling. |
| `aRestartPutsEverySessionToSleepRatherThanEndingIt` (`OrchestraTest/InteractiveSessionTest.lean:32`) and `theCapCountsSessionsThatAreStillStarting` (`:173`) | 1.2–1.8 | PostgreSQL schema setup plus fake agent processes and the session manager's start path. |
| CheckoutTest (for example `aPullRequestsHeadIsCheckedOutDetached`, `OrchestraTest/CheckoutTest.lean:110`) | 0.8–1.3 | 20–30 `git` spawns per fixture (bare repo, commits, clone, fetch) plus a schema. Fix: build the bare-repo fixture once per module and copy it. |

**Removing the two waits in the `start` helper and the fixed sleeps in ReattachTest saves about 30 s. Cloning a migrated template schema instead of migrating for each test saves up to about 40 s more. Together that is about 124 s → about 55 s.**

## 0. Overview and cross-cutting findings

- **Registration.** `@[test]` (OrchestraTest/TestM.lean:185-213) adds an `@[init]` aux decl that appends to `testRegistryRef` (:176). `runTests` (:221-264) runs every registered test **sequentially**, in the import order of `OrchestraTest.lean` (`ORCHESTRA_TEST_ONLY` filters by name substring, :233). Total: **1104 `@[test]` declarations in 55 modules** (UsageLimitTest alone has 110, KubernetesTest 61, SpawnTaskTest 46, ServerParseTest 41).
- **Harness weaknesses**, detailed in section 5:
  - No try/catch around `test.run` (TestM.lean:247), so one throwing test (PostgreSQL down, a busy fixed port, a missing `examples/` dir) aborts the whole run with no summary.
  - A test with 0 assertions passes (:258).
  - `runTests` loads the developer's real `config.json`/`secrets.json` (:223).
  - Global refs are overridden and never restored (`Taxis.configRef` via `ensureTestTaxisConfigured`, :166-171).
- **PostgreSQL.** `withTempData` (TestM.lean:115-140) creates a schema per call, and every call opens fresh connections and runs every migration. Tests that need it are in Store, Query, StaleTask, RestartResume, RebootOrdering, Reattach (partly), TaskResources, Checkout, ConfigApi, ApiClient, ExecutionImage, Identity, Interactive{Store,Session}, Resident{,Feed,Token,Review} and UsageLimit (partly).
- **Explicit sleeps in tests.** ReattachTest.lean:115,129,182 (timer),205,207,226,401,414,419,579,585,590,615 (1000),625 (2500) (about 6.1 s in total) and ResidentFeedTest.lean:477 (500 ms in an env-gated poll loop). Library sleeps that tests can hit: Daemon.lean:737 (200 ms) and Sandbox.lean:591 (100 ms poll).
- **Env-gated "live" tests**, which skip rather than fail:
  - KleisLiveTest: `ORCHESTRA_KLEIS_URL`, `ORCHESTRA_KLEIS_ISSUER_TOKEN_FILE`.
  - KubernetesLiveTest: `ORCHESTRA_TEST_K8S_IMAGE` and others.
  - Taxis-backed tests in Project{Claim,Tools,...}: `ORCHESTRA_TEST_TAXIS_URL` / `_TOKEN`.
  - `ResidentFeedTest.zulipFeedEndToEnd`.
- **Predicted slowest tests:**
  1. ReattachTest: real `sh`/`sleep` processes, fixed sleeps, relay timeouts. About 20-25 s, and up to about 100 s if the relay misbehaves.
  2. CheckoutTest: about 20-30 `git` spawns per fixture × 13 fixtures, plus a fresh schema each time.
  3. KubernetesTest: real loopback TCP servers on fixed ports 39120-39131, and an `ask` helper with no timeout.
  4. Per-test PostgreSQL schema plus migrations in roughly 150 tests.
  5. InteractiveSessionTest: `openssl` spawns.
  6. When enabled: the live suites (pod start timeout 300 s, `curl --max-time 20` × 7, zulip polling up to about 190 s).

The detailed findings per section come next. They were produced per test group (A: Usage/Kubernetes/Kleis/Exec/Checkout; B: queue/daemon/store/dispatch; C: Resident/ApiClient/Server/Dashboard/Oidc/Interactive/Identity; D: Listener/GitHub/Project/Stream/Workflow/harness) and every location was verified by reading the code.


## 1. Inventory, predicted slow tests

### Group A: Usage, Kubernetes (+Live), Kleis (+Spec, +Live), Exec, ExecutionImage, Checkout
_1. Inventory_
Cost that applies to every module: each `withTempData` runs `CREATE SCHEMA`, and the first `Store.run` against the new URL then runs **every migration** (`Orchestra/Store/Connection.lean:172-180`, `ensureSchema`, keyed by URL in `initialized`). So every PG-backed case pays for a full schema bring-up (12+ migrations) and a `DROP SCHEMA CASCADE`.

| Module | @[test] | Covers | PG (withTempData) | Processes spawned | Net | Sleeps | Env-gated |
|---|---|---|---|---|---|---|---|
| UsageLimitTest | 110 | `Usage.*`: parseIso8601/secsToIso8601, parseUnifiedHeaders, parseUtilization, statusError, Utils.Http.splitHeaders, retryAfterSecs, backoff, availabilityOf, mergeBlock/sameScope/blockApplies, chooseFrom/Load.hasHeadroom, Estimate.observe, resolutionFor, AgentAuthConfig JSON, pollingEnabled, AgentDef.stdUsageLimitError, StreamFormat rate_limit_event, recordWindows/pruneWindows/planHistoryWrite, saveState/loadState/saveHistory/loadHistory/recordPoll, Store.Import | 10 cases: :1298, plus `withUsageData` (:1341) at :1364 :1381 :1390 :1405 :1422 :1431 :1450 :1491 :1510 | none | no | none | no |
| KubernetesTest | 61 | `Exec.Kubernetes` Config.fromJson, stagedPaths/nestedUnder/markFiles, podManifest, imageFor/validImageRef, finishScript/finishBudget, task volumes, workspaceClaimManifest/labelValue, quotaExceeded, execArgs, runnerScript, envFileContents, mcpEndpoint/mcpBinding, McpEndpoint.stdioCommand, **Server.start + token handshake over TCP**, parseIPv4?, instanceSelector, parsePodTasks, holderStillWorking | 0 | `/bin/sh` :510 :683 :720 (x2 via `run`) :742; `chmod` :718; 5 real TCP MCP servers :848 :862 :893 :899 :901 | loopback TCP | none | no |
| KubernetesLiveTest | 7 | real cluster session: openSession/runScript/close/provide/start+kill, excludes, memory merge, evicted pod | 0 | `kubectl` throughout (backend) and directly at :259 and :280 | cluster API | none in test (backend: `startup_timeout_seconds` 300, :54) | `ORCHESTRA_TEST_K8S_IMAGE` (+`_NAMESPACE`, `_KUBECTL`) :45-47 |
| KleisLiveTest | 2 | Kleis.prepare/derive/fetchCard/revoke/launchDerived against a real kleisd | 0 | `curl` (`--max-time 20`) :269, run 7 times in the first test; `stat` :308 | real HTTP | none | `ORCHESTRA_KLEIS_URL` + `ORCHESTRA_KLEIS_ISSUER_TOKEN_FILE` :259-260 |
| KleisSpecTest | 26 | Kleis.choose/inherited/resolveTokenRef/prepareFor (no-HTTP branches), source fields on Task/Identity/Role/ActionConfig/workflow YAML, SpawnPolicy.resolve, deriveBody, parseDerived, parseSetup, launchDerived, cardNote, Exec.writeUnderHome, homePathError?, installFiles.grantAccess, fileModeOf? | 0 | `ln` :356 :362 (exit code ignored, :336) | no | none | no |
| KleisTest | 15 | TaskFacts.toFacts, Kleis.launch, bundleGrant + k8s staging, Sandbox.specFor with kleis, Server.toolsList/evalToolCall withholding, systemPrompt, AppConfig kleis block, issuerCredential from file | 0 | none | no | none | no |
| ExecTest | 18 | Landrun.flagOf/argv, PathGrant.resolve, Sandbox.grantsFor/portsFor/envFor, ExecutionConfig JSON, Exec.resolve/factoryOf?, Local backend start/wait, AgentDef.claude.setupMcp, McpEndpoint.validHost?/stdioCommand | 0 | `/bin/sh` via `Local.session.start` :193 | no | none | no |
| ExecutionImageTest | 28 | imageRefError?, execution_image on Task/Role/ActionConfig/workflow/IOTask/queue_task, SpawnPolicy images, QueueEntry JSON/row, retryEntryFor/resumeEntryFor, Queue.saveEntry/loadEntry/carriedForContinuation, Store.migrations order, Kubernetes.imageFor/podManifest/pins | 2: :225 :402 | none | no | none | no |
| CheckoutTest | 22 | Repo.prepareCheckout (+isolate, buildTree), clearOrchestraRefs, RepoConfig.loadRepoConfig configRoot, checkoutRefusal?, Sandbox.grantsFor scratch, parseCheckout?/fetchRefError?, Task/queue_task/ApiClient checkout parsing, entry retry/resume, store column, migrations order | 14: `withFixture` (:69-70) used by :111 :129 :142 :153 :164 :174 :187 :197 :217 :243 :262 :273 :316, plus :432 | `git` ~20 times per fixture (:76-92), plus the git calls inside `Repo.prepareCheckout`; `ln` :248 | no (local bare repo) | none | no |

Library-side sleeps a live run hits: `Exec/Kubernetes.lean:1534` (attempt*3s), `:1573` (5s), `:1633` (1s poll), `:2107` (1s quota poll), `:2232` (10s), `:2359` (10s retry).

### Predicted slow tests
- **CheckoutTest (slowest in group A, offline).** 13 tests each build a fresh fixture: 2 `git init`s, 6 commits (each `add` + `commit` + `rev-parse`, so 3 spawns), 3 pushes, 2 checkouts, a clone, one more commit and a `rev-list` (:76-92). That is about 30 git spawns before `prepareCheckout` runs its own fetches and clones. Each test also pays a schema create plus migrations. Estimate: 400-600 git processes, a few seconds to tens of seconds depending on the disk. `replacementsAndGraftsAddNothingToAnIsolatedCheckout` (:196) and `anIsolatedCheckoutHasNothingPastItsCommit` (:216) do the most git work.
- **UsageLimitTest.** 100 pure tests. The 10 PG cases each pay a full migration run (see the cost note above).
- **KubernetesTest.** Fast. The real cost is 5 `Server.start`s and their socket round-trips. `ask` (:827-839) has no timeout, so a server that neither answers nor hangs up blocks the suite forever.
- **KubernetesLiveTest (when enabled).** Seven pod lifecycles, each a create + wait (up to 300s, :54) + tar copy in/out + delete. Expect minutes.
- **KleisLiveTest (when enabled).** Seven `curl`s through the proxy, each up to 20s (:270), plus derive/revoke HTTP calls.

### Group B: queue, daemon-restart, store and dispatch tests
_1. Inventory_
| Module | @[test] | PG (withTempData) | Spawns | Sleeps / gating | Covers |
|---|---|---|---|---|---|
| ReattachTest | 26 | 3 tests (`aRunStateIsStoredUntilTheTaskEnds` :264, `theStartupSweepLeavesPickedUpEntriesRunning` :374; helper :32) | `/bin/sh` runner script (:47, :82, :108, :160, :166, :402); `chmod` (:157, :399); `kill -9` (:418, :587); `bash` relay via `McpEndpoint.stdioCommand` (:194, :477, :611); `sh -c command -v` probes (:189, :462, :547, :596); `dash`/`busybox` (:559) | 14 `IO.sleep`s, listed below; skips when bash, dash or busybox is missing (:190, :463, :555, :597) | Exec.Runner shell protocol, kubectl follower retry, MCP relay reconnect, port reservation, RunState/Snapshot JSON, `adoptionDecision`, `HandOffState`, `resumeAttempt`, `fallsBackToResume` |
| RestartResumeTest | 12 | 3 (:135, :148, :203) | `date` via `TaskStore.currentIso8601` (:202, and inside `resumeInterrupted`) | none | `resumeEntryFor`, `restartResumeRun`, `chainPrompts`, `sessionOwner`, `retryCandidates`, `resumeInterrupted` end to end, `QueueConfig.resumeAfterRestart`, `Daemon.isLeftoverStatus` |
| RebootOrderingTest | 7 | 1 (:347) | none | none | `Time.sortNewestFirst/OldestFirst`, `pendingCandidates`, `claimOrder`, `loadAllTasks` order |
| StaleTaskTest | 7 | 6 (all except `shouldReapSparesEveryEntryWithAWorker`) | none | none | `reconcileStaleTaskRecords`, `markTaskUnfinished`, `shouldReap` |
| ParallelQueueTest | 29 | 0 (pure) | none | none | `chooseSlot`, `pendingCandidates`, `claimDecision`, `QueueConfig` JSON, `Repo.slotBaseName`, `backendIsParallelSafe`, `uniqueToken` |
| DispatchCandidatesTest | 17 | 0 | none | none | `Project.dispatchCandidates`, `openIssuesByRoot` |
| LabelDispatcherTest | 19 | 0 | none | none | label-dispatcher `SourceConfig` JSON, `repositoryOfArtifactUrl`, `splitCapsByBinding`, `unboundActiveByRole`, `dispatcherTick`, `capToAvailable`, `limitBoundCaps`, `limitUnboundCaps`, `unattendedIssues`, `loweredCaps` |
| SpawnTaskTest | 46 | 0 | none | none | `SpawnPolicy.resolve/validate`, `parseSpawnPolicy?`, `tryParseToolCall "queue_task"`, `validateRole`, `Server.toolsList` gating, `evalToolCall` with an injected `enqueueTask` |
| RepolessTaskTest | 20 | 0 (uses `/tmp/orchestra-workspace-test-*` directly, :208) | none | none | repo-pair parsing, entry and record JSON, `slotKey`, `claimDecision` pooling, `Repo.ensureAdhocWorkspace`, `Listener.buildQueueEntry`, repo-scoped tool refusal |
| TaskResourcesTest | 8 | 1 (:464) | none | none | `resources` through Task, QueueEntry JSON and row, retry, resume, continuation, dashboard JSON, k8s `podManifest` |
| StoreTest | 19 | 18 (all except `theMigrationsBuildTheDeclaredSchema` :339) | none | none | full-record round trips, upsert, ordering, lenient columns, NaN/Inf, migration and schema agreement, legacy import |
| QueryTest | 16 | 16 | none | none | `pendingEntries`, `activeEntries`, `runningEntries`, `countByStatus`, `entryForTask`, `findEntry`, `countSpawnedBy`, `entriesOfConcert`, `entriesPage`, `concertRunsPage`, `TaskStore.count/recent/page/tasksForIssue/tasksInSeries`, `Interactive.sessionsPage` |

Total: 226 tests. About 50 need PostgreSQL. None of them reach the external network; ReattachTest uses loopback TCP only. None are gated by an environment variable; ReattachTest skips when a binary is missing.

### Predicted slow tests

- **ReattachTest is by far the slowest module in this group.** Explicit `IO.sleep` calls:
  - 115: 300 ms
  - 129: 300 ms
  - 205: 300 ms
  - 207: 500 ms
  - 226: 100 ms
  - 401: 500 ms
  - 414: 300 ms
  - 419: 300 ms
  - 579, 585, 590: 300 ms each, run once per shell found (dash, busybox)
  - 615: 1000 ms
  - 625: 2500 ms

  That is 6.1 s, plus 0.9 s for each extra shell. The scripts it runs also sleep:
  - :54 `sleep 1`
  - :81 five times 0.3 s (1.5 s)
  - :159 six times 0.3 s plus the fake kubectl's 0.7 s, plus the follower's `sleep 1` poll (Runner.lean:395)
  - :562 0.5 s per shell
  - `kill <id> 1` waits a 1 s grace before SIGKILL (:133, :580)

  The relay reconnects with backoff 1, 2, 4, 8, 15 s (Exec/Spec.lean:270-271), so :204-210 and :615-617 each add about 1-3 s. Expected total is about 20-25 s.

  Worst case is much longer: `lineWithin` timeouts add up to 10+20+10 s (:200, :210, :214), 20 s (:483) and 30+10 s (:617, :628), so up to about 100 s when the relay misbehaves.

  Per test:
  - `theRelayKeepsInitializeAndWholeLinesAcrossAReconnect` (:595): about 5-7 s
  - `theRunHelperBehavesTheSameUnderDashAndBusybox` (:552): about 2.5 s per shell
  - `theFollowerPicksADroppedConnectionUpWhereItStopped` (:143): about 3 s
- **PostgreSQL tests.** Each `withTempData` runs `CREATE SCHEMA` and `DROP SCHEMA` (TestM.lean:113-136). The first `Store.run` on each schema runs every migration, because the per-URL `initialized` set is in Store/Connection.lean:155 and each schema has a new URL. That is about 50 rounds of migrations in this group; StoreTest (18) and QueryTest (16) dominate.
- **`uniqueToken_isUniqueWithinANanosecond`** (ParallelQueueTest :438): 2000 iterations with a mutex. Cheap.
- **RestartResumeTest :202 and :215.** `currentIso8601` spawns `date` (TaskStore.lean:186) once per resumed entry. Cheap.

### Group C: static review (Resident*, ApiClient, ForkResolve, ConfigApi, Identity, Interactive*, ServerParse, Dashboard, Oidc)
_1. Inventory_
| Module | @[test] | Covers | PG | Processes | Network / sockets | Sleeps / gates |
|---|---|---|---|---|---|---|
| ResidentTest | 25 | `residents` config defaults and strictness, ResidentSpec parsing, budget day/TZ, renderTurn, batch window, backoff, inbox dedup/confirm, spend, resident session lifecycle (pause/resume/reset/close), deliver budget pause, reconcile, listener `deliver_to`, `resident` CLI parse, migration names | 8 tests (:202,:229,:244,:265,:293,:315,:333,:346) | none | none | none |
| ResidentFeedTest | 19 | Zulip feed config, sender globbing, `classify`, catch-up narrows, checkpoint, turn rendering, Zulip API parsing, token renewal/backoff, deriveBody, watch args/until/store, zulip-feed listener, listener state, resident MCP tools | 2 (:341,:413) + e2e (:494) | e2e: kleis+Zulip | e2e: real kleis+Zulip | `zulipFeedEndToEnd` (:481) gated by `ORCHESTRA_E2E_KLEIS_URL`; polls with `IO.sleep 500` (:477) for up to 60 s (:506) + 130 s (:517) |
| ResidentTokenTest | 12 | cycleReason, `token_refresh_margin`, env file quoting, stub sourcing by real `/bin/sh`, putHomeFile backend, `refresh_kleis_token` offer/refusal, runtime persistence, watches across reset, waking without App key, migration name | 5 (:99,:204,:225,:231,:264) | `/bin/sh` x3 (:91), `stat -c %a` (:109, GNU-only) | curl to `127.0.0.1:9` (:263) | none |
| ResidentReviewTest | 13 | turnSucceeded, quoting of item text (prompt-injection), takeEvents ack, feed source key, missingSource/deriveToken refusal, turn timeout config, refresh rate limit, capacity failures, failed-pause lift, listener-state concurrency (12 `IO.asTask`), zulip listener interval, session-token record/revoke | 5 (:134,:200,:234,:255,:266) | curl via kleis calls | `127.0.0.1:9` (:139,:199,:275) | none |
| ApiClientTest | 36 | client file parsing/strictness, request parsing, policy resolve (repos, budget, image, kleis narrow), entry fields, `clientRoute?`/`clientResidentRoute?`/`clientGate`, residentForClient, `isClientEntry`, DaemonRequest parse (resident_watch, resolve_fork, withdraw), external_id uniqueness, continuation/cancelIfStillPending | 2 (:357,:379) | none | none | none |
| ForkResolveTest | 20 | `installationWriteDecision`, `resolveForkWith` branch table (stubs), `existingForkDecision`, `default_organization` parsing | 0 | none | none | none |
| ConfigApiTest | 23 | validConfigName, listener/role/skill validators, store round trips, legacy listener-state import, traversal refusal in validators/stores/loaders, plugin manifest, "every write route requires a credential" | ~11 via `withTempStores` (:32-45) | none | none | none |
| IdentityTest | 25 | identity record load/refuse/list, token redaction in ToJson/repr, token validation, AGENTS.md, memory dir layout, identity carried through Task/QueueEntry/Role/SpawnPolicy/SessionRecord/DaemonRequest/TaskRecord, `Taxis.getConfigAs` | 2 (:220,:231) | none | none | none |
| InteractiveSessionTest | 11 | reconcile on restart (5 tests), backend refusal, session cap, slot release on failed start, `redactPaths`, no path leak | 8 (via `withTempSessions` :16) | `mgr.start` reaches `GitHub.createJWT` (GitHub.lean:178-192): `date`, then 3 x `sh -c ... openssl`, per start (:186-187, :210, :247) | none | none |
| InteractiveStoreTest | 15 | session row round trip/upsert/order, transcript cursor/window/total, traversal id, legacy import (torn line, torn UTF-8, empty dir), envelope JSON | 13 | none | none | none |
| InteractiveWireTest | 5 | Wire.userTurn/interrupt shape, endsTurn, isNoise | 0 | none | none | none |
| ServerParseTest | 41 | `Server.start` releases its port (3 tests), `parseToolCall` (33), `parseRequest` (8) | 0 | none | binds 127.0.0.1 on an OS-chosen port, then rebinds the same port (:26-31, :40-46, :63-69) | none |
| DashboardTest | 20 (17 in namespace + 3 `usdLabel` after `end`, :336-360) | staticCandidate, wantsAppShell, constantTimeEq, percentDecode, safeSegment, apiKind, pathOf, openapi.json against `apiRoutes`/`publicPaths`, cancel route shape, isJsonContentType, cookieValue, usdLabel | 0 | none | none | none |
| OidcTest | 29 | sha256/base64/formEncode/PKCE vectors, Config.ofSettings, scopes/warnings, isTrustedUrl, curlProtoArgs, discovery parsing, pending store, authorizationUrl, token request, JWT payload, validateClaims, allowlist, rate limit, clientKey, provider failure cache, OIDC routes public | 0 | none | none | none |

Predicted slow tests:
- `ResidentFeedTest.zulipFeedEndToEnd` (:481): up to ~190 s of polling (:474-477, :506, :517). Skipped unless the env var is set.
- PG-backed tests: each `withTempData` runs `CREATE SCHEMA` and `DROP SCHEMA CASCADE` (TestM.lean:116,136), and `Store.run` opens one connection per call. Migrations run per new schema (Store/Connection.lean:155 `initialized` set keyed by URL). Expect InteractiveStoreTest (13), ResidentTest (8), InteractiveSessionTest (8) and ConfigApiTest (~11) to dominate this group. `ResidentTokenTest.theDeliveryLoopsRuntimeSurvivesARestart` opens two schemas (:204, :225).
- Kleis-unreachable tests (ResidentTokenTest:263, ResidentReviewTest:199,:275) spawn curl against port 9. That is fast when the connection is refused, but it depends on the curl timeout if something filters the port.
- InteractiveSessionTest start tests: 4 process spawns per `mgr.start`, 5 starts in total (:139 refuses before it, :159 cap 0 refuses before it, :186-187, :210, :247).
- ResidentReviewTest `concurrentChangesToAListenersStateAreAllKept` (:233): 12 concurrent DB transactions under a lock. Moderate.

### Group D: static review (Listener*, GitHub*, MergePr, CreateRepository, LabelIssue, Stream*, WorkflowParser, Project*, TaxisLabels, Goal, ClaudeAuthEnv, Examples, harness)
_1. Inventory_
| module | tests | covers | PG | proc | net | sleep | gating | slow? |
|---|---|---|---|---|---|---|---|---|
| ListenerConfigTest | 20 | SourceConfig/RepoEntry/AppConfig/AgentAuthConfig JSON, old `fork` format, `renderRestricted`/`buildQueueEntry` variable whitelists | no | no | no | no | - | no |
| ListenerRateLimitTest | 29 | `parseWindow?`, RateLimit JSON, `countWithin`, `rateLimitHit?`, `pruneDispatches`, `rateLimitStatuses`, `nextProcessedIds`, `pagesByTime`, ListenerState compat; uses a fixed `now` (l.22) | no | no | no | no | - | no |
| GitHubFormatTest | 13 | `formatPrReviewThreads` | no | no | no | no | - | no |
| GitHubErrorTest | 9 | `splitHttpStatus`, `githubErrorDetail` | no | no | no | no | - | no |
| GitHubPatTest | 23 | `patFor`/`patLabelFor` specificity, `repoPatternError?`/`matchRepoPattern?`, `github.pats` strict parsing, `patCoverage` | no | no | no | no | - | no |
| MergePrTest | 12 | `merge_pr` gating, arg parsing, `mergeBlockedReason` | no | no | no (refusals return before `gh`) | no | - | no |
| CreateRepositoryTest | 14 | `create_repository` gating, parsing, `repoNameError?`, tools/list vs gate name | no | no | no | no | - | no |
| LabelIssueTest | 20 | `label_issue` gating, parsing, `planLabelChange`, `percentEncode`, summary | no | no | no | no | - | no |
| StreamFormatTest | 13 | `parseEvent(s)` result subtypes, multi-item assistant msgs, tool results, ToJson | no | no | no | no | - | no |
| StreamArgsTest | 7 | `claude.buildStreamArgs` flags; good use of `hasPair` (l.19-22) | no | no | no | no | - | no |
| WorkflowParserTest | 17 | YAML parse of `examples/concerts/*.yaml`, budget/tools/issue-number, injection safety of `parseYamlFor` | no | no | no | no | reads `examples/` relative to cwd | no |
| ProjectClaimTest | 6 | ClaimManager tryClaim/release/forceRelease against **real taxis** | no | no | **yes (taxis HTTP)** | no | `ORCHESTRA_TEST_TAXIS_URL/TOKEN`, all 6 skip otherwise | yes when enabled: ~5-8 HTTP round-trips each |
| ProjectFieldsTest | 6 | project_id/issue_id JSON on QueueEntry/TaskRecord/Task | no | no | no | no | - | no |
| ProjectMetaTest | 5 | `encodeMeta`/`decodeMeta` | no | no | no | no | - | no |
| ProjectRoleTest | 29 | `render`, role file override (temp dir), shipped role templates, `dispatcherTick`/`dispatcherDecisions`, `workableIssues`, `dispositionOf`, `splitForDispatch` | no | no | no | no | reads `examples/` | no |
| ProjectToolsTest | 36 | `tryParseToolCall` (25 pure tests); `evalProjectTool` end-to-end (11 taxis-gated, l.200-385) | no | no | **yes (11)** | no | taxis env | yes when enabled: 11 tests x (create project + issues + several calls + cleanup) |
| TaxisLabelsTest | 17 | `planTaxisLabels`, `findActor?`, `planAssignees` | no | no | no | no | - | no |
| GoalTest | 11 | goal JSON round-trips, `goalFor`, `claude.goalArgs` | no | no | no | no | - | no |
| ClaudeAuthEnvTest | 5 | `envVarsOfAuthSource`, `TaskRunner.resolveAuthEnv` legacy branch (pure despite `IO`) | no | no | no | no | - | no |
| ExamplesTest | 3 | every `examples/listeners/*.json`, `examples/projects/roles/*.json`, `examples/identities/*` loads | no | no | no | no | cwd; reads the real `secrets.json` through `loadIdentity` | no |

Total: 295 tests, 17 of them taxis-gated. The `@[test]` count of 7 the grep reported for TestM.lean comes from docs, not test registrations.


## 2. Useless / redundant tests

### Group A: Usage, Kubernetes (+Live), Kleis (+Spec, +Live), Exec, ExecutionImage, Checkout
_2. Useless or redundant tests_
- `KubernetesTest.aFreshEnvironmentRunsTheInitHookEveryTime` (:448-458). Its name and comment are about the k8s backend being fresh, but it only builds the k8s backend and discards it (`| .ok _ =>`), then asserts `!Landrun.session.freshEnvironment` and `!Local.session.freshEnvironment`. Nothing about Kubernetes is checked. The real k8s check exists only in the env-gated `KubernetesLiveTest.theSessionSaysItIsFreshAndCannotResume` (:125). Fix: assert on the k8s `Session` flags offline, or rename.
- `KubernetesTest.aConversationOnlyOutlivesThePodOnATaskVolume` (:640-643). The name is about k8s task volumes, but it only asserts that two Landrun/Local constants are `true`. No k8s or task-volume behaviour is exercised.
- `KubernetesTest.aScratchHomeIsTheDefault` (:461-474) duplicates the emptyDir assertion in `theAgentsHomeIsPodLocalAndLastsTheTask` (:323-333), on the same `manifest`.
- `ExecTest.landrunRendersEachAccessAsItsOwnFlag` (:46-50) checks a 4-case constant table, which `landrunArgvIsGrantsThenPortsThenEnvThenCommand` (:53) already pins (`--rwx`, `--rox`).
- `ExecTest.theTokenTransportEscapesWhatItInterpolates` (:252-260). The name promises escaping, but it only checks that the token, host and port are substrings, using a benign host. Escaping is never exercised. It also overlaps `KubernetesTest.theClientSendsItsTokenBeforeAnythingElse` (:788-805), which checks the same `stdioCommand` more strongly.
- `ExecTest.mcpHostIsRefusedUnlessItIsAHost` (:242) and `KubernetesTest.anMcpHostHasToBeAHost` (:127) both exercise the same validator, one directly and one via Config.
- `KubernetesTest.whatARepositoryNamesIsCheckedBeforeItBecomesAManifest` (:388-393) uses `validImageRef`, and `ExecutionImageTest.anImageReferenceIsCheckedWhereItIsRead` (:28-36) uses `imageRefError?`. They are near-identical fixture lists.
- `KubernetesTest.aRepositorySaysWhatItNeedsInstalled` (:362) and `anOperatorCanPinARepository…` (:370) overlap `ExecutionImageTest.withoutATaskImageTheOrderIsUnchanged` (:269), which covers the same precedence: pin > repo > default.
- `ExecutionImageTest.theImageMigrationIsTheEleventh` (:234) and `CheckoutTest.theCheckoutMigrationIsTheTwelfth` (:441) both pin positional slices of `Store.migrations`, and they overlap on `0011_execution_image`. The comment admits schema correctness is `StoreTest`'s job. They are low value; a single "migration names are unique and append-only" test would replace them.
- `ExecutionImageTest.theTasksImageBeatsThePinTheRepositoryAndTheDefault` :266 asserts a property of the test's own fixture constant (`!reviewerImage.startsWith …`). It is a tautology that counts as an assertion.
- `UsageLimitTest.markOk_retiresOnlyWhatTheRunDisproves` (:505-518) **re-implements** `markOk`'s filter inline (`blocks.filter fun b => blockIsLive b now && !blockApplies b …`) instead of calling `Usage.markOk` (`Orchestra/Usage.lean:1300`). If `markOk` changes, this test keeps passing. Fix: call `markOk` under `withUsageData` and read the state back.
- `UsageLimitTest.pollInterval_leavesRoomUnderTheEndpointBudget` (:370) only asserts a constant is >= 60. :367 (`errorBackoffSecs > 0`) is the same kind of constant check.
- `UsageLimitTest.pollUsage_defaultsToTrue` (:1032) and `pollUsage_falseParses` (:1041) are subsumed in substance by `pollingEnabled_readsTheBackendFlag` (:1049) plus one parse test. Minor.
- `KleisSpecTest.deriveBody_fromATokenNamesTheBearer` (:403) is the same input as `deriveBody_fromATokenCarriesNoFacts` (:255) and could be one assertion there. `setup_refusesHomePathAndTheLoader` (:390) largely re-checks `setup_refusesWhatIsTheConsumers`'s loop over `reservedSetupEnv` (:297). It is still worth keeping as an explicit denylist so a deletion from `reservedSetupEnv` is caught.
- Stale doc: `UsageLimitTest.lean:1338` says "the database is a file in a temporary directory". It is a PostgreSQL schema now.

### Group B: queue, daemon-restart, store and dispatch tests
_2. Useless or redundant tests_
- **ParallelQueueTest :194 `chooseSlot_serialModeAlwaysUsesSlotZero`.** Same input as :150 (`#[]`, no preference) with limit 1 instead of 3, and it asserts the same slot 0. Merge it into :150.
- **QueueConfig parsing is tested three times.** ParallelQueueTest :358 (`{}`), :366 and :374, plus RestartResumeTest :235, which re-checks `parallel` (:240). Merge into one table-driven test that covers every `queue.*` key.
- **Task ordering by `created_at` is tested twice.** RebootOrderingTest :347 `theTaskListShowsWhatFinishedSinceTheReboot` and StoreTest :257 `tasksComeBackNewestFirst` both check `loadAllTasks` order. StoreTest adds the tie-break. Keep one PG test with reboot-shaped ids and an equal-second tie, and drop the other.
- **ReattachTest :498 `aConcertStepIsNeverHandedOver`.** It tests `handOverable`, a one-line conjunction (Queue.lean:1247-1248). The same two refusals (concert step, `sameExecution = false`) are already asserted for `adoptionDecision` at :348 and :356. Low value; fold it into :344.
- **ReattachTest :552 `theRunHelperBehavesTheSameUnderDashAndBusybox`.** On Debian and Ubuntu hosts `/bin/sh` already is dash, so the dash pass repeats :51, :101, :125 and :409 under the same interpreter for about 2.5 s. Run only shells that are not the target of `/bin/sh` (compare `readlink -f /bin/sh`), or busybox only.
- **ReattachTest :294 `theRunHelpersRepliesAreRead`.** The `parseStartReply` and `parseStatus` positive cases repeat what :51 already checks through the real script. Only the negative cases (:297, :302, :303) and `validRunId` (:308-311) add anything.
- **ReattachTest :314 `everyStepOfTheTaskLoopHasAnIdOfItsOwn`.** The final `assertEqual ... "agent-1"` (:320) is a constant. The uniqueness and validity checks are the meaningful part.
- **`| .error _ => TestM.assert true "reported"` pattern.** Used at LabelDispatcherTest :282; SpawnTaskTest :272, :292, :311, :353, :363, :372, :379, :385; RepolessTaskTest :81. It is not useless, because the failing branch is the assertion, but none of these check which field the error names. That makes them weaker than the neighbouring tests that do (for example SpawnTaskTest :299).
- **StoreTest :339 `theMigrationsBuildTheDeclaredSchema`** is meaningful. TaskResourcesTest :473 `theResourcesMigrationIsTheThirteenth` is redundant with it; see section 3.
- **Overlap within RestartResumeTest.** `theSweptEntriesWithASessionAreResumed` (:200) already covers the sweep plus resume path end to end. `aResumeIsTheSameWorkContinuingTheDeadRun` (:61) and `aResumeLeavesTheDeadRunsOwnStateBehind` (:88) are not redundant with it. They split one decision across two tests, which is fine.

### Group C: static review (Resident*, ApiClient, ForkResolve, ConfigApi, Identity, Interactive*, ServerParse, Dashboard, Oidc)
_2. Useless or redundant tests_
- **The guard in ForkResolveTest is ineffective.** `noFork` throws to fail the test if it is called (:116), but `resolveForkWith` wraps `mkFork` in try/catch and returns `none` (GitHub.lean:630-637). So in `resolve_inconclusiveProbeIsSkipped` (:142) a regression that forked on an inconclusive probe would still yield `none` and pass. Fix: record calls in an `IO.Ref` and assert it is 0.
- Migration-name tests that test a constant, with misleading names:
  - `theResidentMigrationsAreTheLatest` (ResidentTest:427) checks indices 5-6, not "latest".
  - `theRuntimeMigrationIsTheLatest` (ResidentTokenTest:281) checks index 7.
  - `theSessionTokenMigrationIsApplied` (ResidentReviewTest:282) only checks list membership; nothing is applied.
  - The first two break on any reordering. Fold them into one "migration names are unique and ordered" test, or drop them (StoreTest presumably exercises migrations).
- `aRejectedBodyLeavesTheStoredConfigAlone` (ConfigApiTest:403) re-implements the handler (`if valid then save`) inside the test, so it is tautological: it cannot fail unless the validator accepts `{"interval_seconds":300}`, which `validateListenerConfig_rejects…` already covers. It does not exercise `Dashboard.writeListener` (Dashboard.lean:1664).
- `anEventIsHandedBackAsWrittenRatherThanReSerialised` (InteractiveStoreTest:280) compares against `Json.compress (toJson …)` of the same typed value, so a re-serialising implementation also passes. To test what the name claims, write a row whose `doc` has an extra unknown field and assert it survives.
- Three tests check the same static fact (all `apiRoutes` live under `/api/v1/`, and `publicPaths` has none there):
  - `everyWriteRouteRequiresACredential` (ConfigApiTest:515)
  - `publicPaths_containsNothingUnderTheVersionPrefix` (DashboardTest:251)
  - `openApiSpec_waivesAuthenticationOnlyWhereTheServerDoes` (DashboardTest:238)
  - None of them exercises `route` (Dashboard.lean:2918), which is where auth happens.
- `endedAndFailedSurviveARestartUnchanged` (InteractiveSessionTest:72) and `aRestartLeavesFinishedSessionsExactlyAsTheyWere` (:85) cover the same reconcile path for ended/failed records. Merge them.
- `theCursorReturnsWhatFollowsIt…` (InteractiveStoreTest:103) and `theTotalCountsEverythingAfterTheCursor…` (:120) overlap: both cover after+atMost windowing and the total.
- `aClientReachesItsRoutesAndNothingElse` (ApiClientTest:305) and `aResidentsClientReachesItsWatchesAndNothingElse` (:321) are largely subsumed by `theGateLetsAClientReachOnlyItsOwnResidentsWatches` (:405), since `clientGate` calls both.
- ServerParseTest: `parseToolCall_health/refreshToken/getTaskInput` (:80-95) and about 14 `.parseError _ => TestM.assert true` tests (:113-375) are one-line enum checks. Collapse them into one table-driven test. `start_releasesItsPortEveryTime` ends with `TestM.assert true` (:49).
- `aTaskWithNoIdentityQueuesTasksWithNone` (IdentityTest:295) and `aTaskWithoutOneRunsAsTheInstance` (:250) only check that an absent field stays absent. Low value.
- Weak assertions:
  - `aBudgetOverTheCeilingIsRefused` checks that the error mentions `"3"` (ApiClientTest:172), which almost any message satisfies. Check `"max_budget"` or `"3.00"` instead.
  - `aBudgetUnderACentIsRefused` (:125) uses the needle `"0.01"`. Fine.

### Group D: static review (Listener*, GitHub*, MergePr, CreateRepository, LabelIssue, Stream*, WorkflowParser, Project*, TaxisLabels, Goal, ClaudeAuthEnv, Examples, harness)
_2. Useless or redundant_
- **ProjectToolsTest.lean:391-400** `commentToolsAreListedOncePerGroupSet` asserts that the raw `toolDefs` *contain* duplicates. It never calls `Server.toolsList`, so the dedupe it is named after is untested. Replace it with: build a State holding work+review, take `toolsList`, and assert the names are unique.
- **GoalTest.lean:116-132** `goalIsNotTheRenderedPrompt`: `goal != prompt` and `goal.length*4 < prompt.length` follow from the fixture. The real property, `goalFor` = issue.goal, is already covered at l.103-105. Drop it or reduce it to one line.
- **GoalTest.lean:107-109** (`goalForIsNoneWithoutAnIssue`) is trivial (a `none` pattern).
- **ProjectRoleTest.lean**: `dispatcherBindsReviewerToInReviewIssue` (155) and `dispatcherSkipsReviewerWithoutInReviewIssues` (177) are subsumed by `reviewerComesFromReviewableNotIssues` (425-440). `dispatcherRespectsCap` (189) and `dispatcherAlwaysTriggerRespectsCap` (242) exercise the same cap check. `renderSubstitutesIssueComments`/`renderSubstitutesIssueContext` (289/305) are copy-paste and should be one table.
- **MergePrTest.lean:43-55, CreateRepositoryTest.lean:51-63, LabelIssueTest.lean:43-55**: the same "not granted → error containing 'not enabled for this task'" gating path, twice per tool. Make one table-driven test over tools, plus the shared helpers (see 3). `state`/`textOf`/`isError` are duplicated verbatim in MergePrTest.lean:25-41, CreateRepositoryTest.lean:28-47, LabelIssueTest.lean:24-40 and ProjectToolsTest.lean:37-43. Move them into a shared `OrchestraTest/Support.lean`.
- **ListenerConfigTest.lean**: the "repos is a singleton with upstream/fork X" block is repeated in 5 tests (33-37, 51-55, 134-139, 200-204, 253-257). The 4 round-trip tests (9, 123, 224, 275) could be one property over sample values.
- **ListenerRateLimitTest.lean**: `rateLimitDescribe` (85) overlaps `describeRoundTripsEveryUnitItAccepts` (287) for minute/hour/day, and `parseWindowUnits` (28) overlaps both.
- **StreamFormatTest.lean:63-71** `resultEventRoundTrip` only checks the subtype. num_turns, duration and result text are built at l.65 and never compared, so the round trip is weak.
- **ExamplesTest.lean:63** `| .ok _ => TestM.assert true` is fine as a parse check, but it duplicates the shipped-role reads in ProjectRoleTest.lean:80-107 and 330-340. Fold those into one place.


## 3. Tests over-specific to the implementation

### Group A: Usage, Kubernetes (+Live), Kleis (+Spec, +Live), Exec, ExecutionImage, Checkout
_3. Tests tied too closely to the implementation_
- `ExecTest.lean:54-58` compares the whole landrun argv as one exact array, so any reordering or added flag breaks it. Semantic alternative: check that each grant appears as an adjacent `[flag, path]` pair, each port as a `--connect-tcp`/`--bind-tcp` pair, and that the argv ends with `["--", "claude", "-p", "do it"]`. Only the `--` boundary order matters.
- `ExecTest.lean:139,142` compare `ports.connect`/`bind` as ordered arrays. Compare as sets; the test name is about direction, not order.
- `KubernetesTest.lean:154-157` compares staged `hostPath`s as an exact ordered array. Compare as a set; the intent is "only orchestra-sourced grants".
- `KubernetesTest.lean:349` pins `activeDeadlineSeconds == 14400`. :519-526 (`finishBudget`) also hard-codes 3600/880/120-second margins. Better: assert the deadline exists and is >= the task timeout, and express budgets relative to the named constants.
- Substring checks on `Json.compress` output depend on the serializer's spacing and key quoting: :431 (`"\"imagePullPolicy\":\"Always\""`), :581, :585-586 (`"chmod 1777 /task"`, an init-container script detail), :609-614, :1020-1027. Better: navigate the JSON (`spec.containers[0].imagePullPolicy`, `spec.resources.requests.storage`, `metadata.labels[...]`). :445 (`"acme.widgets"` anywhere in the manifest) is weak as well; read `metadata.labels` instead.
- `KubernetesTest.lean:799-805` asserts the internal text of the bash relay (`"h=orchestra.svc; p=4000"`, `echo "$t" >&3`). Semantic alternative: run the relay against a local listener and check the first line received is the token. The `ask`/`Server.start` harness at :827 already does most of this.
- `KubernetesTest.lean:703-708` greps the runner script for `kill -9` and `echo $$`. It would be better to run it twice under `/bin/sh` with a `sleep` stand-in, as :675 already does for another property, and check the first process died.
- `KubernetesTest.lean:960-963` compares the whole `instanceSelector` string. Acceptable, since it is a kubectl argument, but parsing the comma-separated terms would make the test order-insensitive.
- `UsageLimitTest.lean:850` matches the exact phrase `"b frees up in 1m"`. Prefer checking that the message contains the label `b` and the binding reason, and stop pinning the duration formatting.
- `UsageLimitTest.lean:705-707` pins the exact 6-pick burst order `["b","b","c","c","a","a"]`, which depends on `defaultSessionRate`/headroom constants. Prefer invariants: every account gets used, the most urgent is used first, and no account exceeds its projected headroom.
- `KleisTest.lean:79-80` and `KleisSpecTest.lean:321` compare full proxy URLs. That is justified, because the percent-encoding is the point, but parsing userinfo and host:port separately would survive cosmetic changes.
- `KleisSpecTest.lean:417` (`setupEnvNames` exact ordered list): use a set, unless order is documented as meaningful.

### Group B: queue, daemon-restart, store and dispatch tests
_3. Tests over-specific to the implementation_
- **TaskResourcesTest :473-475** pins `migrations[11..12]` to the exact names `["0012_checkout","0013_task_resources"]`. Inserting or squashing migrations breaks it with no behavioural change. Instead, assert that some migration adds the `resources` column, or rely on StoreTest :339 together with the round trip at :463.
- **ReattachTest :304-307** compares exact argv arrays for `startArgs` and `attachArgs` (`#["start","agent-0","--","claude","-p","hi"]`). The script tests (:51 onwards) already prove that the arguments and the script agree, which is the real contract. Delete these, or replace them with round-trip checks through the staged runner.
- **ReattachTest :288** compares `Kubernetes.runnerPath` to the literal `"/orchestra/run-{protocol}"`. That is a constant restated. The semantic property is already tested at :285-287: a snapshot with another protocol's runner is refused.
- **ReattachTest :65, :68 and :568** expect byte counts such as `.exited 7 8 5` and `.existing 8`. They are correct (8 = `"one\ntwo\n"`), but they couple the test to the exact echo output. Use `out.utf8ByteSize` from the attach result instead of literal 8 and 5.
- **SpawnTaskTest :79 and RepolessTaskTest :67** match phrase fragments of error prose ("only inherit its own", "both repositories"). A rewording breaks them. Prefer checking that the error names the field (`model`, `upstream`/`fork`) or a structured error type.
- **RestartResumeTest :61-85** lists 22 fields one by one. A new field that `resumeEntryFor` forgets to carry is not caught. The opposite approach is more robust: compare `toJson e` with `toJson interrupted` minus an explicit set of fields that are dropped or changed (`id`, `status`, `prompt`, `continuesFrom`, `taskId`, `slot`, `resolvedAuthSource`, `prependPrompt`, `spawnedBy`), the way StoreTest :117 does with `sameJson`.
- **ParallelQueueTest :450** asserts `uniqueToken` is exactly 20 characters. Width is a real invariant for lexicographic order (Config.lean:22-46), so this is acceptable. Note it.
- **QueryTest and StoreTest exact id-order lists** are semantic, because order is the contract, so they are not over-specific.

### Group C: static review (Resident*, ApiClient, ForkResolve, ConfigApi, Identity, Interactive*, ServerParse, Dashboard, Oidc)
_3. Over-specific tests_
- **Exact rendered prose:**
  - ResidentFeedTest:196-204 (`zulipItemsReadAsTheDesignShows`) pins whole lines, e.g. `"- [not from an allowed sender] #ops > deploys, message 4712 (you are watching this topic), from Bob <bob@evil.org>"` and the closing sentence.
  - :222 pins the group-DM line. :363-364 pin `renderWatches` output.
  - Alternative: assert the semantic pieces (sender name/email present, untrusted marker present iff `trusted=false`, every content line quoted, the narrow URL contains `near/4712`).
- **Exact JSON text with key order:**
  - ResidentFeedTest:168 compares `narrow.compress` with a literal that depends on key order. Compare parsed `Json` or `(operator, operand)` pairs instead.
  - :320-322 do the same for `WatchKey.toJsonString`.
  - InteractiveStoreTest:265-276 does substring matches on compressed JSON (`"\"durationSeconds\":12"`). Use `getObjValAs?`.
- **Exact numeric schedules:**
  - ResidentFeedTest:281 pins the whole Zulip backoff list `[0,5,10,20,…,300]`.
  - ResidentTest:185-188 pins backoff steps.
  - Better: check that the schedule is monotone, capped, and 0 at 0.
- **Pinned defaults:** ResidentTest:47-53, ResidentTokenTest:56, ResidentReviewTest:152. These are acceptable as documentation, but they fail on any intentional default change.
- **Pinned count:** `Project.Role.knownPermissions.length == 6` (ConfigApiTest:176) is deliberate, but it fails on every legitimate addition.
- **Exact error text:** `Zulip.parseEvents` error equals `"BAD_EVENT_QUEUE_ID"` (ResidentFeedTest:256). Use a substring.
- **Exact path strings:**
  - ResidentTokenTest:137-139 pin `/workspace/home/.orchestra/env/stub.sh` and the relative file names.
  - Alternative: check that the stub path starts with `agentHome`, and that the stub sources the env path it wrote.
- **Exact argument arrays:** `curlProtoArgs` (OidcTest:219-225) is fine because the args are the security contract.
- **Third-party error wording:** the "unreachable kleis" tests (ResidentTokenTest:274, ResidentReviewTest:221) expect the word `connect` from curl's stderr. ResidentReviewTest:144 relies on `"own"` appearing and `"connect"` not appearing. Prefer a typed error or a stable prefix that orchestra produces itself.
- **Assumed id format:** `Resident.Command.route` paths (ResidentTest:403-404, :418-422) are fine as API contract. `isClientEntry` (ApiClientTest:449-467) embeds the `resident-<name>@<date>` spawnedBy format, which is acceptable because that format is the security boundary.

### Group D: static review (Listener*, GitHub*, MergePr, CreateRepository, LabelIssue, Stream*, WorkflowParser, Project*, TaxisLabels, Goal, ClaudeAuthEnv, Examples, harness)
_3. Over-specific to the implementation_
- Prose substrings of tool output (ProjectToolsTest.lean:205 "not authorized", 223 "created issue", 224 "[open]", 234 "no default target", 249/346 `"\"ok\":true"`, 250 "No open", 266 "awaiting review", 312 "merger task merger-task-id", 327/385 "held by task T1", 492 "needs a title", 494 "needs text"). Rewording a reply breaks these tests. Alternative: assert `isError`, parse the JSON payload where one exists (`ok`, `error: "already_claimed"`), and check state through `loadIssue`/`loadClaim`, which several tests already do.
- `"not enabled for this task"` (MergePrTest.lean:47, CreateRepositoryTest.lean:55, LabelIssueTest.lean:46) and `"github.pat"` (MergePrTest.lean:63, LabelIssueTest.lean:62): export the refusal text as a constant or a typed error code, and compare against that.
- GitHubFormatTest.lean:41,124 exact `"(0 thread(s))"`; 47 `startsWith "--- Thread 1 (unresolved)"`; 67 `"@alice — src/Foo.lean:42"` (em dash); 89/103 `"1 thread(s) shown, 1 filtered"`. These are golden format checks. Alternative: count `"--- Thread"` headers and check that author, path and line occur in the same thread block.
- GitHubErrorTest.lean:92 and 102 compare exact joined strings (`"Repository creation failed. (name already exists on this account)"`, `"Validation Failed (missing_field; invalid)"`), and 111-114 compare exactly against `"(empty response body)"`. The real property is that the sentence and every error reason appear.
- StreamFormatTest.lean:166 checks for the substring `"\"tool_use_id\":null"` in compressed JSON (key order and spacing dependent), and 162 uses a `splitOn` count. Use `(toJson ev).getObjVal? "tool_use_id" == .ok .null`. Same pattern in ProjectFieldsTest.lean:35-38 (`containsSubstr "\"project_id\""`); use `getObjVal?` as GoalTest.lean:46 does.
- GoalTest.lean:143 `args[1]?` assumes the settings JSON is at index 1. Take the value after `"--settings"` (StreamArgsTest's `hasPair` pattern).
- ClaudeAuthEnvTest.lean:26-29 pins `"max"` and `"default_claude_max_20x"`, which restates constants from TaskRunner.lean:502-503 and AgentDef. Asserting that both keys are present for OAuth and absent for API keys keeps the behaviour without the magic string.
- WorkflowParserTest.lean:8-40 (`sequenceYamlParse`), 191-219 and 221-269 are golden assertions on the *content* of `examples/concerts/*.yaml`: model "sonnet"/"opus", step names, input counts. Any edit to an example breaks the parser test. Move the content checks onto inline YAML fixtures and keep only "every example parses" (as ExamplesTest does for JSON).
- WorkflowParserTest.lean:358 matches `"what an"` (a fragment of a doc pointer), 371 `"mapping"`, 409 `"not a whole number"`. Prefer "error names the field" only.
- ProjectRoleTest.lean:101 compares `toString (repr d.trigger)`. Use `match d.trigger with | .always => ...` or derive `BEq`.
- Acceptable examples to keep: ListenerRateLimitTest (fixed clock, arithmetic boundaries), StreamArgsTest's `hasPair`, the TaxisLabels plans.


## 4. Important untested behaviour

### Cross-reference: public defs (≥25 source lines) never named in OrchestraTest/

Script: `/tmp/scripts/xref.py` (run as `python3 -I /tmp/scripts/xref.py /task/work`); full output is in `/tmp/scripts/untested.txt`, 99 defs. The size is approximate: it is measured up to the next `def`, so some figures include trailing instances or structures, and a name match does not prove the def is exercised. The largest ones:

```
Orchestra/TaskRunner.lean:610	runIOTask	~875 lines
Orchestra/Listener.lean:1524	pollSource	~503 lines
Orchestra/Store/Import.lean:119	importStore	~270 lines
Orchestra/Config.lean:1371	GitHubAuth.matchScore	~239 lines
Orchestra/Exec/Kubernetes.lean:975	putHomeFileScript	~223 lines
Orchestra/Exec/Backend.lean:284	hostPutHomeFile	~208 lines
Orchestra/Daemon.lean:83	handleSocketRequest	~183 lines
Orchestra/Store/Migrations/Initial.lean:17	migration_0001_initial	~179 lines
Orchestra/Interactive.lean:84	Creds.processExpires	~156 lines
Orchestra/Repo.lean:257	slotOccupant	~153 lines
Orchestra/Project/Basic.lean:64	prRefArtifactPayload	~135 lines
Orchestra/Config.lean:335	AuthMode.ofString	~134 lines
Orchestra/Project/Cli.lean:342	spawnHandler	~115 lines
Orchestra/Usage.lean:122	LimitKind.ofString	~106 lines
Orchestra/Sandbox.lean:608	launchStreaming	~101 lines
Orchestra/Config.lean:166	parseTaskMode	~101 lines
Orchestra/StreamFormat.lean:192	extractStringField	~96 lines
Orchestra/Exec/Backend.lean:501	SessionSpec.noteResourcesIgnored	~95 lines
Orchestra/Exec/Kubernetes.lean:1410	quotaPollSeconds	~94 lines
Orchestra/Exec/Kubernetes.lean:1313	holderGraceSeconds	~92 lines
Orchestra/Server.lean:184	handOffReply	~87 lines
Orchestra/Config.lean:1254	parseSpanSeconds	~87 lines
Orchestra/Project/Cli.lean:263	issueShowHandler	~79 lines
Orchestra/Project/Cli.lean:648	projectCmd	~75 lines
Orchestra/GitHub.lean:551	createRepoInOrg	~70 lines
Orchestra/Project/Cli.lean:491	issueContinueHandler	~69 lines
Orchestra/Repo.lean:798	poolOccupant	~68 lines
Orchestra/Repo.lean:484	ensureTaskCheckout	~68 lines
Orchestra/Project/Cli.lean:580	issueTasksHandler	~68 lines
Orchestra/Repo.lean:161	ensureCloned	~66 lines
Orchestra/Daemon.lean:318	findAdoptions	~66 lines
Orchestra/GitHub.lean:178	createJWT	~62 lines
Orchestra/Repo.lean:410	ensureSlot	~61 lines
Orchestra/Interactive.lean:2102	Manager.reap	~61 lines
Orchestra/Project/Tools.lean:386	queueTaskToolDef	~60 lines
Orchestra/GitHub.lean:461	forkRepo	~58 lines
Orchestra/Repo.lean:105	workDir	~56 lines
Orchestra/Exec/Backend.lean:655	hostRunScript	~54 lines
Orchestra/GitHub.lean:265	createInstallationToken	~51 lines
Orchestra/Project/Tools.lean:446	projectInfoToolDef	~50 lines
```

Counts per file: Repo 11, Project/Cli 10, Project/Basic 8, Usage 7, TaskRunner 7, Config 7, GitHub 6, Exec/Kubernetes 5, Interactive 4, Daemon 4, Exec/Backend 3, Server 2, Queue 2, Oidc 2, Sandbox 1, Kleis 1, Listener 1, StreamFormat 1.

### The most important gaps (details per area follow)

1. **Auth on HTTP endpoints.** Nothing drives `Dashboard.route`/`authenticate`/`loginHandler`, the content-type 415 CSRF lock, `queueForClient` (`max_active`, `external_id`), or the OIDC callback's state-cookie check (Dashboard.lean:2268, :2291, :2398, :1870). Auth is only checked through static route lists. The MCP hand-off refusal (Server.lean:1232) is untested too. This is the top-priority security gap.
2. **The listener's `pollSource`** (Listener.lean:1524, about 500 lines), including author authorisation (an empty list allows everyone; logins are matched case-sensitively).
3. **The `TaskRunner.runIOTask` main loop** (TaskRunner.lean:610), including its retry back-off (:770, `attempt * 5000` ms).
4. **The queue.**
   - The `claimDecision` wait when every auth source is usage-limited (Queue.lean:1061).
   - `cancelDependents`.
   - The stale-concert sweeps.
   - How retries are built.
   - The `configPath` and error branches of `resumeInterrupted`.
5. **The daemon.** `handleSocketRequest` (Daemon.lean:83), `findAdoptions` (:318), and how a finished run's result sets the entry's status.
6. **Config parsing.** Malformed `AppConfig` blocks, `queue` included, silently fall back to defaults, and no test pins that. `GitHubAuth.matchScore` (Config.lean:1371), `parseTaskMode` (:166), `parseSpanSeconds` (:1254) and `loadSecrets` (:1701) are untested.
7. **Sandbox and Kleis.**
   - `Sandbox.launchStreaming` (:608), `sendLine`/`hasExited`, and `remoteMcpEnv` (:187).
   - Every Kleis HTTP path (`fetchSetup` :590, `caBundle` :258, `setupBundle` :661, `revokeId` :164) is reached only by the env-gated live test. A stub HTTP server would cover them offline.
8. **Usage.** `markLimited`/`markOk`/`selectSource` are never called by tests: `markOk_retiresOnlyWhatTheRunDisproves` copies the filter instead of calling it.
9. **Other untested functions:**
   - `StreamFormat.format`.
   - Workflow execution (`Workflow.lean`); only the parser is tested.
   - `Interactive.Manager.reap` (:2102), `refreshResidents` (:1881) and `tickResidents`.
   - `Store.Import.importStore` (:119, about 270 lines).
   - GitHub `createJWT`/`createInstallationToken`/`forkRepo`/`createRepoInOrg`.


### Group A: Usage, Kubernetes (+Live), Kleis (+Spec, +Live), Exec, ExecutionImage, Checkout
_Untested branches in the target library modules_
These were found by matching names against OrchestraTest; indirect coverage is possible.

- **Usage (`Orchestra/Usage.lean`):**
  - `markLimited` (:1261) is never called. Untested: borrowing the reset from a binding polled limit (`fromPoll`), the `defaultBackoffSecs` fallback, and folding **all** matching blocks when `sameScope` is non-transitive (the comment at :1281-1285 describes exactly that bug).
  - `markOk` (:1300) and `markUsed` (:1252) are never called.
  - `selectSource` (:1220) is never called; it is the only path combining `loadState` + `loadOf` + `availabilityOf` + `chooseFrom`.
  - `loadOf`, `Load.weeklyProjected`/`weeklyUrgency`/`overshoot` and `pressureOf` are reached only via `chooseFrom` with hand-built `Load`s, never from stored state.
  - `fetchUtilization` (:1458), `refreshAll` (:1560), `ensureFresh` (:1589) and `resolveLabel` (:1674) are untested, including the 429 + `retry-after` → `pollAfter` persistence.
  - The load-then-save race documented at :1233-1240 has no test.
- **Kleis:** all HTTP paths (`fetchSetup` :590, `caBundle` :258, `setupBundle` :661, `revokeId` :164) are exercised only by the env-gated live test. `prepareFor`'s successful derive branch has no offline test; it could use a stub HTTP server. Name-level: `envNameValid` (:542), `proxyAuthority`/`proxyPort` (:180/:191).
- **Sandbox:** `launchStreaming` (:608), `sendLine`, `stderrSoFar`, `hasExited` and `remoteMcpEnv` (:187) have no direct tests. Only `specFor`/`grantsFor`/`portsFor`/`envFor` are exercised.
- **Exec/Kubernetes:**
  - `resourcesFor` (:676) has no test of the "non-object spec.resources falls back to cfg" branch by name; check TaskResourcesTest.
  - `parseInUse` (:1282), the malformed-mark branch, is untested.
  - `holderGraceSeconds` (:1313), `reopenSession` (:2209) and `removeTask` (:2356) are untested.
  - The quota wait loop (:2100) is covered only through the pure `quotaExceeded`.
- **Exec/Backend:** `tryHandOff`, `enterReattachable`/`leaveReattachable` (:98-114), `hostRunScript` (:655), `hostPutHomeFile` (:284) and `killPid` (:596) have no references (ReattachTest may cover them indirectly).
- **Repo checkout:** `prepareCheckoutSource` (`Orchestra/Repo.lean:611`) is covered via `prepareCheckout`. The failure-cleanup path is covered only for "not reachable" (:150); a failure *during* tree build (e.g. a disk error) is not.

### Group B: queue, daemon-restart, store and dispatch tests
_4. Untested behaviour: queue and daemon_
Queue.lean:
- **`claimDecision` auth-wait path** (Queue.lean:1061, `let .use authSource ← ctx.resolveAuth e | continue`). No test sets `resolveAuth`, so neither of these is tested:
  - an entry whose sources are all usage-limited is skipped while the next entry is claimed
  - `Claim.authSource` gets stamped

  `grep resolveAuth|AuthDecision OrchestraTest` finds no `ClaimContext.resolveAuth` use.
- **`cancelDependents`** (Queue.lean:1145): the recursive cascade on an unfinished or failed task is untested. Its recursion only fires for a *pending* dependent that already carries a `taskId` (:1150), which pending entries normally lack, so the cascade is effectively one level deep. A test would pin whether that is intended.
- **`cancelIfStillPending`** (Queue.lean:1138) is tested only through ApiClientTest :389.
- **Startup sweeps:** `cancelStaleConcertEntries` (:1646) and `cancelStaleRunningConcerts` (:1699) are untested. Both run at daemon start (Daemon.lean:501-502).
- **`hasActiveEntryForListener`** (:1073) is untested. It drives listener dedup.
- **`clientEntriesPage`** (:643) is untested; `isClientEntry` is tested elsewhere. **`loadAllConcertRuns`** (:1670) is also untested.
- **`retryEntryFor`** (:1522) is tested only for carrying `resources`, checkout and image (TaskResourcesTest :432, CheckoutTest, ExecutionImageTest). What a retry drops (`taskId`, `slot`, `resolvedAuthSource`, `status := .pending`, `continuesFrom`) is not pinned, unlike `resumeEntryFor`.
- **`resumeInterrupted`** (:1570):
  - The `configPath` branch that computes `sameExecution` by loading another config (:1589-1595) is untested; all fixtures set `configPath := none`.
  - The "undecided on exception, rewrite the file" path (:1613-1618) is untested.
  - The `only :=` parameter is untested.
  - The `recent` horizon boundary (`resumeHorizonSeconds`, :1400) is tested only with a 2020 date against now.
- **`recordInterrupted` failure tolerance** (:1222-1225) is untested.
- **pid and socket helpers** `writePid`, `readPid`, `daemonRunning`, `ownPid` (:1078-1119) are untested. `daemonRunning` inspects process names (:1104).
- **Priorities:** only covered through `pendingCandidates` and `claimOrder` (ParallelQueueTest :208, RebootOrderingTest :373). There is no test that a higher-priority entry blocked only by `parallelSafe` (:1040) is skipped for a lower one in the same repo; only the cross-repo case at ParallelQueueTest :271 exists.
- **Concurrency limits:** the pure `claimDecision` is well covered. The daemon worker pool that applies it (Daemon.lean ~740-900) is not tested at all. That includes the claim lock, the rule that the token is registered before the entry is written `running` (:835-852), and `reapIfAbandoned` and `withdrawPending`.

Daemon.lean (cross-referenced by name; only `isLeftoverStatus` and `fallsBackToResume` are referenced from tests):
- **`handleSocketRequest`** (:83) has no test of any branch:
  - `addTask`
  - `addConcert`, including its parse-error reply
  - `cancel` with and without an id (:148-183), including the "was never running" reply
  - shutdown and hand-off selection (:186-190)
- **Outcome mapping** after a run (:995-1045) is untested: explicit cancel → `.cancelled`, usage limit → `.unfinished` plus `cancelDependents` (:1021), error while cancelled.
- **Reattach and adoption:** `findAdoptions` (:318), `abandonAdoption` (:396), `entrySameExecution` and `sameExecutionAs` (:282, :287), `forgetRunState` (:296), the IO wrapper `isLeftover` (:275) and `warnUnmatchedPins` (:422) are untested. Only the pure decisions are pinned (`adoptionDecision`, `HandOffState`).
- **Shutdown drain and hand-off loop** (:1599-1640, polling with 500 ms, 100 ms and 1 s sleeps) is untested.
- **Retries:** the GitHub token mint retry on reattach (TaskRunner.lean:768-780, 4 attempts, sleeps of 5, 10 and 15 s) is untested and could not be tested quickly without making the sleep injectable. Kubernetes retries (Exec/Kubernetes.lean:1534, :1573, :2359) belong to another group.

### Group C: static review (Resident*, ApiClient, ForkResolve, ConfigApi, Identity, Interactive*, ServerParse, Dashboard, Oidc)
_4. Untested behaviour (this group's libraries)_
**Dashboard.lean (auth and CSRF).** Every auth decision is a `private def`, and no test drives `route` or `serve`:
- `authenticate` (Dashboard.lean:2268) is untested:
  - Bearer password gives the operator.
  - A Bearer client token gives the client.
  - A cookie session gives the operator.
  - An expired session is rejected (`sessionValid` :2253 uses `exp > now`).
  - A revoked session is rejected (:2258).
  - A token held by two clients is refused (ApiClient.lean:251).
- `loginHandler` (:2291) is untested: 400 on a malformed body, 401 on a wrong password, and the Set-Cookie attributes `HttpOnly; SameSite=Strict; Secure` (`cookieHeader` :2280).
- There is no brute-force limit on `/api/login`; only OIDC starts are rate-limited (Oidc.lean:874). This is a design gap, not only a test gap.
- In `route` (:2918):
  - An unauthenticated write returns 401.
  - A write without `application/json` returns 415 (:3018-3020). This is the CSRF lock; only the predicate `isJsonContentType` is tested (DashboardTest:286).
  - PUT/POST/DELETE without credentials, and unsupported methods returning 405, are untested.
  - SSE (`/sse/v1/*`) auth is untested.
  - The client principal rejected by `clientGate` returning 403/404 is untested.
  - A client accessing another client's entry returns 404 via `clientOwns` (:1932); untested.
- `queueForClient` (:1870) is untested:
  - `max_active` gives 429 (`queueLocked` :1845).
  - An `external_id` retry returns 200 with the existing entry, even when the policy has since been tightened.
  - A failed `resolve_fork` gives 409.
  - The `checkoutRefusal?` path.
- `cancelForClient` (:1922) is untested: pending entries are withdrawn and running ones cancelled.
- Proposal: a test that starts `Dashboard.serve` on port 0 with a temp data dir and curls it. This would cover all of the above in about 10 cases.
- `Secret.lookupPassword` precedence (flag, then env, then file, with blank ignored; Secret.lean:45) and `resolvePassword`'s chmod (:61) are untested. If `ServeConfig.password` were ever `""`, then `Bearer ` (empty) would equal it in `constantTimeEq` (:2272). This is only reachable by direct construction, but there is no guard and no test.

**Oidc.lean.** These are untested:
- `resolveSettings` (:459): flag/env precedence and `ORCHESTRA_OIDC_CLIENT_SECRET_FILE`.
- `exchangeCode` / `redeem` (:624, :731).
- `fetchProvider` (:518).
- `isProxyAddress` (:801), only indirectly through `clientKey`.
- The success-cache expiry after `discoveryTtlSeconds` (:830). Only the failure TTL is tested (OidcTest:507).
- `Runtime.allowStart` (:874).
- `oidcCallbackHandler` (Dashboard.lean:2387): a state cookie that does not match the query `state` must be refused (:2398), a provider `error` maps to "denied", and the allowlist refusal. This is the login-CSRF defence and it is untested end to end.

**Server.lean (MCP):**
- The wrong-token hang-up is covered elsewhere (KubernetesTest:850).
- The hand-off path is untested: `beginHandOff`, `toolCallsInFlight`, `handOffReply` (Server.lean:177-186, :1232-1240), where tool calls after a hand-off are refused and the in-flight count is tracked.
- `evalToolCall` denial of kleis-replaced tools (:874-887): KleisTest:128 builds such a state; I did not verify that it asserts the denial.
- `allowedTools` enforcement inside `evalToolCall` for a tool that is not granted (for example `merge_pr` when it is not allowed): grep shows MergePrTest/LabelIssueTest set `allowedTools`, so it is probably covered there (other group).

**ApiClient.lean.** These are untested:
- `loadClient` / `loadAllClients` (:202, :215): reading `clients/*.json` with secrets.json, and skipping broken files.
- `forResident` (:233).
- `authenticate` (:247), including the shared-token refusal.

**Identity.lean:** `loadIdentity`'s resident block errors (:377) are covered. The path helpers (`identityDir`, `agentsFile`, `identityDataDir`, `memoryDir`, :338-356) are only reached indirectly. Low risk.

**Interactive.lean:**
- `Manager.reap` (:2102) is untested: idle timeout closes ordinary sessions, a resident goes warm then cold after `process_idle_seconds`/`pod_idle_seconds`, a resident turn is abandoned after `turn_timeout_seconds`, and a dead process puts the session to sleep.
- `Manager.tickResidents` (:1930) and the predicate above it (:1922-1928) are untested: paused/failures/retryAfter/maxTurnsPerHour gating.
- `Manager.refreshResidents` (:1881) is untested: a removed resident is no longer delivered to.
- `Manager.closeAll` (:2173) is untested.
- `Creds.processExpires` (:84) is untested.
- `Store.loadResidentSession(s)` (Interactive/Store.lean:429, :438) are only indirect.
- Of the session-manager happy path, only the refusal branches are tested (a real agent is needed for the rest). A fake backend `Exec.Session` (as ResidentTokenTest:130 does) would allow testing send/interrupt/end without claude.

### Group D: static review (Listener*, GitHub*, MergePr, CreateRepository, LabelIssue, Stream*, WorkflowParser, Project*, TaxisLabels, Goal, ClaudeAuthEnv, Examples, harness)
_4. Gaps in the library modules for this group (verified by grep over OrchestraTest/; script /tmp/scripts/d_untested.py)_
**Listener.lean**
- `pollSource` (1524, about 500 lines) has no test at all. Untested inside it:
  - The authorization filter: `effectiveAllowed`/`isAuthorized` (1091-1097). An empty list means *everyone*, and the login comparison is case-sensitive, so `["Alice"]` does not match `alice`. These are private and nothing references them.
  - Trigger matching (1556, 1610, 1645). On `github-comments` an empty trigger can never match: `body.splitOn ""` has length 1.
  - Skipping PRs on the issues endpoint (1542).
  - The first-run `lastChecked` empty → no events (1629).
  - eventId construction and dedupe on `processedIds`.
  - Fix: extract pure `issueEventsOf (items : Array Json) ...` / `commentEventOf` and test them.
- `classifyReview` (1405), `withAttachedPRs` (1440) and `latestReviewRequestsChanges` are network-bound. Only `dispositionOf`/`splitForDispatch` are tested.
- `renderDecision` (1169) is the log text and is untested. `residentFeedListeners` (769) and `ListenerState.ofRow?` (712) are covered only indirectly.

**Config.lean**
- `AppConfig` FromJson (1548-1599) is lenient about several blocks: `taxis` (1583), `queue` (1584), `execution` (1585), `interactive` (1586), `additional_sandbox_paths` (1582), `plugin_dirs`, `installation_id` and the flat token fields are `|>.toOption |>.getD`. A malformed block silently becomes the defaults. For example `"queue": {"parallel": "4"}` gives parallel=1, since QueueConfig fields are also lenient (1183-1190). No test pins either the lenient behaviour or a rejection, while the strict blocks (`agents`, `residents`, `kleis`, `github.pats`) have tests only for pats/agents/kleis. Untested: a malformed `residents` block, `"github_app"` missing (the hard error), and a missing `app_id`.
- `InteractiveConfig` (1207: `max_sessions`, `idle_timeout_seconds`, and the zero value allowed) has no test. `reattach_after_restart` (1187) is not parsed in any test. The `max 1` clamp for `parallel: 0` is untested (ParallelQueueTest.lean:238 checks only 4).
- `loadSecrets` (1670-1684) is untested: missing file, non-object JSON, non-string value. So are `loadJsonFileWithSecrets` (1691), the `{{key}}` substitution, `expandHome` (~1652, including the `HOME` unset error) and `loadSystemPrompt`/`loadPrependPrompt` (1715/1727).
- Nothing in OrchestraTest names `parseKleisNarrow?` (535), `parseKleisSpec?` (547), `parseKleisTokenRef?` (557), `parseExecutionImage?` (572), `parseTaskResources?` (599) or `parseRepoPair?` (108). They may be reached through Task FromJson in other groups' tests (ExecutionImage, Kleis, TaskResources, RepolessTask); confirm there.
- `resolveAuthEnv` throw paths (TaskRunner.lean:520-530): with multiple sources and no default, and with an unresolved pool. Only the legacy branch is tested here; UsageLimitTest covers label resolution.

**StreamFormat.lean**
- `format` (333) and `formatEvent` (367), the human log rendering including `truncate` at 150 (l.9), are not referenced by any test. `extractStringField` (192, a string-level JSON scan) has no test either.

**Workflow.lean / WorkflowParser.lean**
- Execution has no tests: `evalCond` (292), `runStep`/`runAction`/`execTask`/`execWrite` (319-433), `for` loops over step outputs, `flow exit`, `write_to` variables. Only parsing is tested.
- `toConcert` (435) and `withListenerImage` (253) are each referenced once outside this group. `renderPlaceholders`/`placeholderNames` (176/199) are covered only through `parseYamlFor`. `parseTemplate` (WorkflowParser.lean:327) has no test.

**GitHub.lean**
- Every network function is untested, which is expected. Untested pure or near-pure logic worth extracting:
  - `probeWriteAccessRetrying` retry/backoff (355-366, sleeps).
  - `forkRepo` polling (461-508, `IO.sleep 1000` at 505).
  - `createRepoInOrg` (551) request-body building.
  - The JWT claims in `createJWT` (178).
  - `getInstallationId?`/`orgInstallation` (240/376) selection logic.


## 5. Flaky patterns

### Harness (TestM.lean / TestDriver.lean)

- **TestM.lean:247**: `let (_, state) ← (test.run cfg).run {}` has no `try/catch`. Any exception kills the remaining suite with no summary line and no name of the test that threw. Exceptions can come from an unreachable PostgreSQL in `withTempData` (`execOn` throws, l.103-108), a taxis HTTP error, or a missing `examples/` file read with `IO.FS.readFile`. Wrap each test in `try ... catch e => fail s!"threw: {e}"`.
- **TestM.lean:258**: a test with 0 assertions and no `skip` prints `✓ name (0 assertions)` and counts as passed. Report 0-assertion tests as a warning, or count them as failures.
- **TestM.lean:223-232**: `runTests` loads the developer's real config (`loadAppConfig none` → `Dirs.configBase/config.json`, which also reads the real `secrets.json` via `loadSecrets`, Config.lean:1701-1706). No test reads the `ReaderT` config: `grep` finds no `read`/`readThe` in OrchestraTest/. So this only does environment-dependent I/O and prints warnings. Drop it and pass a default `AppConfig`, or load a fixture.
- **TestM.lean:235**: tests run in registry order, which is module-initializer order (the import order in OrchestraTest.lean), sequentially, with no isolation of global refs. Order dependence is therefore possible (see 5).
- **TestM.lean:166-171**: `ensureTestTaxisConfigured` sets the global `Taxis.configRef` and never restores it. After the first taxis-gated test, every later test that touches `Taxis.*` talks to the real instance.
- **TestM.lean:59-66**: `assertEqual` needs `DecidableEq`, which pushes tests into `assert (a == b)` with hand-made messages and weaker diagnostics (ProjectMetaTest.lean:22-26 says so; WorkflowParserTest.lean:75,114-116). Add a `BEq`+`Repr` variant.
- TestDriver.lean: `IO.Process.exit` is used deliberately because MCP sockets leak. That is fine, but it hides leaked fibers and sockets.

### Group A: Usage, Kubernetes (+Live), Kleis (+Spec, +Live), Exec, ExecutionImage, Checkout
_5. Flaky patterns_
- **Fixed ports:** `KubernetesTest.theServerListensInsideTheRangeItWasGiven` binds 39120-39129 and 39130-39131 (:893-902). If another process, or a parallel run of the suite, holds a port there, the 2-wide range runs out and `Server.start` throws. `runTests` has no try/catch around a test (`OrchestraTest/TestM.lean:229`), so the throw aborts the whole run instead of failing one test. Fix: pick a range from an ephemeral probe, or tolerate exhaustion.
- **Unbounded blocking:** `ask` (KubernetesTest :827-839) awaits `connect` and `recv?` with no timeout. The same applies to `ExecTest` :195 (`out.getLine` on a child) and `KubernetesTest` :688 and :747 (a pipe read, then `wait`). A regression hangs the suite rather than failing it.
- **Shared global state:**
  - `Server.start` goes through the module-level `reservedPortsRef` (`Orchestra/Server.lean:158`).
  - `withTempData` swaps the global `Dirs.dataBaseOverride` and `Store` URL override. This is safe only because tests run sequentially.
  - `Store`'s `initialized` set grows by one URL per case and is never pruned.
  - `AgentDef.claude.setupMcp` (`ExecTest` :211) writes a real file into this machine's `/tmp`. Cleanup happens before the assertions, but not if `readFile` throws.
- **Global /tmp sentinel:** `KubernetesTest.anEnvironmentValueCannotEndItsOwnAssignment` (:752) asserts `/tmp/orchestra-pwned` does not exist. A leftover from an earlier failing run, or any other process creating it, fails the test spuriously. Use a per-run path inside `dir`.
- **Temp dirs not cleaned:**
  - `KleisTest.config_theIssuerCredentialMayComeFromAFile` (:189) calls `IO.FS.createTempDir` and never removes it.
  - `KubernetesTest` :277-284, :506-512, :679-690, :714-728 and :739-749 remove their dirs inline, not in `finally`, so a throw leaks them. :512 removes only `dir.parent`, which is fine.
  - KubernetesLiveTest `cleanup root` is never in a `finally` (:122, :139, :174, :197-198, :228, :267, :287). An `openSession` or `runStep` throw leaks both the local dir and, worse, the **pod** (no `session.close`).
- **Developer git config leaks into fixtures:** CheckoutTest's `git` helper (:27-35) pins user, email and signing, but still reads `~/.gitconfig` and the system config. For example, `core.hooksPath` with commit hooks, `init.templateDir`, or `transfer.fsckObjects` can change behaviour. `Repo.prepareCheckout`'s own git calls inherit the same config. Fix: set `GIT_CONFIG_GLOBAL=/dev/null` and `GIT_CONFIG_NOSYSTEM=1` in the helper's `env`.
- **Spawn exit codes ignored:** KleisSpecTest `run` (:335-336, for `ln -s`) and CheckoutTest :248 ignore `ln`'s exit code. If `ln` is missing or fails, the later assertions fail with misleading messages rather than "fixture setup failed".
- **Probably vacuous live assertion:** `KubernetesLiveTest.cancellingTheAgentLeavesThePodUsable` (:259-266) checks that the output does not contain `"=<no value>"`. kubectl's `jsonpath` prints an empty string for a missing `deletionTimestamp` (`<no value>` is go-template output), so a still-running pod prints `name=` and passes. Unverified without a cluster, but likely: the check should be `!listed.endsWith "="` per item, or use `-o json` and parse it.
- **Live tests reuse fixed names:** `live-cancel`/`live-evicted` labels (:240, :261, :276) are fixed. Concurrent live runs in one namespace would see each other's pods, and the selector at :261 could match another run's pod.
- **Fixture fallback hides config errors:** `KubernetesTest.config` (:31-34), `ExecutionImageTest.cluster` (:240-247) and `strict` (:300-308) silently fall back to `{image := "unparsed"}` when parsing fails. Every test still fails, but with confusing messages; failing loudly in the fixture would be clearer.
- No sleeps or wall-clock dependence in group A tests. Usage tests use fixed epochs; Usage's `nowEpoch` is only reached in `markLimited`/`markOk`/`selectSource`, which are untested.

### Group B: queue, daemon-restart, store and dispatch tests
_5. Flaky patterns_
- **Fixed sleeps used to wait for processes (ReattachTest):**
  - :115 waits 300 ms for the FIFO writers before asserting `running`.
  - :129, :414, :579 and :585 wait 300 ms for "the run is up" before kill or status.
  - :419 and :590 wait 300 ms for the wrapper to die after `kill -9`.
  - :401 waits 500 ms for the run to finish.
  - :205-207 wait 300 and 500 ms for the server to stop and the request to be queued in the relay.
  - :615 waits 1000 ms for the one-shot server to be gone.
  - :625 waits 2500 ms, which must exceed the relay writer's `read -t 1` (Spec.lean:256).

  On a loaded CI runner (the parent noted a concurrent build) these can lose the race. For example, at :419 a status taken before the kernel reaps the processes returns `running` rather than `exited 255`. Replace them with polling helpers such as `waitUntil (status matches …) 5000ms`.
- **Timing assertions:**
  - ReattachTest :138 (`took < 10000`) and :426 (`< 5000`) are generous but still wall-time dependent.
  - ReattachTest :182 `lineWithin` races a reader thread against a timer. When the timer wins, the dedicated reader thread stays blocked on `getLine` forever, and every call leaks one OS thread.
- **Fixed ports and port reuse:**
  - ReattachTest :224 and :228 use the fixed range 47811-47813, which collides with a dev daemon's MCP ports if one is running. If all three are busy, `Server.start` throws, and `runTests` has no try/catch around a test (TestM.lean:241), so one exception aborts the whole suite.
  - ReattachTest :208 and :616 re-bind the exact same port after stopping the previous listener. That depends on the old socket having been released. At :616 the `oneShotServer` listening socket (:445-453) is never closed explicitly, so the re-bind relies on finalisation and the 1 s sleep at :615.
- **Global state:**
  - ReattachTest :227 and :232 mutate `Server.reservedPortsRef` (Server.lean:158). It is released on the success path only; a thrown error leaves port reserved for the rest of the run.
  - `Dirs.dataBaseOverride` and `Store` URL override are process-global (TestM.lean:120-126). They are safe only because tests run sequentially.
  - `uniqueToken` shares a process-wide counter (Config.lean:12).
- **Wall clock:**
  - RestartResumeTest :201-202 mixes `Usage.nowEpoch` with `date`-produced `createdAt`. That is fine unless the test straddles a clock jump.
  - ParallelQueueTest :454 `uniqueToken_sortsChronologically` fails on a host with more than about 116 days of uptime only if the 16-digit nano field wraps between calls (Config.lean:39-46). Very unlikely.
- **PID assumption:** ReattachTest :438 treats PID 999999 as dead. `pid_max` can be 4194304, so it could be a live process. Use a PID of a process the test itself spawned and reaped.
- **Leaked temp dirs and processes:**
  - ReattachTest `stageRunner` (:41) calls `IO.FS.createTempDir` and never removes it: one leftover directory per call, 12 or more per run.
  - The relay script's `mktemp -d` (Spec.lean:245) is cleaned by its EXIT trap. The tests end the relay with `relay.kill` (SIGKILL; :218, :494, :633), so the trap never runs: the directory leaks and the relay's background subshells (`cat <&4`, reader loops) are orphaned.
  - The runner's stdin holder runs `sleep 3600` (Runner.lean:169). `stop_holder` kills the holder shell but not its `sleep` child, so each stdin run (ReattachTest :103 and :569 per shell) can leave a `sleep 3600` orphan.
  - RepolessTaskTest :237 and :259 call `removeDirAll` outside any `finally`, so a thrown error leaks `/tmp/orchestra-workspace-test-*`.
  - `withTempData` cleans up properly.
- **Order dependence:** none found in this group. Every PG test uses its own schema, and the pure tests share nothing.

### Group C: static review (Resident*, ApiClient, ForkResolve, ConfigApi, Identity, Interactive*, ServerParse, Dashboard, Oidc)
_5. Flaky patterns_
- **Fixed "closed" port assumption:** `http://127.0.0.1:9` is used as "nobody listens" in ResidentTokenTest:263, ResidentReviewTest:139, :199, :275. It fails if port 9 (discard) is open on the host or CI image, or if a firewall drops instead of refusing (curl then waits for its timeout). Use a port obtained by binding and closing a socket, or an injectable HTTP function.
- **Port reuse race:** ServerParseTest:26-31, :40-46, :63-69 release a port and then rebind exactly that port. Another process on the machine (for example the parallel build mentioned, or another suite) can take it in between, which gives a false failure. The window is low but real.
- **Wall clock:**
  - ResidentTest:318 computes `Resident.today "UTC"` and then `mgr.deliver` computes its own day. A run that crosses UTC midnight flakes (the budget lands on the wrong day).
  - ResidentTokenTest:205-219 uses `Usage.nowEpoch`. Stamps at now-7200 and now-10 are safe.
  - ResidentReviewTest:206-208 sets `retryAfter := now - 1`. Safe.
  - ResidentFeedTest:344-345 hard-codes `2099-01-01` and `2000-01-01`. Fine until 2099.
- **Global mutable state:**
  - `ConfigApiTest.withTempStores` (:42-44) resets the listener, role and skill overrides to `none` instead of restoring the previous value, unlike every other helper (for example IdentityTest:21-25). It is harmless today because nothing nests, but it is the pattern TestM.lean:128-131 warns against.
  - All dir overrides (`Identity.identitiesDirOverride`, `Listener.listenersConfigDirOverride`, `Dirs.dataBaseOverride`, `Store.urlOverride`, `Taxis.configRef`) are process globals. Tests are safe only because the runner is sequential. Any move to parallel test execution breaks them.
  - `Server.reservedPortsRef`, `handOffRef` and `inFlightRef` (Server.lean:158-172) are global. No test in this group sets `handOffRef`, but a test that calls `beginHandOff` would poison every later MCP test.
- **Hash-map ordering:** none found in assertions. Ordered lists come from SQL ORDER BY (InteractiveStoreTest:92) or arrays.
- **Temp dirs left behind:** helpers remove their dirs in `finally`. If `withTempData`'s cleanup fails, the schema is left (best-effort, TestM.lean:135-136). `Secret`/env-file tests clean up. No leak found except on crash.
- **External tools:**
  - `stat -c %a` (ResidentTokenTest:109) is GNU coreutils only and fails on macOS/BSD.
  - The `/bin/sh` and `openssl` spawns in InteractiveSessionTest go through `createJWT`, and the tests' error expectations depend on openssl's messages. `aFailedStartDoesNotNameTheDaemonsFilesystem` (:242) passes vacuously if the failure comes from somewhere else, for example a missing `openssl` binary ("could not execute").
- **Concurrency:** ResidentReviewTest:236 rethrows a task error with `throw e` (:244). Under the harness that aborts the entire suite instead of failing the one test (TestM.lean:236 has no catch). The same applies to any test helper that throws outside a `try`, for example all `withTempData` calls when PostgreSQL is down: the first PG test aborts the suite with no summary.
- **Order dependence:** none found within this group. Every test sets up its own schema or dirs.
- **`zulipFeedEndToEnd`:** live network. It is gated, but when enabled it depends on a real Zulip DM (`ORCHESTRA_E2E_EXPECT_DM`) and on a long poll returning within 130 s.

### Group D: static review (Listener*, GitHub*, MergePr, CreateRepository, LabelIssue, Stream*, WorkflowParser, Project*, TaxisLabels, Goal, ClaudeAuthEnv, Examples, harness)
_5. Flaky and environment-dependent patterns_
- **cwd dependence**: WorkflowParserTest.lean:10,193,223 and ProjectRoleTest.lean:82,94,333 call `IO.FS.readFile "examples/..."` without a guard. Run from any directory other than the package root, these throw and, per harness issue l.247, **abort the whole suite**. ExamplesTest.lean:22-28 handles a missing directory gracefully and is the pattern to copy.
- **Cleanup not in `finally`**:
  - ProjectClaimTest.lean:40,53,73,101,125,140 and ProjectToolsTest.lean:222,233,248,265,287,311,326,345,367,384 call `cleanup` after the actions instead of in `try/finally`. A throw leaks taxis projects and issues on the shared instance (and aborts the suite).
  - ProjectRoleTest.lean:18-30 `withTempHome` never deletes `/tmp/orchestra-role-test-*`, and it resets overrides to `none` instead of the previous value (contrast with `withTempData`, TestM.lean:132-140).
  - ExamplesTest.lean:87/107 sets `identitiesDirOverride` and restores it outside `finally`.
- **Shared global state**: `Taxis.configRef` is set by the first gated test and never cleared (TestM.lean:169), so later tests change behaviour depending on whether the env vars are set (order dependence).
- **Real taxis**: the tests use fixed names ("test", "test-project"; ProjectClaimTest.lean:16, ProjectToolsTest.lean:18). They are unique by id, so concurrent runs are safe, but a crash leaves garbage that is hard to attribute. Put the label or a timestamp in the name.
- **Machine-dependent input**: ExamplesTest.lean:76-107 reads the developer's real `secrets.json` and accepts two outcomes. It is not flaky, but its result depends on the machine.
- No fixed sleeps, ports, setenv or wall-clock assertions in this group. ListenerRateLimitTest pins `now` (l.22), which is good.


## 6. Proposed independent PRs

| # | Scope | Risk |
|---|---|---|
| 1 | **Harness hardening.** Wrap each `test.run` in try/catch and report the exception as a failure of that test (TestM.lean:247). Warn on (or fail) tests with 0 assertions (:258). Stop loading the real `~/.agent/config.json` (or use an empty config by default, since no test reads it). Restore `Taxis.configRef` after gated tests. Add a `BEq`-based `assertEqual`. | Low. It may surface currently hidden 0-assertion tests. |
| 2 | **ReattachTest de-flaking.** Replace the fixed `IO.sleep`s (ReattachTest.lean:115-625) with poll-until-condition with a deadline. Use OS-assigned ports instead of 47811-47813. Kill and clean up the `sleep 3600` children and temp dirs in `finally`. | Medium. These are the most timing-sensitive tests, and the change should also cut about 5 s. |
| 3 | **Ephemeral ports everywhere.** KubernetesTest 39120-39131, ServerParseTest:26-69 (release then rebind) and the `127.0.0.1:9` "nobody listens" assumption: bind to port 0 and hold the listener. | Low |
| 4 | **Dashboard/OIDC auth tests.** Drive `Dashboard.route` with no cookie, a bad cookie, a bad content type (415), a bad OIDC state, and `queueForClient` limits. Also the MCP hand-off refusal. | Low risk, high value. |
| 5 | **Listener `pollSource` tests.** Use a stubbed GitHub fetch for author allow-lists (the empty-list and case-sensitivity semantics) and for dedup. | Low. It may need a small seam for injecting the fetch. |
| 6 | **Queue/daemon behaviour tests.** The usage-limited wait in `claimDecision`, `cancelDependents`, retry construction, the `resumeInterrupted` error paths, `handleSocketRequest`, and `findAdoptions`. | Medium. Some of these need fakes for the runner. |
| 7 | **Config error-path tests.** Malformed `queue`/`kleis`/auth blocks (pin whether they fall back to defaults or error), `parseTaskMode`, `parseSpanSeconds`, `GitHubAuth.matchScore`, `loadSecrets`. | Low |
| 8 | **Remove or merge useless and redundant tests.** The two KubernetesTest tests that don't touch Kubernetes (:448, :640). The tautological `ConfigApiTest:403` and `ForkResolveTest:142` (its guard can't fire because `resolveForkWith` swallows the exception, GitHub.lean:630). The triplicated `publicPaths` checks (ConfigApiTest:515, DashboardTest:238, :251). The constant migration-list pins (ResidentTest:427, ResidentTokenTest:281, ResidentReviewTest:282, TaskResourcesTest:473). Rewrite `markOk_retiresOnlyWhatTheRunDisproves` to call `markOk`. | Low |
| 9 | **Loosen over-specific assertions.** Exact argv arrays (ReattachTest:304, KubernetesTest), exact error and reply strings, and `Json.compress` substring checks become checks on parsed JSON fields, argument sets or contains-key-fact. | Low. Each change is local. |
| 10 | **Hermeticity.** Resolve `examples/` relative to the source tree rather than the cwd (WorkflowParserTest, ProjectRoleTest). Replace GNU-only `stat -c` (ResidentTokenTest:109). Check the exit codes of fixture `ln`/`git` calls (KleisSpecTest:335, CheckoutTest:248). Remove the `createTempDir` leaks (KleisTest:189 and others). Freeze the clock in the date-sensitive test (ResidentTest:318). Move taxis cleanup into `finally`. | Low |
| 11 | **Offline Kleis HTTP tests.** Use a stub HTTP server for `fetchSetup`/`caBundle`/`setupBundle`/`revokeId` and the successful-derive branch of `prepareFor`. | Medium (needs a small stub server helper, which could be shared with PRs 4 and 5). |
| 12 | **Speed.** Share one migrated template schema and `CREATE SCHEMA ... ` by cloning it, or run the migrations once and `TRUNCATE` between tests, for the roughly 150 PostgreSQL tests. Build CheckoutTest's bare-repo fixture once and copy it per test. | Medium |
| 13 | **Make the run helper's 10 s wait end early** (`Orchestra/Exec/Runner.lean:140`). Stop the wait at once when the `starter` is dead, or make the wait budget a parameter. Use a short budget in `ReattachTest.aStartThatIsStillGoingIsNotTakenOver`. | Low. It is one shell loop; it removes 20.75 s, 17% of the suite. |
| 14 | **De-flake the port-release tests** (`ServerParseTest.lean:25,39,63`). Retry the rebind for up to about 1 s, because libuv closes the socket asynchronously. These failed 2 of 1104 tests in the measured run. | Low |
