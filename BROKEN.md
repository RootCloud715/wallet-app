# What broke (and how I fixed it)

A log of real problems I hit while building and testing this project. Newest first. Each entry has the symptom, how I found the cause, the fix, and what I learned. Failures are more useful to me than successes, so they are all kept here, including wrong guesses.

---

## 2026-12-18: Running pytest on Postgres failed three different ways before it passed

- **Symptom 1:** `TEST_DATABASE_URL=... pytest -q` gave `2 passed, 23 errors` after 37 seconds, ending in `RuntimeError: database not reachable after 30 tries: ... server closed the connection unexpectedly`. The two passing tests never touch the database. The 37 seconds is the app's 30 retries waiting for a database that never answered.
- **How I found the cause:** `docker compose exec db pg_isready` said the database was accepting connections, so Postgres was fine and the route to it was not. `docker compose ps` showed the `db` service with only `5432/tcp` (not published) while the `app` service showed `0.0.0.0:5432->5432/tcp`. `git diff docker-compose.yml` showed that I had added my `127.0.0.1:5432:5432` line under `app`, not `db`. Docker was forwarding port 5432 to the app container, where nothing listens, so connections were accepted and then dropped.
- **Fix:** removed the line from `app` and put it on `db`, then `docker compose up -d --force-recreate`. After that `docker compose ps` showed `127.0.0.1:5432->5432/tcp` on `db` and only port 8000 on `app`. The mapping is for local testing only, so it stays out of the committed Compose file.
- **Symptom 2:** the suite passed once on a fresh `wallet_test`, then every later run gave `15 failed, 10 passed` in about 5.6 seconds. The first failure was `assert 409 == 201` registering `user_1`.
- **Cause:** the test users are named `user_1`, `user_2` and so on, and Postgres kept them from the previous run. SQLite never showed this because each run used a fresh temp file.
- **Fix:** `Base.metadata.drop_all(engine)` in `tests/conftest.py`, placed after the safety guard so it can only run on a database whose name ends in `_test`. Three runs in a row then gave `25 passed`.
- **Symptom 3:** `password authentication failed for user "wallet_user"` right after adding that fix. I had typed a placeholder password in the URL. It looked like a `drop_all` bug for a minute, but the error message said otherwise. Reading the password from `.env` in the command fixed it.
- **Also found while reviewing `git diff` before committing:** a leftover `print("DEBUG", ...)` in `tests/test_wallet.py`, and two lines of dead code after `return _make` in `tests/conftest.py`. Both came from earlier debugging and were removed.
- **Lesson:** when a connection fails but the database reports healthy, check the path to it (published ports and which service owns them) before the database. A shared test database needs a reset between runs, and the reset needs a guard. Read the first real error line, not the SQLAlchemy help link. Review the full diff before every commit.


---

## 2026-12-05: CI failed with `TypeError: get_logger()` while the same tests passed locally

- **Symptom:** a documentation-only pull request (BROKEN.md and an image) failed CI. `Run pytest` ended with `23 failed` in 3.43 seconds and `TypeError: get_logger() takes 1 positional argument but 3 positional arguments (and 1 keyword-only argument) were given`, raised at `fastapi/telemetry/_asgi.py:332`. In WSL the same suite gave `23 passed`.
- **How I found the cause:** the pull request changed no code, so the environment had to differ. CI showed 2 warnings and my venv showed 1. The traceback was inside FastAPI's own telemetry code. CI's `pip install` line showed `opentelemetry-api` 1.46.0, and a fresh venv built five days later got 1.46.1 and passed all 23 tests.
- **Proof:** in that fresh venv, `pip install opentelemetry-api==1.46.0` made all 23 tests fail with the same `TypeError`, and restoring 1.46.1 made them pass. That reproduced it on Python 3.12, so CI's Python 3.13 was not the cause.
- **Root cause:** `fastapi==0.162.0` declares `opentelemetry-api>=1.44.0`, and my `requirements.txt` did not pin it. CI installs the newest allowed version on every run, so an upstream release changed my build without any change in my repo.
- **Fix:** pinned `starlette==1.10.0` and `opentelemetry-api==1.46.1` in `requirements.txt`, the versions that passed 23 out of 23. After that the pull request checks went green.
- **Lesson:** pinning the packages I name is not enough, because their dependencies float. The ruleset did its job: the failing check blocked the merge. A re-run that turns green does not mean the problem is gone.

---

## 2026-11-30: Broken workflow drill (deliberate, three breaks in CI)

This was a drill. I broke `.github/workflows/ci.yml` three ways on a throwaway branch and tried to find each problem from the output alone.

- **Break 1, bad YAML indentation:** GitHub reported the workflow file as invalid and pointed at the line with the problem, so the message alone was enough to fix it. A workflow that cannot be parsed never starts, so there is no failing test to read.
- **Break 2, a one-letter typo in the requirements file name** (`requirement-dev.txt`): the pip step failed, and the log ended with `Process completed with exit code 1`. The actual error is a few lines above that last line, so the log has to be read upward from the exit code.
- **Break 3, a misspelled variable name** (`JWT_SECRETS` instead of `JWT_SECRET` in the pytest step): CI stayed green. `tests/conftest.py` sets `JWT_SECRET` itself, before the app loads, so the value in the workflow is never used and a typo there changes nothing.
- **Lesson:** a green check does not prove the CI environment is configured correctly. A typo can be invisible when something else supplies the value, which is a separate risk from a typo that breaks the build. Read the first failing step and the lines above the exit code. This also corrects the 2026-11-24 draft entry below, where I assumed the `JWT_SECRETS` typo would make the tests fail later.

---

## 2026-11-30: Mutable tag vs commit-SHA tags (drill, nothing broke)

- **Mutable tag only:** I built version 1 as `wallet-app:demo` (ID `b3ea8ead6c5e`), changed `app/main.py`, and rebuilt under the same tag (ID `765157ab0b93`). `docker images -a wallet-app` then listed only the new image. Version 1 no longer appeared under any name, and only an ID I had written down could point back to it.
- **With a second tag:** `demo` moved to the newest build while `sha-one` kept pointing at the older one, so a rollback means running the SHA tag.
- **Gotcha:** image IDs here are manifest-list digests that include a per-build attestation, so rebuilding identical code gives a new ID. My first `sha-two` build had every layer cached and the same config as `sha-one`, yet a different ID (`762e16256f8a` against `90819361c486`). An ID difference alone does not prove the code differs. To prove it, change a real line and compare the content, for example with `grep` inside each image.
- **My pipeline:** CI tags images with the commit SHA only. The GitHub package page showed tags that equal commit SHAs on `main`, so any published image maps to exact code.
- **Lesson:** a mutable tag keeps no history. A SHA tag says which code is inside, and it makes a rollback a single command.

---

## 2026-11-30: Database outage drill (deliberate, nothing crashed)

This was a drill. I stopped Postgres while the app was running, then added health checks and restart policies.

- **During the outage (before any changes):** `/health` stayed `200`, `/ready` returned `503 database unavailable`, and `POST /auth/register` returned a bare `500 Internal Server Error`. The log ended with `failed to resolve host 'db': Name or service not known`. `docker compose ps` still showed the app as `Up`, because no health check existed.
- **Recovery:** once the database was back, all three requests worked again without restarting the app (`pool_pre_ping=True` in `app/db.py`).
- **Changes:** a health check on `app` that calls `/ready` (a Python one-liner, since the slim image has no curl, with `start_period`), and `restart: unless-stopped` on both services. The `db` health check and `depends_on` with `condition: service_healthy` were already there.
- **Result:** with `db` stopped, the app showed `unhealthy` after about 40 seconds and returned to `healthy` about 30 seconds after `db` came back, with no restart (its uptime kept running).
- **Restart policy:** a self-exit (SIGTERM sent to PID 1 from inside the container) gave `restarts=1` and the container came back. `docker kill` gave `exited` with `restarts=0` for both services. I predicted both would restart, and I was wrong about `docker kill`. I do not know why Docker treats them differently.
- **Limits:** an `unhealthy` container is not restarted by `restart:`. The policy only acts when a container exits, so the health check gives visibility and start ordering, not recovery.
- **Data:** the Postgres volume kept its rows after the database container was killed.
- **Lesson:** `Up` does not mean working. A health check lets Compose and anything reading it see the truth. Test a restart policy with a real exit, because a manual `kill` can behave like a manual stop.

---

## 2026-11-29: Bloated image drill (deliberate, nothing crashed)

This was a drill. I built an image the beginner way, then shrank it one change at a time.

- **Result:** the bloated image was 1.66 GB on disk and 437 MB compressed, against 322 MB and 75.2 MB for my real image (about 5.2 and 5.8 times larger).
- **Where the weight was:** the full `python:3.13.1` base. The layers pulled for it add up to about 382 MB compressed of the 437 MB total, roughly 87%.

  | Step | Disk | Compressed |
  |---|---|---|
  | Full base, no `.dockerignore` | 1.83 GB | 473 MB |
  | + `.dockerignore` | 1.66 GB | 437 MB |
  | + `-slim` | 538 MB | 136 MB |
  | + `--no-cache-dir` | 487 MB | 111 MB |
  | + multi-stage | 322 MB | 75.2 MB |

- **Build context:** 154 kB with `.dockerignore`, 120.63 MB without it. `COPY . .` copies whatever is in the folder, so `.dockerignore` is both a size control and a way to keep files like `.env` out of the image layers.
- **Mistake in the first drill Dockerfile:** a doubled quote in the `CMD` line (`""app.main:app"`) would have built fine and only failed at run time.
- **Caveat:** I am not sure `.dockerignore` was back in place for the `-slim` and `--no-cache-dir` builds, so those two rows may include the extra copied files. See the multi-stage item under "Still open".
- **Lesson:** the base image is the biggest lever. Measure each change separately, or you cannot tell which one helped.

---

## 2026-11-28: Root container drill (deliberate, nothing crashed)

This was a drill. I commented out `USER appuser` in the Dockerfile, rebuilt, and compared the two images.

- **Symptom:** none, and that is the point. With the line removed the app builds and starts exactly as before. Nothing warns that it now runs as root.
- **Evidence without the line:** `docker run --rm wallet-app:root-drill whoami` printed `root`, `id` showed `uid=0(root)`, and `touch /app/app/x.txt` succeeded, so the process could modify its own code.
- **Fix:** restored `USER appuser` (line 19). Rebuilt, then `whoami` printed `appuser`, `id` showed `uid=10001`, `touch /app/app/x.txt` failed with `Permission denied`, and `/health` still returned `{"status":"ok"}`.
- **Why it matters:** if an attacker breaks into a process running as root in a container, they hold root inside it, can change the app's code, and have a much better start at escaping to the host. As `appuser` they can write only to `/app/data`.
- **Lesson:** a missing security control produces no error. The only way to know a container is non-root is to check with `whoami` or `id`. This is why the checks belong in the drill, and later in CI. Compare the 2026-11-17 entry: there the non-root user caused a crash, and the crash was the useful feedback.

---

## 2026-11-26: Branch protection drill passed in CI because the test file was never collected

This was a deliberate drill: a test that must fail, to prove a bad pull request cannot merge.

- **Symptom:** I added a file with `assert 1 == 2`, opened a pull request, and CI went green. I expected red. `pytest -v` locally said `collected 23 items`, the same count as before the file existed.
- **How I found the cause:** the count. 23 collected meant the new file was not part of the run. My `pytest.ini` has `testpaths = tests`, and pytest only collects files named `test_*.py` or `*_test.py`. My file was named `test-break-drill.py`, with hyphens, so pytest ignored it. The workflow itself was fine: it runs plain `pytest` with no `|| true`.
- **Fix:** renamed it to `tests/test_break_drill.py`. Locally `pytest -v` then said `collected 24 items` with the new test `FAILED`. On GitHub the `CI / test` check failed with `1 failed, 23 passed`, `CI / publish` was skipped, and the **Merge pull request** button stayed disabled. I closed the pull request without merging and deleted the branch. The screenshot of the blocked pull request is saved in `docs/blocked-pr.png`.
- **Also checked:** a direct `git push origin main` is rejected by the ruleset, and a README-only pull request goes through once `CI / test` is green. So both the block and the normal path work.
- **Lesson:** a test that is never collected passes silently, and a green check does not prove the tests ran. Check the collected count. A drill that does not fail the first time is also a finding: it showed my first attempt was wrong.

---

## 2026-11-26: Tests hit the real dev database again (15 failures with `409`)

- **Symptom:** in WSL, 15 of 23 tests failed. The first one I ran alone failed in `make_user` with `assert 409 == 201` when registering `user_1`. The 8 tests that passed were the ones that never create a user (health, metrics, bad input, requests without a token, admin key, chaos off). In CI the same suite was green.
- **How I found the cause:** a `409 Conflict` on the first user means that username already exists, so the database was not fresh. `conftest.py` sets `DATABASE_URL` to a temporary SQLite file, but `app/db.py` reads `DATABASE_URL` once, at import time, and builds the engine right then. In `conftest.py` the line `from app.main import app, chaos_state` sat above the block that sets the environment variables. The app was imported first, picked up the default `sqlite:///./data/wallet.db`, and the temporary URL was set too late.
- **Root cause:** the same bug as the 2026-11-14 entry, back again. The `# noqa: E402` comments only make sense when every import is below the environment block, so something reordered the imports. An editor or a sort tool is the likely culprit, but I did not confirm which. CI hid it because a clean runner has no leftover data in `data/wallet.db`, so the early import did no harm there.
- **Fix:** moved the `from fastapi.testclient ...` and `from app...` imports below the block that sets the temporary database and the test secrets. After that `pytest -v` gave 23 passed.
- **Side effect to clean up:** earlier test runs wrote `user_1`, `user_2` and so on into the real dev database, so that file holds test users.
- **Lesson:** import order can be configuration. A misconfiguration that silently touches real data should become a loud failure, and a green CI does not prove a clean local setup. Always compare the collected count and the first failure, not only the total.

---

## 2026-11-26: Branches got tangled: the fix branch carried the drill commit and a stray file

- **Symptom:** I pushed what I thought was the conftest fix and the drill branch in the wrong order. GitHub showed `main`, `break-test`, and `fix-test-isolation`. The pull request from the fix branch contained a drill file and an empty `app.config.py`, and no `conftest.py` change.
- **How I found the cause:** `git branch -vv` and `git log --oneline --graph --all --decorate` showed `fix-test-isolation` sitting on top of the drill commit `61df117`. I had created the fix branch while standing on the drill branch, so it inherited that commit. `git diff --stat main origin/fix-test-isolation` listed only the two stray files. The drill branch had never been pushed, and a leftover stash from an earlier `git stash` also existed.
- **Root cause:** `git switch -c` starts from the branch you are on, not from `main`. I did not check where I was before creating the branch, and I probably used `git add .`, which picked up the empty file.
- **Fix:** nothing had reached `main`, so I deleted every branch except `main` (locally and on GitHub) and started again. I created a new branch from an updated `main`, fixed `tests/conftest.py`, checked `pytest -v`, and pushed that as its own pull request. The drill got its own branch afterwards.
- **Lesson:** run `git branch --show-current` before every `git switch -c`, and `git status` before every commit. Add files by name instead of `git add .`. One purpose per branch keeps pull requests honest. A stash is real work: look inside it before dropping it.

---

## 2026-11-24: CI failed with `pytest: command not found` (exit code 127)

- **Symptom:** the `test` job went red in about 10 seconds at the `Run pytest` step. The log said `pytest: command not found` and `Process completed with exit code 127`. The earlier steps (checkout, Python setup, `pip install`) had all passed.
- **Root cause:** a CI runner starts empty and gets only what the workflow installs. My workflow ran `pip install -r requirements.txt`, but pytest is a test-only dependency that lives in `requirements-dev.txt`. On my laptop the venv already had it, so the problem was invisible locally.
- **Fix:** added a step that also installs `requirements-dev.txt` before `pytest`. Keeping test tools out of `requirements.txt` is deliberate, because the Docker image installs `requirements.txt` and should not ship pytest. After the fix, `test` passed in 47 seconds.
- **Lesson:** exit code 127 means "command not found", which points at the environment, not at the code. "Works on my machine" usually means my machine has something the pipeline was never told to install. A pipeline that starts from a blank machine is a reproducibility test.

---

## 2026-11-24: CI failed at `setup-python`: Python 3.13.1 not found on Ubuntu 26.04

- **Symptom:** the first real run of `test` failed after 6 seconds. That was too fast for installing dependencies, which pointed at the setup steps. The log of `actions/setup-python` said: `The version '3.13.1' with architecture 'x64' was not found for Ubuntu 26.04`.
- **Root cause:** `ubuntu-latest` now resolves to Ubuntu 26.04, and `setup-python` can only install versions that GitHub has built for that image. The exact patch `3.13.1` is not in that list. My Dockerfile pins `3.13.1`, and I had copied the same number into the workflow, but the two systems get Python from different places: Docker Hub for the image, and the runner's prebuilt list for CI.
- **Fix:** changed the workflow to `python-version: "3.13"`, which takes the newest 3.13 patch available on the runner. The Dockerfile keeps its exact pin. The only mismatch is that pytest in CI runs on a slightly newer patch than the image, which is harmless here.
- **Also learned:** my first draft had `3.13.1-slim` in this field. `-slim` is a Docker image tag, not a Python version, so it would have failed even with the right OS. Quote the version in YAML, because an unquoted `3.10` is read as the number `3.1`.
- **Lesson:** a 6-second failure is a setup failure. Read the first red step, not the last. Do not assume that a version pinned in one place exists in another. Also, `ubuntu-latest` is a moving target, so the runner image can change under a pipeline that did not change.

---

## 2026-11-24: First push of the workflow was rejected (token missing `workflow` scope)

- **Symptom:** `git push -u origin add-ci` ended with `[remote rejected] ... refusing to allow a Personal Access Token to create or update workflow .github/workflows/ci.yml without workflow scope`. The commit itself was fine and was saved locally.
- **Root cause:** GitHub treats workflow files as special, because a token that can edit them can make GitHub run arbitrary code in the repository. A personal access token needs the `workflow` permission (classic token) or **Workflows: Read and write** (fine-grained token) before it can push anything under `.github/workflows/`. My token had repository access but not that.
- **Fix:** added the workflow permission to the token in GitHub's developer settings and pushed again. The commit did not need to be redone.
- **Lesson:** a rejected push does not mean the commit is lost. Read the remote message: it named the exact missing permission. Tokens should have only the permissions they need, so the extra scope was a deliberate, narrow addition. The token string never goes into chat, files, or the repo.

---

## 2026-11-24: Mistakes in my first CI workflow drafts (caught in review before they ran)

None of these reached GitHub, but they are the mistakes a beginner is likely to make, so I am keeping them.

- **Missing versions:** `uses: actions/checkout` with no `@version`. Every action needs a version, and pinning it is a supply-chain control.
- **Typos that fail silently or late:** `requirement.txt` for `requirements.txt`, and `JWT_SECRETS` for `JWT_SECRET`. The second one would not crash anything, and I assumed the tests would fail later with a confusing error. I tested that on 2026-11-30 (see that entry): CI stayed green, because `tests/conftest.py` sets `JWT_SECRET` itself. Names must match exactly what the code reads, so I checked them with `grep`.
- **Structure errors in the publish job:** the job name was missing or at the wrong indent, `needs` and `if` sat at different depths, the actions were written as keys (`docker/login-action:`) instead of steps (`- uses: docker/login-action@...` with a `with:` block), and `runs-on` and a checkout step were missing.
- **Wrong key:** `content: read` instead of `contents: read`.
- **YAML syntax:** a stray colon after `docker/build-push-action@v7:` and `push: true` indented five spaces instead of ten. YAML indentation is the structure, and tabs are not allowed.
- **Real values in a public file:** the `<owner>` placeholder had to become my lowercase username, and secrets must never be pasted into a workflow file. The values in the `test` step are throwaway strings that only let the tests start.
- **Lesson:** read the workflow top to bottom as a machine would, and check the structure before checking the logic. Reading the log of a failed run is faster than guessing, but a careful read before pushing saves a round trip.

---

## 2026-11-22: Postgres in Compose is slower than SQLite (cause not measured)

This is a finding rather than a crash, and I do not know the cause yet.

- **Symptom:** the same bot command (`--users 20 --duration 120`) gave different numbers on the two databases. A 60-second run on Postgres gave similar numbers (54.6 requests per second, p95 327 ms).

  | | SQLite (earlier run) | Postgres in Compose |
  |---|---|---|
  | Requests in 120 s | 9,677 (about 80 per second) | 6,282 and 6,307 (about 52 per second) |
  | p95 latency | 156 ms | 359 ms and 349 ms |
  | Server errors (5xx) | none | none |

- **Caveat:** this is not a controlled comparison. The SQLite run was earlier and outside Docker, and the bot, the app, and Postgres all share one laptop.
- **Candidate causes (none measured):** the extra network hop between containers, a single uvicorn worker, password hashing using the CPU, the bot competing with the stack for the same machine, and untuned Postgres defaults.
- **Plan:** compare average latency per endpoint from `/metrics`, and run the 50-user test on Postgres, since the unexplained 50-user slowdown below may be the same bottleneck.
- **Lesson:** write the numbers down before explaining them. "Slower" is a measurement, and the cause is a separate question that needs its own test.

---

## 2026-11-22: The bot's books check was silently skipped (no `BALANCED` line)

- **Symptom:** three bot runs against the Compose stack finished with no errors, but none printed the final `Books: ... BALANCED` line. I had expected that line.
- **How I found the cause:** `grep -rniE "balanced|admin_key" bot/ README.md` showed that the bot only checks the books if it receives an admin key, from `--admin-key` or the `ADMIN_KEY` environment variable (`bot/bot.py` lines 185 and 206). The app container had the key from `.env`, but my host shell did not, so the bot skipped the check without any warning.
- **Fix:** load the key into the shell without printing it: `export ADMIN_KEY=$(grep '^ADMIN_KEY=' .env | cut -d= -f2-)`. Then `python bot/bot.py --users 20 --duration 60 --base-url http://localhost:8000` ended with `Books: minted 6500000 cents, held 6500000 cents -> BALANCED`.
- **Check:** 65 accounts (5 + 20 + 20 + 20 bots) times the 100,000-cent signup bonus is exactly 6,500,000 cents, so the books matched every transfer from all runs since the stack started, including the concurrent ones that exercised the Postgres row locks.
- **Lesson:** a check that is skipped looks the same as a check that passed. A missing success line means the check did not run, not that nothing failed.

---

## 2026-11-22: Compose built the wrong project (`Docker-compose.yml` with a capital D)

- **Symptom:** `docker compose up --build` failed at `COPY requirements.txt .` with `"/requirements.txt": not found`. The error showed a short single-stage Dockerfile and an image named `student-api`, although my Dockerfile is multi-stage and the project folder is `wallet-app`.
- **How I found the cause:** `docker compose config | grep -nE "name:|context:|dockerfile:|image:"` printed `name: student` and `context: /home/student`. So Compose was not using the file in `~/wallet-app` at all. `ls -la` then showed my file was named `Docker-compose.yml`.
- **Root cause:** Compose only recognizes `compose.yaml`, `compose.yml`, `docker-compose.yaml`, and `docker-compose.yml`, and Linux filenames are case-sensitive. Compose did not see my file, searched parent folders, and used a compose file in my home folder, which has a different build context.
- **Fix:** `mv Docker-compose.yml docker-compose.yml`. After that the build used `/home/student/wallet-app`, the image was named `wallet-app-app`, and the multi-stage Dockerfile was used.
- **Lesson:** when a build does something that makes no sense, check what Compose actually resolved with `docker compose config` before changing any code. Also, Compose silently walks up to parent folders, so a stray compose file elsewhere can be picked up.

---

## 2026-11-22: The first Compose draft would have used SQLite without telling me

I caught this in review before running it.

- **What was wrong:** the draft set `DB_HOST: db` for the app, but the app never reads that. It reads only `DATABASE_URL` (`app/database.py`), which defaults to `sqlite:///./data/wallet.db`. The stack would have started, the bot would have worked, and Postgres would have sat idle. The `.env.example` also contained the SQLite `DATABASE_URL`, and `env_file: .env` would have passed it straight into the container. The draft also had a hardcoded `POSTGRES_PASSWORD: secret` in a committed file, and the port mapping `8000:5000` did not match uvicorn, which listens on 8000.
- **Fix:**
  - The `app` service sets `DATABASE_URL: postgresql://${POSTGRES_USER}:${POSTGRES_PASSWORD}@db:5432/${POSTGRES_DB}` under `environment:`, which overrides `env_file:`.
  - The `POSTGRES_*` values come from the git-ignored `.env`, and `.env.example` lists them as placeholders.
  - The SQLite `DATABASE_URL` line in `.env.example` is commented out, because Compose supplies the URL.
  - The ports are `8000:8000`.
- **Proof that it is really Postgres:** `docker compose exec db psql -U <user> -d <db> -c '\dt'` listed the `users` and `transactions` tables, and the user count rose to 45 after three bot runs (5 + 20 + 20). The count was 45 again after `docker compose down` and `up -d`, so the named volume persists the data.
- **Lesson:** a working app does not prove which database it is using. Check the database itself. The `psycopg` URL rewrite in `app/database.py` means a plain `postgresql://` URL works.

---

## 2026-11-17: Container exits immediately as non-root (`PermissionError: /app/data`)

This one was a deliberate drill, not an accident. I had a working non-root Dockerfile and removed the `mkdir`/`chown` line on purpose to see the failure and learn to diagnose it.

- **Symptom:** `docker ps -a` showed the container as `Exited (1)` about one second after it started. Exit code 1 (confirmed with `docker inspect`). `/health` never had a chance to answer.
- **How I found the cause:** `docker logs` showed a long traceback. The last line names the error: `PermissionError: [Errno 13] Permission denied: '/app/data'`. Reading upward, the first path in my own code was `/app/app/database.py`, line 22, the `os.makedirs(...)` call. Everything above it is uvicorn and importlib internals. To prove the cause I ran two throwaway containers that override the start command:
  - `docker run --rm wallet-app:broken ls -ld /app` printed `drwxr-xr-x ... root root /app`
  - `docker run --rm wallet-app:broken id` printed `uid=10001(appuser) gid=10001(appuser)`
- **Root cause:** `WORKDIR /app` creates the folder owned by root with mode `755`, so only root can write to it. The app runs as `appuser` (uid 10001), which counts as "other" and has no write permission. `database.py` creates `data/` for the SQLite file at import time, so the app crashed during import, before uvicorn could start listening (which is why the logs have no "Uvicorn running" line).
- **Fix:** add `RUN mkdir -p /app/data && chown -R appuser:appuser /app/data` before the `USER appuser` line. It must come before `USER`, because after the switch `appuser` is not allowed to change ownership of anything. I only chown `data/`, not all of `/app`, so the app code stays read-only to the app.
- **Check after the fix:** `/health` returns `{"status":"ok"}`, `whoami` prints `appuser`, `id` shows uid 10001, and `touch /app/app/text.txt` fails with `Permission denied`, so a compromised process could not modify the code.
- **Lesson:** read a traceback from the bottom (the error) and then find the first line that is my own code. Running as non-root means every path the app writes to must be made writable on purpose. The same class of problem comes back with mounted volumes in Docker Compose.

---

## 2026-11-14: Random 401 errors in the test suite (clock skew)

- **Symptom:** about 4 in 10 full test runs failed (7 of 17), always with `401 Unauthorized` on a token that had just been issued. A different test failed each time.
- **First guess (wrong):** a leftover shared database. That was a real bug (next entry), but fixing it did not stop the random failures.
- **How I found it:** I wrapped `jwt.decode` to record the exact exception behind every rejected token. It logged `ImmatureSignatureError: The token is not yet valid (iat)` 19 times. A separate loop showed the WSL clock going backwards several times during a test run.
- **Root cause:** each token records the second it was issued. When the clock stepped backwards between login and the next request, a fresh token looked like it came from the future and was rejected. The most likely source is the WSL2 virtual machine's clock, which is re-synced with Windows. I did not investigate why the clock jitters.
- **Fix:** added `leeway=10` to token validation in `app/security.py`, the standard setting for clock skew between machines. Ten full test runs in a row passed afterwards.
- **Lesson:** measure a failure instead of guessing. Clocks are never perfectly in sync, which will matter again with several servers or Kubernetes pods. The cost of the fix is that an expired token stays valid for up to 10 extra seconds.

---

## 2026-11-14: Tests silently used the real database

- **Symptom:** the second test run failed with `409` when registering `user_1`, although the first run passed.
- **How I found it:** printing `database.DATABASE_URL` after loading the test setup showed `./data/wallet.db`, the real database, instead of a throwaway one in `/tmp`.
- **Root cause:** in `tests/conftest.py` the line importing the app had been moved above the code that points the tests at a temporary database (probably an editor's organize-imports on save). The app loaded first and used the default path. The first run on an empty database passed, which is also why a fresh clone on Windows looked fine.
- **Fix:** restored the order, added an `# isort: off` fence so editors leave it alone, and added an `assert` in `conftest.py` that fails immediately if the temporary database is not in use.
- **Lesson:** a silent misconfiguration should become a loud failure. Tests must never touch real data.

---

## 2026-11-14: `ModuleNotFoundError: No module named 'fastapi'` in WSL

- **Symptom:** `uvicorn app.main:app` crashed on import, and the traceback pointed at `/usr/bin/uvicorn`.
- **Root cause:** the command ran the system-wide `uvicorn` installed outside any virtual environment, which has no project packages. The venv was not created or not active.
- **Fix:** created and activated a venv, installed `requirements-dev.txt`, and checked with `which uvicorn` that it points into `.venv/`. Running `python -m uvicorn` always uses the active interpreter.
- **Lesson:** check which binary actually runs (`which`) before debugging the code.

---

## 2026-11-14: `pip install` timed out in WSL

- **Symptom:** `ReadTimeoutError` from `files.pythonhosted.org` while downloading SQLAlchemy, at about 23 kB/s.
- **How I found it:** a quick `curl` speed test against PyPI showed about 181 kB/s, so the connection worked and the slowdown was temporary.
- **Fix:** `pip install --default-timeout=120 --retries 10 -r requirements-dev.txt`. pip keeps finished downloads in its cache, so a retry has less to fetch.
- **Lesson:** not every error is a code error. Read the exception type before changing anything.

---

## 2026-10-31: Virtual environment broke after moving the project folder

- **Symptom:** `Fatal error in launcher: Unable to create process using ...` when running `uvicorn` right after moving the project out of OneDrive.
- **Root cause:** a venv stores absolute paths from where it was created, so a moved venv cannot work.
- **Fix:** deleted `.venv`, recreated it, and reinstalled from `requirements.txt`.
- **Lesson:** a venv is disposable and must be rebuilt, never moved. This is what `requirements.txt` is for.

---

## 2026-10-31: Wrong guess about slowdown under load

- **Symptom:** with 20 bot users the API handled about 80 requests per second (p95 156 ms). With 50 bot users, throughput fell to about 57 per second and p95 rose to about 1,800 ms, with no errors.
- **Hypothesis:** the project folder was inside OneDrive, and syncing the SQLite files was slowing it down.
- **Test:** moved the project out of OneDrive and repeated the 50-user run.
- **Result:** the hypothesis was wrong. Throughput stayed at 56.8 per second both times, and p50 was 463 ms before and 469 ms after.
- **Lesson:** test a guess before trusting it. An identical result in both runs suggests one resource is saturated.

---

## Still open

- **Intermittent `401` in `test_insufficient_funds` on my WSL machine (found 2026-11-26).** With the drill file present, one local run gave `2 failed, 22 passed`: the intentional failure and `test_insufficient_funds`, which got `401` where it expected `422`. The same suite passed on GitHub's runner (`1 failed, 23 passed`, the one failure being the drill), and it had passed locally minutes earlier. Run alone, that test passed 8 times out of 8. On 2026-11-28 the WSL clock measured about 13 to 14 seconds behind Windows (UTC time from `wsl date -u` against PowerShell, in both orders). That is more than `leeway=10`, but a constant offset should not matter because tokens are issued and checked on the same clock. I did not run the clock-watcher script or five full suite runs, so the cause is not confirmed. Plan: sync the clock (`sudo hwclock -s`), watch for backwards steps while the full suite runs, and run the suite five times in a row.
- **Registration returns a bare `500` when the database is down (found 2026-11-30).** A `503` with a JSON message would be more honest and would let clients retry. This needs a code change that catches the database error.
- **Only some dependencies are pinned (found 2026-12-05).** `starlette` and `opentelemetry-api` are now pinned after the CI failure above, but other transitive dependencies such as `pydantic` and `anyio` still float. A constraints file made from `pip freeze` would pin everything, and I may do that later.
- **Python versions differ across places.** My WSL venv runs Python 3.12.3, the CI runner uses 3.13 (3.13.18 in the last log), and the Dockerfile pins 3.13.1. Tests pass on both 3.12 and 3.13, but it would be cleaner to run the same minor version everywhere.
- **`CI / publish` is marked Required in the ruleset but is skipped on pull requests by design.** GitHub treats a skipped job as passing, so it does no harm today. Only `test` needs to be required, so I plan to untick `publish` in the ruleset.
- **Test users were written into the real dev database** while the imports in `conftest.py` were in the wrong order (2026-11-26). The data is only dev and test data, but it should be cleaned up. Move the files out of the way instead of deleting them, and the app will recreate them.
- **Cause of the slowdown at 50 bot users is not measured, and the 50-user test has not been run on Postgres yet.** Candidates are password hashing (CPU), SQLite allowing only one writer at a time, or the bot and server sharing one laptop. Postgres at 20 users is also slower than SQLite (see the 2026-11-22 entry), so these may share a cause. Plan: compare average latency per endpoint from `/metrics`, then run 50 users against Postgres.
- **Why the WSL clock steps backwards is not investigated.** The app now tolerates it.
- **`StarletteDeprecationWarning` about `httpx` in the test client:** harmless for now. The warning is still printed, and a later upgrade may need `httpx2`.
- **Docker image size, multi-stage did not shrink it:** the single-stage non-root image is 318 MB on disk (74.7 MB compressed) and the multi-stage image is 322 MB (75.2 MB), about 4 MB larger. The image built by CI measures the same as my local build (322 MB, 75.2 MB), so the difference is not caused by my machine. I predicted it would grow by about 50 MB, so I was off by roughly 12 times: stage 1 had almost nothing to throw away (a tiny `requirements.txt`, `--no-cache-dir`, and `psycopg[binary]` ships a prebuilt wheel, so no compiler). One likely cause is that `python -m venv` adds its own copy of pip (13 MB, measured with `du -sh`) on top of the one in the base image. That alone should have made it about 13 MB larger, not 4 MB, so the gap is not fully explained. Next step: compare `docker history` for both images layer by layer. Lesson: multi-stage pays off when the build stage needs compilers or headers that the runtime does not. **New, unresolved (2026-11-29):** in the bloated-image drill, the multi-stage step cut 165 MB from the `--no-cache-dir` image (487 MB to 322 MB), which contradicts the 4 MB result above. The 165 MB is close to the 170 MB that `.dockerignore` was worth, so I suspect `.dockerignore` was still missing for the `-slim` and `--no-cache-dir` builds. To check, run `docker run --rm wallet-app:bloat4 ls -a /app` (if `.venv`, `.git` or `.env` appear, the context was copied in) and rebuild both steps with `.dockerignore` in place.
- **GitHub Actions are pinned by major version tag (for example `@v7`), not by commit SHA.** A tag can be moved by the action's author, so pinning each action to a full commit SHA, with the version in a comment, is the stricter option. Planned as a later hardening step.

## Resolved from this list

- **The pytest suite now runs on Postgres, locally and in CI.** 25 passed on Postgres 16 three runs in a row locally. CI runs the suite on SQLite and on a Postgres service container. The setup is in `tests/conftest.py` (`TEST_DATABASE_URL`, a `_test` name guard and a table reset); see the 2026-12-18 entry for what went wrong on the way.
- **The Postgres code path now runs against a real Postgres.** Postgres 16 in Docker Compose, 20 bot users, ended with `BALANCED`. The row-locking code in `_lock_rows` ran under concurrent transfers without errors or deadlocks. The volume held its data across `docker compose down` and `up -d`, and I saw no permission problems with it.
- **Starlette was not pinned in `requirements.txt`.** It is now pinned (`starlette==1.10.0`) together with `opentelemetry-api==1.46.1`, after an unpinned dependency broke CI on 2026-12-05.
- **Intermittent `401` on fresh tokens, about 3 runs in 10 on `main` (found 2026-12-14).** Different tests failed each time (`test_idempotency_key_prevents_double_payment`, `test_concurrent_transfers_cannot_overdraw`), always on a request made moments after login. Cause: `decode_token` in `app/security.py` called `jwt.decode` with no `leeway`, although the earlier entry above says `leeway=10` had been added, so that fix was no longer in the code. PyJWT checks `iat` against the current time, so when the WSL clock steps backwards by even a second, a just-issued token is rejected as "not yet valid" and `decode_token` returns `None`, which becomes a `401`. Fix: `leeway=10` restored, plus `tests/test_security.py`, which issues a token with the clock 3 seconds ahead and fails without the fix. A token issued 60 seconds in the future is still rejected. Lesson: a fix recorded in `BROKEN.md` needs a test, or it can disappear without anyone noticing.
