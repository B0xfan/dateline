# Dateline

Calendar app for Mac, iPhone and Apple Watch. Shared logic in `Sources/DatelineCore`, Mac app in `Sources/Dateline`, iPhone and Watch in `iPhone/`.

## Rules
- Load the `mac-and-iphone-apps` skill before any Dateline code job (`apple-watch-apps` for the Watch).
- Never compile, `--render` or `--selftest` on John's Mac. Edit locally, push, and let the cloud build check it: it runs on every push to main, or start one on a branch with `scripts/cloud-build.sh [branch]`. Pictures come from its `mac-shots`, `ios-shots` and `watch-shots` artifacts. A hook in `.claude/settings.json` blocks local builds.
- Tests, self-tests and pictures use sample data only. They never read or write the live app's saved settings or John's real calendars.
- New pure logic gets a check in the self-test (`--selftest`), which the cloud build runs.
- Releases: `scripts/cloud-release.sh` (Mac) and `scripts/phone-submit.py` (iPhone). The iPhone version number moves up while one is in App Store review (handled inside `phone-submit.py`).
