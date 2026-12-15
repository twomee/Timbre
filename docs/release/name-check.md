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
| Procursus | https://apt.procurs.us/dists/iphoneos-arm64-rootless/1800/main/binary-iphoneos-arm64/Packages.xz (MD5 `d09e815c34632bd864361d8daab98f23`, matching the suite's `Release` file) | 1367 | no match (checked 2026-12-15; "timbre" and "timbreeq" both 0) |

The 2026-12-14 attempt used a wrong path and met a Cloudflare bot check; on
2026-12-15 the suite's `Release` file pointed to the index above, which
downloaded normally.

## Canister (cross-repo package search)

| Search | Result |
|---|---|
| https://api.canister.me/v2/jailbreak/package/search?q=timbre (the API behind https://canister.me) | `count: 0`, no packages (response dated 2026-12-14T18:10:56Z) |

## USPTO trademark search ("Timbre")

Searched on **2026-12-15** in USPTO Trademark Search
(https://tmsearch.uspto.gov), wordmark "timbre", live and dead marks, all
classes: **52 results**, all read.

**Live marks for software (class 9):** one owner.

| Mark | Serial | Status | Goods | Owner |
|---|---|---|---|---|
| TIMBRE GAMES | 97214903, 97214911 | live, registered | class 9: downloadable computer game software; class 42 | TGS Holdings Ltd (Canada) |

**Other live marks** (not software): RHYTHM & TIMBRE (class 15, instrument
accessories), TIMBRE (class 44, spa), TIMBRE (class 35, marketing, pending),
TIMBRE (class 33, wine), TIMBRE MATCH (class 15, drum shells), TIMBRE LOVE
(class 41, podcasts, pending), TIMBRE SOUND SOLUTIONS (class 41, audio
equipment rental), TECOLOTE TIMBRE (class 40, pending).

**Dead class 9 marks** (cancelled or abandoned), for context: TIMBRE (audio
amplifiers, 74474468), TIMBRE (software, 73650842), TIMBRE (mobile app
software, 85740836), TIMBRE ACOUSTICS, TIMBRE-MATCH (Lucasfilm, sound
enhancement), TIMBRE SOUND, TIMBRE SCIENCE, TIMBRE TUMBLER, TIMBRE LOCK,
TIMBREAI, TIMBRETEK, TRUTH IN TIMBRE.

Reading (not legal advice): the only live software mark is TIMBRE GAMES, for
games. Timbre EQ is a free, non-commercial audio utility distributed in
jailbreak repos, and its package name is "Timbre EQ", so the goods and the
names differ. The risk looks low, but it is not zero: both are class 9
downloadable software. If the project ever goes commercial or onto an app
store, ask a trademark lawyer first.

## Summary

- Jailbreak repos: no "Timbre" package in Chariz, Havoc, BigBoss, Procursus
  or Canister.
- Trademark: USPTO searched 2026-12-15. One live software mark, TIMBRE GAMES
  (class 9, games); no live mark for audio software or audio hardware.
- Status of blocker 3: **checks done**. Recommendation: keep the name for a
  free jailbreak release (owner's call); revisit before any commercial or
  app-store release.
