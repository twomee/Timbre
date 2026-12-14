# Name check: "Timbre"

Spec §5.8 blocker 3: is the name free among jailbreak packages, and is there a
conflicting trademark for audio software? Checked on **2026-12-14** by the
release-readiness task. Not legal advice; the owner decides.

Package identity: `Package: com.timbreeq.tweak`, `Name: Timbre EQ`.

## Default Sileo / Zebra repos

Each repo's full package index was downloaded and searched, case-insensitively,
for "timbre" in any field (Package, Name, Description, Author...).

| Repo | Index searched | Packages in it | Result |
|---|---|---|---|
| Chariz | https://repo.chariz.com/Packages.bz2 | 1327 | no match |
| Havoc | https://havoc.app/Packages.bz2 | 3829 | no match |
| BigBoss | http://apt.thebigboss.org/repofiles/cydia/dists/stable/main/binary-iphoneos-arm/Packages.bz2 | 9978 | no match |
| Procursus | https://apt.procurs.us/dists/1800/main/binary-iphoneos-arm64-rootless/Packages.xz | - | **not checked**: the server answered 403 with a Cloudflare "Attention Required" bot check, which this task does not get around |

Partial substitute for Procursus: the list of build recipes in
https://github.com/ProcursusTeam/Procursus/tree/main/makefiles (614 entries at
commit `b6185221bf1ce3dda8b4baeee61e75e3f7c7d399`, read through the GitHub API)
has no entry containing "timbre". Procursus ships command-line tools and
libraries, so a clash there is unlikely, but the index itself was not read.
Owner: open the Packages URL above in a browser to confirm.

## Canister (cross-repo package search)

| Search | Result |
|---|---|
| https://api.canister.me/v2/jailbreak/package/search?q=timbre (the API behind https://canister.me) | `count: 0`, no packages (response dated 2026-12-14T18:10:56Z) |

## USPTO trademark search ("Timbre", class 9, audio software)

**Not checked** in the official database. USPTO Trademark Search
(https://tmsearch.uspto.gov/search/search-results?query=timbre) renders its
results with JavaScript, so the page came back empty to a non-browser fetch,
and its backend API refused a direct query (HTTP 405). Owner: run the search
in a browser, filter to live marks in class 9, and record the result here.

For context only (third-party aggregators, may be out of date; not a
substitute for the search above), a web search on 2026-12-14 found these
"Timbre" marks, none of them reported live for software:

| Mark | Serial / reg. | Reported status | Goods | Source |
|---|---|---|---|---|
| TIMBRE | 85740836 | registered class 9 (2013), cancelled 2019 | not listed | https://markinton.com/trademark/timbre-85740836 |
| TIMBRE SOUND | 77728217 | abandoned 2010 | loudspeakers, headphones | https://trademark.justia.com/777/28/timbre-sound-77728217.html |
| TIMBRE SOUND SOLUTIONS | 97618127 | not stated in the result | not stated | https://trademark.justia.com/976/18/timbre-sound-97618127.html |
| TIMBRE ACOUSTICS | 86363612 | abandoned | not stated | https://trademarks.justia.com/863/63/timbre-86363612.html |
| TIMBRE SCIENCE | 85696349 | abandoned | not stated | https://trademark.justia.com/856/96/timbre-85696349.html |
| TIMBRE LOCK | reg. 2989272 | cancelled 2016 | not stated | https://trademark.justia.com/784/03/timbre-78403647.html |
| TIMBRE (Timbre Technology, Inc.) | 1990s | not stated | amplifiers, DACs, CD players (hardware) | https://trademarks.justia.com/owners/timbre-technology-inc-662445 |

## Summary

- Jailbreak repos: no "Timbre" package in Chariz, Havoc, BigBoss or Canister;
  Procursus not checked (bot wall).
- Trademark: not checked in USPTO's own database. Aggregators show only dead
  or hardware "Timbre" marks, which is a hint, not a clearance.
- Status of blocker 3: **open** until the owner runs the two checks marked
  "not checked" above.
