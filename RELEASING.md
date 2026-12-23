# Releasing

There is no public release yet, and nothing here publishes one by itself.

## Before the first public release

- A page in the app with the licences of the bundled Dart and Go libraries.
- An Android release key, and an Apple Developer ID with notarization. See
  [docs/signing.md](docs/signing.md).
- The GitHub settings below.

## For each release

1. Wait until every check on `main` is green.
2. Run `tool/version.sh <version>`, for example `0.9.1`. It sets the version of the
   app, the CLI, the server, the website and the Helm chart, and raises the build
   number. Before 1.0.0 a release is a public beta. Use plain numbers without
   `-beta`, because the stores take nothing else.
3. In [CHANGELOG.md](CHANGELOG.md), move the lines under `Unreleased` to a new
   heading with the version and the date. Keep an empty `Unreleased` on top.
4. Write an article in `site/content/changelog/` for a change that needs more than
   one line.
5. Build, sign and check the packages. Try each one on a real device: make a backup
   and restore it.
6. Tag the commit with `v<version>` and publish the packages with their SHA-256 checksums.

Never put a certificate, a key or a password into Git.

## GitHub settings

A public repository needs all of these:

- **Actions, runners:** none of our own machines. Anybody can open a pull request
  that changes a workflow, and it would run on that machine.
- **Actions, pull requests from forks:** approval for all external contributors.
- **Branches:** `main` takes changes only through a pull request with green checks.
  Required: `Title, secrets and changed parts`, `Workflow files and docs`,
  `Analyze and test the app` and `Test the engine, CLI and server`. GitHub counts a
  check that was skipped as passed.
- **Security:** private vulnerability reports, secret scanning with push
  protection, Dependabot alerts, and CodeQL for Go and TypeScript.
- **General:** Discussions on, and `site/public/og/home.png` as the social preview.
