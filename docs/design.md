# prova-gate: the verdict a pull request can't edit

SOC 2 CM-03 "Proofs Required" requires a check named `Prova` on every pull request to a gated
repository (`prova-gate=true`, set by `secureframe-policies/scripts/enterprise-rulesets/set-prova-gate.sh`).
Today that check is a job in the repository's own workflow, and a `pull_request` run uses the
workflow as the pull request edited it. So a pull request can change what it is checked against
(YP6M-4969, item 1).

This repository holds the workflow the CM-03 ruleset requires through its `workflows` rule, pinned
to a commit. It runs in the target repository but is read from here, so the pull request can't
change it. The repository's own suite still runs where it always has, renamed (for example to
`Prova suite`), because no single workflow can stand up every repository's systems. The verdict
decides from what that suite recorded.

## What the verdict compares

The repository's suite uploads its run record (`.prova/var/last-run.json`, through
`prova-rs/run-action`) as a `prova-results-*` artifact. The verdict reads the records for the pull
request's head commit and the records for its base, and compares them.

<!-- claim: head-records-required -->
A pull request with no run record for its head commit fails, and the failure says how to produce one.

<!-- claim: records-for-head-only -->
A record made for any other commit is refused: a record proves only the commit it names.

<!-- claim: red-head-fails -->
A failed or flaky proof in the head records fails the verdict, naming the proof.

<!-- claim: base-proofs-still-pass -->
Every proof that passed on the base must also pass on the head. A proof that disappears, is
skipped, is deselected or stops running fails the verdict, by name. This is what stops a pull
request from deleting or narrowing its own proofs. It holds in repositories without claims, which
is most of them.

<!-- claim: retirement-is-listed -->
A proof can leave the suite only when the pull request lists it in `.prova/retired.txt`, one proof
per line. That path is one of those that need code-owner review, so a retirement is always
seen by someone other than its author.

<!-- claim: no-baseline-requires-green -->
A base with no run record, or whose records show no proof passing, gives no baseline. The verdict
then passes only a head with no failed or flaky proof and at least one passing, and it says plainly
that there was no baseline to compare against. This is how a repository's first gated pull request
passes; the comparison applies from the next one.

<!-- claim: changed-workflow-warned -->
When a head record comes from a workflow file the pull request changes, the verdict warns, naming
the file. A changed workflow can write any record it likes, so the warning points the code-owner
reviewer at it. The record must still pass: the warning never makes a red head green.

## Claims are read from the base

Where the repository declares claims (`[specs]` in `prova.toml`), the workflow also runs
`prova attest` with the head records, in a checkout of the base. The claims and their `covers`
bindings are then the ones already merged, so a pull request that deletes a claim, or the proof
covering it, is checked against the claim it deleted. A claim the pull request adds is held to it
only once it merges.

## What it doesn't cover

A proof whose body is weakened but whose name is kept still passes. Code-owner review on
`.github/workflows/**`, `prova.toml`, `.prova/**`, `proofs/**` and `docs/design/**` covers that,
and the Change Management Policy describes the control that way.
