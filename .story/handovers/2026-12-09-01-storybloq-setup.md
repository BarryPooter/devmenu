<!-- storybloq-handover v1 -->

# Session Handover

## Worker state

- Storybloq set up on the existing devmenu repo (BarryPooter/devmenu, public). Setup decisions: Windows desktop app, PowerShell 7 + C# 5 launcher, distributed as portable exe via GitHub Releases with a self-updater; no auth, no data store beyond %LOCALAPPDATA%\devmenu; quality checks = build.ps1 parser check (no test suite in the repo yet).
- Phases: v1-00, v1-01, v1-02 capture released work (1.00.00 .. 1.02.01) as completed tickets T-001..T-007. Open phases: quality (T-008, T-009) and next (T-010..T-013).
- REVIEW.md not written (skipped for now; `storybloq validate` warns about it).

## Blocked

- (none)

## Owner rulings

- (none)

## Carried forward

- T-008: move the scratch test harnesses (libtest, updtest, feat-shot, realshot) into tests/; fixes ISS-001 and ISS-002.
- T-010 / T-011: manual checks by the user (updater 1.02.00 -> 1.02.01, sharp text and monitor drag).

## Shipped

- Release 1.02.01: smooth label text (KmLabel), version label with manual update check.
