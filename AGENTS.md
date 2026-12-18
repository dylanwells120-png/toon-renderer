# AGENTS.md

## Versioning — every update bumps the version

Dylan's rule (2026-12-18): the version number must change with every update
pushed to `main`, so he can see at a glance that an update landed.

- Before committing any update for `main`, run `scripts/bump_version.sh`
  (`patch` for fixes/small changes, `minor` for new features, `major` for big
  releases). It edits `Sources/ToonCore/Version.swift` and always increments
  the build number.
- Include the version bump in the same commit as the update (or its own
  commit in the same push — but never push an update without one).
- The version shows in the window title/version label and About panel, and
  `scripts/install_app.sh` copies it into the app bundle's Info.plist.
