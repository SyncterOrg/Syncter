# Contributing to Syncter

Thank you for helping. Before you open a pull request:

1. Read [AGENTS.md](AGENTS.md). It covers the conventions, the regeneration
   step (`./regen_all.sh`) that must run before analysis, tests and builds,
   and the checks every change must pass.
2. Sign the [Contributor License Agreement](CLA.md). We can only merge a
   contribution after its author has agreed to the CLA. Add this line to your
   first pull request's description to agree:

   > I have read the Syncter CLA (CLA.md) and agree to its terms for this and
   > all my future contributions to Syncter.

3. Keep each pull request to one change, with tests for new behaviour.
4. Branch from `main` and name the branch after the change: `feat/…`, `fix/…`
   or `docs/…`.
5. Write commit messages and the pull request title like
   `feat(app): pause a restore`: a type (`feat`, `fix`, `docs`, `design`,
   `test`, `refactor`, `perf`, `build`, `ci`, `chore` or `revert`), the area in
   parentheses, then what changed. `git config commit.template .gitmessage`
   shows the format in your editor. Pull requests are squashed, so the title
   becomes the commit on `main`; a check reads it.

Checks run on GitHub's machines for every pull request. Only the parts you
changed are tested: the app, the engine with the CLI and server, or the website.

Report bugs and ideas with the issue forms. Report a security problem only by
mail; see [SECURITY.md](SECURITY.md).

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
