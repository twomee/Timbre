# Release checklist: Timbre 1.0

The repo is prepared for release; everything that reaches outside it is the
owner's, done by hand, in the order below. Until then the repository is
`twomee/GlobalEQ` and private.

**Naming rule for these docs.** Files written for after the release (README,
`control`, CONTRIBUTING, the courtesy issue) use the future names as if they
were already true: `https://github.com/twomee/Timbre` and the Sileo repo
`https://twomee.github.io/Timbre/`. Those links work once steps 4 to 6 are
done; until then they are dead on purpose. The repo URL lives in code in one
place, `REPO_URL` in `scripts/make_repo_index.py`; the release workflow fails
if it does not match the repository it runs in.

**Tags.** Git refuses `~` in a tag name, so the tag spells Debian's `~` as `-`:
`Version: 1.0.0~beta1` is tag `v1.0.0-beta1`, `Version: 1.0.0` is `v1.0.0`.
`release.yml` fails if the tag and the package version disagree.

## Release blockers

| Blocker | Owner | Status |
|---|---|---|
| AutoEq licence: option A (on-demand fetch, nothing redistributed, every source credited, search can be turned off) | plan 4 tasks 1-2 | done in code |
| Courtesy issue to AutoEq ([draft](autoeq-courtesy-issue.md)) | owner | drafted; not posted (step 7) |
| Name check ([name-check.md](name-check.md)) | owner | partly done: repos clear; Procursus index and USPTO "not checked" |
| Battery and CPU numbers | owner | open (step 1) |
| Device checklist | owner | open (step 2) |
| Community beta: one tester on iOS 15 or 16, one on another 17.x | owner | open |
| Full-history secret scan and author emails | owner | open (step 3) |
| README screenshots (`docs/images/`, each under 500 KB) | owner | open: not taken (the app is a Theos build with no simulator target here) |
| LICENSE (MIT), CONTRIBUTING.md, user README | plan 4 task 4 | done |
| `control`: Name "Timbre EQ", Version `1.0.0~beta1`, Maintainer/Author `twomee <twomee@users.noreply.github.com>` | plan 4 task 4 | done |
| Sileo repo builder (`scripts/make_repo_index.py`) and `release.yml` | plan 4 task 4 | done; tested locally, never run on GitHub |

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

### 3. Full-history secret scan

Everything in the history becomes public in step 5.

```bash
gitleaks git --redact --no-banner .          # every commit, not only HEAD
trivy fs --exit-code 1 --severity HIGH,CRITICAL --skip-dirs .build --skip-dirs .ci-local .
git log --all --format='%an <%ae>%n%cn <%ce>' | sort -u   # every author/committer
```

`scripts/ci-local.sh security` runs the first two. If the last command lists
a personal email, decide before going public: rewrite the history (for
example `git filter-repo --mailmap`) or accept it. Set the noreply address
for future commits with
`git config user.email twomee@users.noreply.github.com`.

### 4. Rename the repo to Timbre

GitHub: twomee/GlobalEQ > Settings > General > Repository name: `Timbre` >
Rename. Or:

```bash
gh repo rename Timbre -R twomee/GlobalEQ
git remote set-url origin https://github.com/twomee/Timbre.git
```

GitHub redirects the old URL.

### 5. Make it public

GitHub: Settings > General > Danger Zone > Change repository visibility >
Make public. Or:

```bash
gh repo edit twomee/Timbre --visibility public --accept-visibility-change-consequences
```

`release.yml` refuses to run before this (`github.event.repository.private`).

### 6. Enable Pages

GitHub: Settings > Pages > Build and deployment > Source: "Deploy from a
branch" > Branch: `gh-pages`, folder `/ (root)` > Save.

The `gh-pages` branch is created by the first release run (step 8). If it is
not in the list yet, do step 8 first, then come back here; the repo goes live
once Pages is on. From the command line, after the branch exists:

```bash
gh api -X POST repos/twomee/Timbre/pages -f 'source[branch]=gh-pages' -f 'source[path]=/'
```

### 7. Post the courtesy issue

Open https://github.com/jaakkopasanen/AutoEq/issues/new, paste the title and
body from [autoeq-courtesy-issue.md](autoeq-courtesy-issue.md) (replace
`<release URL>`), and submit. Or save the body to a file and:

```bash
gh issue create -R jaakkopasanen/AutoEq \
  --title "Heads-up: Timbre, a free iOS EQ that searches AutoEq on demand" \
  --body-file courtesy-body.md
```

If the maintainer or a source objects, remove search in the next release.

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

Then check the published repo and install from it:

```bash
curl -fsS https://twomee.github.io/Timbre/Release
curl -fsS https://twomee.github.io/Timbre/Packages
```

In Sileo, add `https://twomee.github.io/Timbre/`, install Timbre EQ, respring.
