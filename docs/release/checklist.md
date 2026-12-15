# Release checklist: Timbre 1.0

The repo is prepared for release; everything that reaches outside it is the
owner's, done by hand, in the order below. Until then the repository is
`twomee/GlobalEQ` and private.

**Naming rule for these docs.** Files written for after the release (README,
`control`, CONTRIBUTING, the courtesy issue) use the future names as if they
were already true: `https://github.com/twomee/Timbre` and the Sileo source
`https://twomee.github.io/`.

**The source is a separate repo.** Since 2026-12-15 the Sileo/Zebra source
for all of twomee's tweaks is `twomee/twomee.github.io`, served at
`https://twomee.github.io/`. Timbre's release only attaches the .deb to a
GitHub Release; the source pulls it from there (every 6 hours, or at once
with `gh workflow run publish -R twomee/twomee.github.io`) after checking the
asset's digest and package name. Timbre holds no token for the source. The
old per-project repo `https://twomee.github.io/Timbre/` was retired the same
day: its `gh-pages` branch is deleted, which turned off Timbre's own Pages.

**Social preview.** `docs/social-preview.png` (1280x640) is the image GitHub
shows when the repo is shared. GitHub reads it only from an upload: Settings >
General > Social preview > Edit > Upload an image.

**Tags.** Git refuses `~` in a tag name, so the tag spells Debian's `~` as `-`:
`Version: 1.0.0~beta1` is tag `v1.0.0-beta1`, `Version: 1.0.0` is `v1.0.0`.
`release.yml` fails if the tag and the package version disagree, or if the
tagged commit is not on `main`.

**One suite, latest only.** The source lists only Timbre's newest release. Sileo does not downgrade:
to roll back, ship a higher version with the old code. While `source.toml`
lists Timbre with `prereleases = true`, a pre-release tag (`v1.0.1-beta1`)
replaces the stable package for everyone who added the source; set it to
`false` there at 1.0.

**This file is public.** Never write a personal name or email here; the
commands below use placeholders.

## Release blockers

| Blocker | Owner | Status |
|---|---|---|
| AutoEq licence: option A (on-demand fetch, nothing redistributed, every source credited, search can be turned off) | plan 4 tasks 1-2 | done in code |
| Owner's AutoEq kill switch: `AUTOEQ_SEARCH: "0"` in ci.yml's build env (step 7, CONTRIBUTING.md); both flavours built in CI | plan 4 task 4 | done |
| Courtesy issue to AutoEq ([draft](autoeq-courtesy-issue.md)) | owner | posted 2026-12-15: jaakkopasanen/AutoEq#1119 |
| Name check ([name-check.md](name-check.md)) | owner | done 2026-12-15: all repos clear incl. Procursus; USPTO: one live class 9 mark, TIMBRE GAMES (games), no audio-software mark |
| Battery and CPU numbers | owner | done 2026-12-15: Timbre ≤2% of audiomxd CPU (upper bound) |
| Device checklist | owner | done 2026-12-15 on beta1. Open: a possible clash with TrollRecorder during calls; one call showed voice-processor setup errors, no daemon crash, not reproduced since |
| Community beta: one tester on iOS 15 or 16, one on another 17.x | owner | open |
| Full-history secret scan | owner | done: gitleaks clean on the full history; runs in every release |
| Author names and emails in the history: pick option A, B or C | owner | done: B (public twomee/Timbre with rewritten authors; private dev repo is twomee/Timbre-dev) |
| README screenshots (`docs/screenshots/`, each under 400 KB, from the Simulator) | plan 4 task 4 | done |
| In-app version from `control` (About, User-Agent; `CFBundleShortVersionString` = numeric base) | plan 4 task 4 | done; checked in CI |
| LICENSE (MIT), CONTRIBUTING.md, user README | plan 4 task 4 | done |
| `control`: Name "Timbre EQ", Version `1.0.0~beta1`, Maintainer/Author `twomee <twomee@users.noreply.github.com>` | plan 4 task 4 | done |
| Sileo repo and `release.yml` | plan 4 task 4 | done; first run green on tag `v1.0.0-beta1` 2026-12-15. Moved 2026-12-15 to the shared source twomee/twomee.github.io (https://twomee.github.io/); `release.yml` now creates the GitHub Release it pulls from |

## Outward actions (owner only)

Do them in this order. Each one is the owner's decision at the time.

### 1. Battery check with the CPU numbers

On the phone, with the release build installed and music playing:

```bash
# EQ on, then again with the EQ off (Settings > the master switch):
for i in $(seq 10); do ps -o %cpu= -p "$(pgrep audiomxd)"; sleep 3; done
```

The difference between on and off should be under 1 %. Then in the app,
Settings > Check my setup, twice, 10 minutes apart, once idle and once with
music; record the "Since last check" figures for audiomxd and Timbre:
idle ______ / ______, music ______ / ______.

With Verbose logging on, Console (process SpringBoard, subsystem
`com.timbreeq`) shows no publishes while the phone is idle.

### 2. The device checklist

Work through every unchecked item in
`.claude/dev-docs/2026-12-12-globaleq-device-verification.md` (Engine v2,
Plan 2, Plan 3, Device feedback, Plan 4 Task 3). The spec's must-pass items
are: nested-render result, Spatial Audio on AirPods still equalized, CPU
budget, automatic switching speaker / AirPods / wired, no clicks while
dragging, settings republished after a reboot, "Check my setup" correct.
Also try AutoEq search: search, preview, apply, then airplane mode and search
again (works from the cache). Record the iOS version.

### 3. Secret scan, then decide what the history shows

Everything in the history becomes public in step 5: code, and every commit's
author and committer name and email.

```bash
gitleaks git --redact --no-banner .          # every commit, not only HEAD
trivy fs --exit-code 1 --severity HIGH,CRITICAL --skip-dirs .build --skip-dirs .ci-local .
git log --all --format='%an <%ae>%n%cn <%ce>' | sort -u   # every identity in the history
git log --all --format=%B | grep -iE '<a name or email you want gone>'   # message text too
```

`scripts/ci-local.sh security` runs the first two. Today the history carries
the owner's personal email and two spellings of a personal name on over 100
commits. Pick one option:

**Option B (recommended): rewrite a copy, publish it as a new repo, keep
GlobalEQ private.** Why a new repo and not a rewrite in place: GitHub keeps
`refs/pull/<n>/head` for every pull request (#1 to #9 here), users cannot
delete them, and they pin the original commits. After a force-push in place,
the old commits, with the old name and email, stay reachable at
`/pull/<n>/commits` and by SHA once the repo is public. A new repo has no such
refs. Costs: pull request and issue history stays in GlobalEQ, Dependabot
re-opens its PRs, and commit SHAs quoted in docs change.

```bash
pip install git-filter-repo
WORK=$(mktemp -d) && cd "$WORK"
git clone --mirror https://github.com/twomee/GlobalEQ.git timbre.git
cd timbre.git
# One line per identity from the `git log` above. Format:
#   <proper name> <proper email> <old name> <old email>
# A line with only the old email maps every name used with it.
cat > ../mailmap <<'MAP'
twomee <twomee@users.noreply.github.com> <PERSONAL_EMAIL>
twomee <twomee@users.noreply.github.com> <OLD_NAME_1> <PERSONAL_EMAIL>
twomee <twomee@users.noreply.github.com> <OLD_NAME_2> <PERSONAL_EMAIL>
MAP
# Drop the pull-request and Dependabot refs the mirror fetched.
git for-each-ref --format='delete %(refname)' refs/pull refs/heads/dependabot | git update-ref --stdin
git filter-repo --mailmap ../mailmap
git log --all --format='%an <%ae>%n%cn <%ce>' | sort -u   # must print only the noreply identity
```

Then create the new repo **private** and push `main` (and any tags) to it:

```bash
gh repo create twomee/Timbre --private --description "System-wide EQ for rootless jailbreaks"
git push https://github.com/twomee/Timbre.git main
git push https://github.com/twomee/Timbre.git --tags
gh repo archive twomee/GlobalEQ --yes        # stays private, read-only, the untouched backup
```

Work from a fresh clone of `twomee/Timbre` from now on, with
`git config user.name twomee` and
`git config user.email twomee@users.noreply.github.com`. That plain address
is not personal, but GitHub only links commits to the profile with the
ID-prefixed form (`<id>+twomee@users.noreply.github.com`, shown under
Settings > Emails); either is fine.

**Option A: keep the history as it is.** Zero work. The personal email and
the real name stay public for good (an email alias can be disabled later; the
name cannot). Then do step 4 as a rename.

**Option C: one squashed initial commit.** Simplest clean history; all
history is lost in the public repo (GlobalEQ keeps it, private).

```bash
git clone https://github.com/twomee/GlobalEQ.git timbre && cd timbre
git checkout --orphan public main
git -c user.name=twomee -c user.email=twomee@users.noreply.github.com \
  commit -m "Timbre 1.0.0~beta1"
gh repo create twomee/Timbre --private
git push https://github.com/twomee/Timbre.git public:main
gh repo archive twomee/GlobalEQ --yes
```

### 4. The repo named Timbre

- **Options B and C:** done in step 3 (`twomee/Timbre`, private).
- **Option A only:** rename. GitHub: twomee/GlobalEQ > Settings > General >
  Repository name: `Timbre` > Rename. Or:

  ```bash
  gh repo rename Timbre -R twomee/GlobalEQ
  git remote set-url origin https://github.com/twomee/Timbre.git
  ```

  GitHub redirects the old URL.

In every case, enable the checks again on the new repo: Settings > Branches
(or Rules) > protect `main`, require these status checks (the job names;
there is no check called `ci` or `security`): `lint`, `test`, `swift` and
`build` from ci.yml, and `secrets` and `vulnerabilities` from security.yml.
They appear in the picker only after each has run once on the repo. Add
optionally a tag rule so only you can create `v*` tags (release.yml also
refuses a tag that is not on `main`).

### 5. Make it public

GitHub: twomee/Timbre > Settings > General > Danger Zone > Change repository
visibility > Make public. Or:

```bash
gh repo edit twomee/Timbre --visibility public --accept-visibility-change-consequences
```

`release.yml` refuses to run before this (`github.event.repository.private`).

### 6. Pages

Done once, in the source repo `twomee/twomee.github.io` (Pages source:
GitHub Actions). Timbre itself needs no Pages for new releases.

### 7. Post the courtesy issue

Open https://github.com/jaakkopasanen/AutoEq/issues/new, paste the title and
body from [autoeq-courtesy-issue.md](autoeq-courtesy-issue.md) (replace
`<release URL>`), and submit. Or save the body to a file and:

```bash
gh issue create -R jaakkopasanen/AutoEq \
  --title "Heads-up: Timbre, a free iOS EQ that searches AutoEq on demand" \
  --body-file courtesy-body.md
```

If the maintainer or a source objects, ship the next version without search.
The whole change is one line in `.github/workflows/ci.yml`, the `build` job's
`env`:

```yaml
      AUTOEQ_SEARCH: "0"
```

(it reads `AUTOEQ_SEARCH: "1"` today). Every check follows it, the release
reuses that job, and `AUTOEQ_SEARCH=0 scripts/ci-local.sh build` proves it
locally first. Then bump `Version` in `control` and tag as in step 8.

### 8. Tag and push the release

For the beta, `control` already reads `Version: 1.0.0~beta1`; its tag is
`v1.0.0-beta1`. For 1.0, first set `Version: 1.0.0` in `control`, merge to
`main` with CI green, and use `v1.0.0`.

```bash
git switch main && git pull
git tag -a v1.0.0-beta1 -m "Timbre 1.0.0~beta1"     # or v1.0.0
git push origin v1.0.0-beta1
gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')"
```

The run ends with a GitHub Release holding the .deb. Publish it to the source
now instead of within 6 hours, then check it:

```bash
gh workflow run publish -R twomee/twomee.github.io
gh run watch -R twomee/twomee.github.io "$(gh run list -R twomee/twomee.github.io --workflow publish --limit 1 --json databaseId --jq '.[0].databaseId')"
curl -fsS https://twomee.github.io/Packages
```

In Sileo, add `https://twomee.github.io/`, install Timbre EQ, respring.

## Before the first tag (recommended)

`ci.yml` and `security.yml` have run green on GitHub; `release.yml` has not run
yet. actionlint (with ShellCheck on the `run:` scripts) now runs as a
pre-commit hook, so `scripts/lint.sh`, local CI and the CI lint job all check
every workflow; `zizmor` is an optional extra security pass. If a release run
fails, fix it on `main`, delete the tag (`git push origin :refs/tags/<tag>`),
and tag again. Nothing is public until a run succeeds.

`Depiction:` in `control` points at the source's page for Timbre,
`https://twomee.github.io/depictions/com.timbreeq.tweak/`. The source writes
that same URL into its index for every release, so Sileo shows it even for
beta1, whose package still names the old page.
