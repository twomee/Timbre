# Courtesy issue for AutoEq (draft)

**Status: draft. The owner posts it, by hand, before the public release**
(step 7 of [checklist.md](checklist.md)). Nobody else posts it.

Where: https://github.com/jaakkopasanen/AutoEq/issues/new

Why: AutoEq's results have no licence (jaakkopasanen/AutoEq#790), and in #1101
the maintainer said he cannot technically give permission to distribute them.
So Timbre does not ask for permission it cannot get. It tells the maintainer
what it does, fetches on demand instead of redistributing (option A in
`docs/superpowers/specs/2026-12-14-timbre-autoeq-release-design.md`), and
offers to remove the feature if asked; the removal is the `AUTOEQ_SEARCH=0`
build switch (CONTRIBUTING.md). Replace `<release URL>` before posting.

---

**Title:** Heads-up: Timbre, a free iOS EQ that searches AutoEq on demand

**Body:**

Hi Jaakko, and thanks for AutoEq. This isn't a request, just a heads-up about
a small project that uses it, so you aren't surprised to see it.

**What Timbre is.** Timbre is a free, MIT-licensed, system-wide parametric
equalizer for jailbroken iPhones: https://github.com/twomee/Timbre. Its app
can search AutoEq for a headphone model and apply the correction.

**How it uses AutoEq.**

- When the user searches, the app downloads `results/INDEX.md` straight from
  this repository on raw.githubusercontent.com. A successful copy is
  refreshed at most once a day per phone, with a conditional request (ETag),
  so an unchanged index costs a 304. After a failed attempt, opening the search
  screen retries it, at most once every 5 minutes while the app keeps running
  (a relaunch can retry at once).
- When the user taps a result, it downloads that one model's
  `ParametricEQ.txt`. One file per user action, nothing in the background.
- Nothing else is fetched, and requests carry only the `Timbre/<version>`
  user agent: no accounts, no analytics.

**Nothing is redistributed.** Timbre's repository and releases contain no
AutoEq results: no bundled index, no mirror, no hosting. Its test fixtures are
synthetic files in the AutoEq format.

**Credits.** Every search result shows its measurement source (and rig when
there is one), and an applied correction keeps "AutoEq · <source>" with it.
The app's About screen credits AutoEq (MIT, with a link to this repo), lists
every measurement source in the index, and says Timbre is not affiliated with
AutoEq or any source. The README says the same.

**Off switch.** Users can turn AutoEq search off in Settings; nothing is
fetched then, and importing a `ParametricEQ.txt` by hand still works.

**If you'd rather it didn't.** If you, or any measurement source, would prefer
Timbre not to search AutoEq this way, say so here and I'll remove search in the
next release. That is already one build switch (`AUTOEQ_SEARCH=0`), built and
checked in CI on every change: it leaves search and all of its network code
out of the app, and keeps only importing a file by hand. Copies already
installed would stop fetching once users update. If you'd like the credits
worded differently, I'm happy to change them too.

First release: <release URL>

Thanks again for the project.
