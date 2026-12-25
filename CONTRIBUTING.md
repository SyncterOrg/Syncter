# Contributing to Syncter

Thank you for helping. Questions and ideas go to
[Discussions](https://github.com/SyncterOrg/Syncter/discussions); see
[SUPPORT.md](SUPPORT.md). For anything larger than a small fix, open or comment on
an issue first, so that we agree on the approach before you write code.

Before you open a pull request:

1. Read [AGENTS.md](AGENTS.md). It covers the conventions, the regeneration
   step (`./regen_all.sh`) that must run before analysis, tests and builds,
   and the checks every change must pass.
2. Sign the [Contributor License Agreement](CLA.md). We can only merge a
   contribution after its author has agreed to the CLA. Add this line to your
   first pull request's description to agree:

   > I have read the Syncter CLA (CLA.md) and agree to its terms for this and
   > all my future contributions to Syncter.

3. Keep each pull request to one change, with tests for new behaviour. Add a
   line under `Unreleased` in [CHANGELOG.md](CHANGELOG.md) if people notice the
   change.
4. Branch from `main` and name the branch after the change: `feat/…`, `fix/…`
   or `docs/…`.
5. Write commit messages and the pull request title like
   `feat(app): pause a restore`: a type (`feat`, `fix`, `docs`, `design`,
   `test`, `refactor`, `perf`, `build`, `ci`, `chore` or `revert`), the area in
   parentheses, then what changed. `git config commit.template .gitmessage`
   shows the format in your editor. Pull requests are squashed, so the title
   becomes the commit on `main`; a check reads it.
6. Fill in the pull request template. If an AI tool helped, follow the
   [AI policy](AI_POLICY.md): you answer for the whole change.

## Checks

Run `./regen_all.sh` first, then the checks of each part you changed:

```bash
(cd frontend && dart format . && flutter analyze && flutter test)
(cd go && go vet ./cmd/... ./internal/... ./tests/accounts)
(cd go && golangci-lint run --new-from-merge-base=origin/main ./cmd/... ./internal/... ./tests/accounts)
(cd go && go test -race -timeout 50m ./cmd/... ./internal/... ./tests/accounts)
(cd site && bun install && bun run lint && bun run build)
```

The same checks run on GitHub's machines for every pull request, only for the
parts you changed. Every pull request is also checked for secrets, mistakes in the
workflow files and shell scripts, dead links and spelling. `typos.toml` holds the
words that only look wrong.

[golangci-lint](https://golangci-lint.run) reports only the lines that you
changed. When it is wrong about one, say why on that line:
`//nolint:errcheck // the file was only read`.

## Issues and review

Report bugs and ideas with the issue forms. Report a security problem only in
private; see [SECURITY.md](SECURITY.md).

One maintainer reviews and approves each pull request before it merges.
Everyone who takes part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Licence

Syncter is licensed under the GNU Affero General Public License v3.0
(`AGPL-3.0-only`). By contributing, you license your contribution to everyone
under that licence, and you grant SyncterOrg the additional rights in the CLA.

`restic-fork/` stays BSD-2-Clause, and the patch in `forks/` for
`appium-flutter-integration-driver` stays MIT. Changes to those folders are
contributed under that upstream licence.

Never include secrets, credentials or personal data in commits, tests or logs.
