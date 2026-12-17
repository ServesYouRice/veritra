# CodeQL alerts: dismiss or restructure? (D146 research note)

Status: research for the owner (D146 "handling of the open CodeQL alerts").
Nothing has been dismissed, edited or commented on. Written 2026-12-07
against `main` f10f7f88 and PR #197 head 57a4c0dc.

## Recommendation

One policy for every CodeQL alert:

1. **Shipped code: fix it.** If an alert is in code that reaches a release
   binary (the crypto library, the server, the app, the SDK or
   `veritra-notify`), change the code. None of the open alerts is in
   shipped code.
2. **Test-only code: the owner dismisses it as "Used in tests"**, with a
   comment that says why the code is test-only (`#[cfg(test)]`, a
   `tests/` integration crate, or an archived file that is not compiled).
   This is the route GitHub documents for this case. GitHub's own example
   of a reason to dismiss is "an error in code that's used only for
   testing".
3. **A wrong finding: the owner dismisses it as "False positive"**, with
   the reason.
4. **Change test code only when the change is worth making without the
   scanner.** Dismiss first, so the decision is on record. Then make any
   cleanup in its own commit, with its own reason. A change that only hides
   the pattern (a key built byte by byte, or moved behind a function so the
   data flow is lost) stays forbidden. The one cleanup worth doing is
   optional: the fixture tests should read the keys from the fixture
   `manifest.json` files that already record them (see below).
5. **No path filter for now.** `paths-ignore` is documented and honest.
   Here it would need a new workflow file, it cannot reach Rust's inline
   `#[cfg(test)]` modules, and it would turn off every query on those paths.
   The owner can revisit this if dismissals become a burden (see
   "Path filters").
6. **Process.** Agents never dismiss. A PR that raises CodeQL alerts lists
   each one in its description: the alert number, why the code is
   test-only, and the proposed reason and comment. The owner dismisses.
   This keeps "findings stay open until the owner decides".

For the alerts open now:

- **Dismiss as "Used in tests":** 81, 82, 86, 87, 88, 89, 90 and 91.
- **Dismiss as "False positive":** 85.
- **No action:** 79, 80, 83 and 84. PR #197 deletes the code they point at,
  so they close as fixed when #197 merges. If #197 does not merge, they
  take "Used in tests" like the rest.

## Alerts

All the hard-coded-value alerts are `rust/hard-coded-cryptographic-value`
(CWE-259/321/798/1204, security severity 9.8, shown as "critical"). None of
them is in code that a release binary contains.

| # | Where | Rule | What the code does | Real risk? | Action |
|---|---|---|---|---|---|
| 79 | `crypto/rust/tests/openmls_0_9_state.rs:150` (main) | hard-coded value | `restore(S, 0x75, S_RECORDS)`: opens the OpenMLS 0.9 fixture under the key it was sealed with | No: a `tests/` integration crate, never linked into the library | None. PR #197 removes this test, so the alert closes as fixed on merge. Otherwise (c) "Used in tests" |
| 80 | same file `:151` (main) | hard-coded value | `restore(Q, 0x76, Q_RECORDS)`, the same for the second device | No | Same as 79 |
| 83 | same file `:318` (main) | hard-coded value | `s.seal_changes(&[0x75; 32], 2)`: reseals under 0.10 in the test | No | Same as 79 |
| 84 | same file `:319` (main) | hard-coded value | `RestoreLoader::begin(.., &[0x75; 32], ..)`, the matching restore | No | Same as 79 |
| 81 | `crypto/rust/tests/fixtures/openmls-0.9/generator.rs:20` (main) | hard-coded value | `const S_KEY = [0x75; 32]` in the archived generator of the 0.9 fixtures | No: not compiled at all (Cargo builds only `tests/*.rs`), and it is a record of how the fixture was made | (c) "Used in tests". Do not edit: the file documents a run that cannot be repeated (its header says so) |
| 82 | same file `:21` (main) | hard-coded value | `const Q_KEY = [0x76; 32]` | No | Same as 81 |
| 85 | `sdk/testclient/src/main.rs:32` (main, from PR #195) | `rust/cleartext-logging` | `println!("{line}")` prints the command's one-line JSON result, which for `register` holds `session.account_id()` | No. CodeQL's name heuristic treats "account" as account information. The value is an opaque, server-assigned id, not a secret. It goes to stdout as the program's result, not to a log, and the e2e test reads it (`mobile/test/sdk_demo_e2e_test.dart:84`). The binary is test-only and is never built by `release.yml` or uploaded by CI | (c) "False positive" |
| 86 | `crypto/rust/tests/openmls_0_9_state.rs:124` (PR #197) | hard-coded value | `for (identity, key, ..) in [(S, 0x75, ..), (Q, 0x76, ..)]` then `RestoreLoader::begin(.., &[key; 32], ..)`: checks that the genuine 0.9 (Ed25519) records are refused | No: integration test | (c) "Used in tests". Optional (b) below |
| 87 | same line (PR #197) | hard-coded value | The second literal on the same line (two sources) | No | Same as 86 |
| 88 | `crypto/rust/src/mls/state.rs:360` (PR #197) | hard-coded value | Key `[0x71; 32]` of the checked-in `state-v2/source.bin` fixture, inside `#[cfg(test)] mod tests` (state.rs:332) | No: compiled only under `cfg(test)` | (c) "Used in tests". Optional (b) below |
| 89 | `crypto/rust/src/mls/state.rs:368` (PR #197) | hard-coded value | Key `[0x73; 32]` of `state-v3/source.bin`, same test | No | Same as 88 |
| 90 | `crypto/rust/src/mls/records_tests.rs:636` (PR #197) | hard-coded value | `migrate_v3(.., &[0x71; 32], 41, v2)`: the migration refuses the classical v2 fixture. The module is gated by `#[cfg(test)]` at `records.rs:948` | No | (c) "Used in tests". Optional (b) below |
| 91 | `crypto/rust/tests/d145_pq_sizes.rs:259` (PR #197) | hard-coded value | `seal_changes(&[0x55; 32], 1)`: only measures sealed sizes, and the key value plays no part | No | (c) "Used in tests". No restructuring: nothing to improve |

### Dismissal text (each under 280 characters)

- **Used in tests**, for `tests/` files (79, 80, 83, 84, 86, 87, 91):
  "Integration test crate (crypto/rust/tests/), not linked into the
  library. The value is a fixed test key; checked-in fixtures were sealed
  under it (key also in the fixture manifest.json). No release binary
  contains it."
- **Used in tests**, for `#[cfg(test)]` code (88, 89, 90):
  "Inside #[cfg(test)] (state.rs:332 / records.rs:948), so it is compiled
  only for cargo test. Fixed key of the checked-in state-v2/v3 fixture,
  recorded in tests/fixtures/state-v*/manifest.json. Not in any release
  build."
- **Used in tests**, for the archived generator (81, 82):
  "Archived generator for tests/fixtures/openmls-0.9. It is not compiled
  (Cargo builds only tests/*.rs) and is kept unchanged as the record of a
  one-time run. Fixed test keys; also in manifest.json."
- **False positive** (85):
  "account_id is an opaque server-assigned identifier, not a secret. It is
  the test client's JSON result on stdout (read by
  sdk_demo_e2e_test.dart:84), not a log line. The binary is test-only and
  never released."

### The optional restructuring (b), and why it is not disguise

The fixture keys already live in the fixture manifests:
`tests/fixtures/state-v2/manifest.json` (`source_key_hex` = 0x71...),
`state-v3/manifest.json` (0x73...) and `openmls-0.9/manifest.json`
(`q.state_key_hex` 0x76..., `s.state_key_hex` 0x75...). The tests repeat
them as literals:

- `openmls_0_9_state.rs` already parses that manifest (`manifest()`, and at
  line 128 it reads `signing_public_key` from it), but it writes 0x75/0x76
  inline on line 124.
- `state.rs:356-370` and `records_tests.rs:633-641` each repeat the same
  (account, device, key, counter) tuple for the v2/v3 fixtures.

Reading each tuple from its manifest through one small test-only loader
gives one source of truth, removes the copy-and-drift risk, and makes the
tests use the documented provenance. A reviewer would ask for it even with
no scanner. It is still optional, it belongs in its own commit after the
dismissals, and it must not be sold as "fixing" the alerts.

Not recommended:

- **Changing `generator.rs`.** It is an archive and must match the run that
  produced the fixture.
- **A repository-wide "derive keys from labelled seeds" helper.** There are
  dozens of `[0xNN; 32]` test keys across `crypto/rust/src` (for example
  `history.rs`, `link_v3.rs` and `l2_frank_tests.rs`). Rewriting them all
  is churn whose main effect would be to change what the scanner sees. If
  it were ever done, the honest reason would be distinct keys per role, to
  catch key-confusion bugs, and not the alerts.

## Path filters (`paths-ignore`)

- The repository has **no CodeQL workflow or config file**. `.github/`
  holds only `ci.yml`, `release.yml`, `repro.yml` and `rust-policy.yml`.
  CodeQL runs as **default setup**:
  `GET /repos/.../code-scanning/default-setup` returns `state: configured`,
  languages actions, go, python and rust, query suite `default`, weekly.
  The `Analyze (rust)` and other check runs on 57a4c0dc come from it.
- Default setup lets you edit only the languages, the query suite and the
  threat model. A config file (which could hold `paths-ignore`) can be
  attached to default setup only through the `github-codeql-config-file`
  repository property. Repository properties are created per
  organization, and `ServesYouRice/veritra` belongs to a **user** account
  (`owner.type: User`), so that route is closed.
  `GET .../properties/values` returns 404.
- So a path filter means switching to **advanced setup**: a new CodeQL
  workflow plus a config file. That is a fifth workflow, against the
  handbook's "four GitHub workflows run on purpose" (D31, OWN-19), and so
  an owner decision.
- `paths-ignore` works for Rust because Rust is analysed without a build
  ("build-mode none"). But it filters by file, so it cannot exclude inline
  `#[cfg(test)] mod tests` blocks (88, 89), and Rust puts unit tests
  inline. Dismissals would still be needed.
- It also turns off every query on those paths, not only this rule.
- Excluding the rule itself (`query-filters: exclude:
  rust/hard-coded-cryptographic-value`) would also drop it for shipped
  code. Not acceptable.
- GitHub already labels alerts in test paths as "Test" by file path. That
  is the documented way to tell test findings apart, and the dismissal
  comment records the rest.

Verdict: path filters are a legitimate, documented tool, not evasion. Here
they cost a new workflow and still leave inline test modules to dismiss.
Keep default setup and dismiss with reasons. Revisit only if crypto PRs
keep raising many alerts. Restructured test code gets a new fingerprint,
so it raises fresh alerts: 88 and 89 are the rewritten form of older
`state.rs` fixture-key lines.

## Evidence

- **Alert list.** `gh api .../code-scanning/alerts` returns 403
  ("Resource not accessible by integration"): the session's GitHub App
  token lacks `security_events: read`. The table was rebuilt from:
  - the CodeQL check run on 57a4c0dc (id 146277762340: "6 new alerts
    including 6 critical") and its annotations;
  - the `github-advanced-security[bot]` review comments on PRs #197, #195
    and #194, which link alerts 79-91.

  Alerts raised only by the scheduled scan on `main` would not appear
  there. **The owner should check the Security tab (`is:open
  tool:CodeQL`) against this table before dismissing.**
- **Earlier alerts.** Alerts of the same rule were raised on test code in
  PRs #98, #100, #129, #142-144, #155, #160 and #179 (alerts 38, 42 and
  64-67, 78) and for cleartext logging in #175 (76). They are not among
  the known open ones, but their code is still on `main` (for example
  `tests/rejoin_after_removal.rs:16` `STATE_KEY = [7; 32]` and
  `tests/d70_seal_cost.rs:16`), so they were most likely dismissed
  earlier. This is an inference: the alert states could not be read.
- **Not a merge or release gate.** `main` has no branch protection and no
  rulesets. `scripts/check-ci-evidence.py:15-23` requires only `ci.yml`
  jobs (server, crypto, mobile, mobile-ios, compose-smoke, licenses,
  vulnerabilities). The red CodeQL check therefore blocks nothing, but it
  should be dealt with by decision, not left red.
- **Test-only gating.**
  - `state.rs:332` `#[cfg(test)] mod tests`, and `records.rs:948-949`
    `#[cfg(test)] #[path = "records_tests.rs"]`.
  - `crypto/rust/Cargo.toml` builds the lib as rlib, staticlib and cdylib,
    and test modules are excluded from it.
  - The `tests/fixtures/openmls-0.9/generator.rs` header says "is not part
    of the crate".
  - `sdk/testclient/Cargo.toml` describes itself as "never shipped".
    `release.yml` builds only the Go server and its image. CI uploads demo
    app bundles and coverage only (`ci.yml` upload steps), never the test
    client.
- **The rule.** `rust/hard-coded-cryptographic-value` treats any literal,
  array literal or `[x; n]` repeat that flows into a key, IV, nonce, salt
  or password sink as a source. It has no test-code exception
  (`HardcodedCryptographicValueExtensions.qll`). `rust/cleartext-logging`
  flags names matching "account" as account information
  (`SensitiveDataHeuristics.qll` `maybeAccountInfo`). This explains both
  findings without any defect in our code.

## Sources

docs.github.com could not be reached from this session (DNS blocked), so
the GitHub Docs pages were read from their source in `github/docs` at
commit cf92b110 (2026-12-07). The URLs are the published pages for those
files.

- Dismissing alerts: "dismissed in all branches", reason recorded,
  optional comment, "choose the correct dismissal reason"; examples
  include "code that's used only for testing":
  https://docs.github.com/en/code-security/how-tos/manage-security-alerts/manage-code-scanning-alerts/resolve-alerts#dismissing-alerts
- Resolution values `false-positive`, `used-in-tests`, `wont-fix` and
  `fixed`:
  https://docs.github.com/en/code-security/reference/security-at-scale/overview-dashboard-filters
- Dismissal comment through the REST API (`dismissed_comment`):
  https://docs.github.com/en/rest/code-scanning/code-scanning#update-a-code-scanning-alert
- "Test" label for alerts in test code, assigned by file path:
  https://docs.github.com/en/code-security/concepts/code-scanning/code-scanning-alerts#about-labels-for-alerts-that-are-not-found-in-application-code
- `paths` and `paths-ignore` in the CodeQL config file, for interpreted
  languages or no-build analysis (C/C++, C#, Java, Rust):
  https://docs.github.com/en/code-security/reference/code-scanning/workflow-configuration-options#specifying-directories-to-scan
- What default setup can be customised with, and when advanced setup is
  needed:
  https://docs.github.com/en/code-security/concepts/code-scanning/setup-types#customization-of-default-setup
- A config file on default setup goes through the
  `github-codeql-config-file` property:
  https://docs.github.com/en/code-security/how-tos/find-and-fix-code-vulnerabilities/manage-your-configuration/edit-default-setup#customizing-default-setup-with-a-configuration-file
- That property must be "created manually for your organization":
  https://docs.github.com/en/code-security/concepts/code-scanning/repository-properties
- CodeQL query sources at github/codeql 39a387ab:
  - https://github.com/github/codeql/blob/39a387ab97041084255562385756008ec67cbc74/rust/ql/src/queries/security/CWE-798/HardcodedCryptographicValue.ql
  - https://github.com/github/codeql/blob/39a387ab97041084255562385756008ec67cbc74/rust/ql/lib/codeql/rust/security/HardcodedCryptographicValueExtensions.qll
  - https://github.com/github/codeql/blob/39a387ab97041084255562385756008ec67cbc74/shared/concepts/codeql/concepts/internal/SensitiveDataHeuristics.qll
