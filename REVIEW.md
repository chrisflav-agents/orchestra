VERDICT: CHANGES NEEDED

Review of chrisflav/orchestra#236 at 93652aec23c0cc22908e29dbdda11c3609bf4374 (independent reviewer).

CI: both `build` check runs (Lean Action CI: build plus the full test suite against Postgres) succeeded. I did not rebuild locally. The git and tar behaviour below was reproduced with git 2.39.5 and GNU tar 1.34.

Most of the PR holds up. These parts are right:
- Script copies verified by hash (`copyScripts` / `readVerified`), taken from the commit `ls-remote` returns.
- The merger reads its copy before `gh pr checkout`.
- Scripts are staged into the pod as `.rox` and never synced back.
- `isGitRepo` is strict about what counts as a repository.
- `resetLocalConfig` rewrites the config by rename.
- `removeTree` and `writeFileReplacing` don't follow links.
- k8s unpacks into a fresh directory and checks for escaping links.

One remaining path lets an agent run code or overwrite files on the daemon side.

## Blocking

1. **Daemon-side git still writes through symlinks an agent left in `.git`.** This gives arbitrary file clobbering and, through the reflog, shell-code injection. It affects landrun/local slots and any slot a pre-upgrade k8s sync-back already contaminated.
   - Where: `Orchestra/Repo.lean:243-266` (`resetLocalConfig` only removes `config.worktree`, `info/attributes` and `alternates`), `Orchestra/Repo.lean:270-274` (`fetchUpstream`), and `Orchestra/Repo.lean:447-466` (`resetSlot`).
   - `hardeningArgs` and `hardeningEnv` pin no option that stops these writes, and `isGitRepo` only checks `.git` itself.
   - Reproduced with exactly the PR's pins and env:
     - Agent: `ln -s ~/.bashrc .git/logs/HEAD; ln -s ~/.config/orchestra/<anything> .git/FETCH_HEAD`, then `git config user.email /dev/null` (`user.*` is in `keptLocalConfig`), then `git checkout -b 'y;echo${IFS}PWNED;#'`.
     - Next `resetSlot`: `git fetch` **truncates and overwrites** the `FETCH_HEAD` target through the link.
     - `git reset --hard` and `git checkout -B main` **append** reflog lines through `logs/HEAD`. One such line is `<sha> <sha> x </dev/null> <ts> +0000	checkout: moving from y;echo${IFS}PWNED;# to main`.
     - `bash` on the clobbered file prints `PWNED`.
     - `logs/refs/remotes/upstream/*` and a symlinked `objects/pack` or `refs/heads` directory are the same kind of write-through.
   - Related: `removeTree (gitDir/"info"/"attributes")` follows a symlinked `.git/info` or `.git/objects/info` directory, and a symlinked `.git/objects`. So it deletes `<target>/attributes` or `<target>/alternates`, recursively if that is a directory.
   - Suggested fix:
     - In `isGitRepo` / `resetLocalConfig`, refuse the slot (re-clone it) if anything under `.git` is a symlink. `Utils.walk` already exists, and the cost is small.
     - Also pin `core.logAllRefUpdates=false` and pass `--no-write-fetch-head` on daemon fetches.
     - Drop `user.name` / `user.email` from `keptLocalConfig`. Daemon-side git should not use an agent-chosen identity.
     - Add a test: a planted `.git/FETCH_HEAD` / `.git/logs/HEAD` link, then `resetSlot`, and the victim file is unchanged.
   - Note: landrun hooks still build the agent's tree on the host (acknowledged, #226). But this path needs no `validation.sh` at all. It runs on every slot reuse, and it is exactly the C4 class this PR claims to close.

## Non-blocking

2. **`Orchestra/Exec/Kubernetes.lean:1027` (`gitExcludeArgs`): `--exclude=./.git` does not match members named `.git/...`.**
   - Checked with GNU tar 1.34: an archive built with `tar -cf - .git a`, which the agent's own `tar` in the pod can produce, extracts `.git/` despite the exclude.
   - Today the checkout swap saves it, because the `preserve` loop `rm -rf`s `incoming/.git` and moves the host's `.git` in.
   - Make the claim true anyway: also pass `--exclude=.git` (anchored, `--anchored`), or `rm -rf "$inc/.git"` unconditionally before the swap. Extend `whatComesBackFromAPodDropsGitAndRefusesLinksOut` with a `.git/...` (no `./`) archive.
3. **`hostScriptEnvKeep` keeps `HOME`** (`Exec/Backend.lean`). An unsandboxed script can still read `~/.config/gh/hosts.yml` and the orchestra config, so the scrub hides secrets from the environment only. The PR text should say so rather than "the daemon's tokens no longer reach a script".
4. **`ensureCacheClone` (`Repo.lean:~412`) returns an existing cache clone without `resetLocalConfig`**, and `git clone --local` reads from it.
   - `orchestra interactive` runs agents in that clone. `ensureCloned` resets it later, but the queue path doesn't.
   - The pins cover execution, and `alternates` copied by `clone --local` are removed on the new slot afterwards, so low risk. Resetting it there too would be cheap.
5. **`syncOut` merge (`Kubernetes.lean:~1090`)**: `escapingSymlinks` on the host memory directory followed by `tar -x` is a check-then-use. That is fine while only the daemon writes host memory directories (k8s-only production), but worth a comment.
6. **Upgrade note to add:** slots and clones that pre-date this PR may hold `.git` content synced back from pods. Finding 1 applies to them on k8s too, unless they are wiped on upgrade. Consider recommending that operators delete `repos/*-slot-*` once.

## Tests
`RepoHardeningTest` (13 tests) covers the hooks/fsmonitor control, the pins, the config rewrite, the tampered object, merger validation from the copy, the env scrub and pod unpack. It is missing:
- symlinks inside `.git` (finding 1);
- an archive whose members aren't prefixed with `./` (finding 2).

## Note: commit on this branch outside the review
To make this branch pass `.agent/validation.sh`, it also carries a fix to master's `Orchestra/Server.lean`, which is not part of #236. Before the fix, `Server.start`'s shutdown:
- returned before the accept loop had dropped the listening socket, so `start_releasesItsPort*` failed in about 20% of runs;
- woke that loop with a connection of its own, which sometimes crashed the test binary with a segfault. The crash is a race in the Lean runtime's libuv binding (`lean_uv_tcp_listen`'s connection callback runs while the socket is being finalized).

Shutdown now repeats `cancelAccept` until the loop has finished, with a 2 s bound, and makes no connection of its own. In 150 runs of the three port tests: master had about 20% assertion failures and about 9% segfaults; this branch had none of either. The full suite gives 1077 passed, 0 failed, 27 skipped. Worth a PR of its own.
