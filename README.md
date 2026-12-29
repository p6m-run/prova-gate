# prova-gate

SOC 2 CM-03 "Proofs Required": the verdict workflow the CM-03 ruleset requires, which a pull
request can't edit (YP6M-4969).

A gated repository (`prova-gate=true`, set by
`p6m-run/secureframe-policies/scripts/enterprise-rulesets/set-prova-gate.sh`) runs its own Prova
suite as it always has, under a name other than `Prova`, and uploads its run record with
`prova-rs/run-action`. The ruleset runs [`verdict.yaml`](.github/workflows/verdict.yaml) from this
repository, pinned to a commit. Its job, named `Prova`, passes only when:

- the head commit has run records, and every record is for that commit;
- no proof failed or was flaky on the head;
- every proof that passed on the base also passes on the head, unless the pull request lists it in
  `.prova/retired.txt`;
- where the repository declares claims, `prova attest` passes with the base's claims and the
  head's records.

What it guarantees, and what it leaves to code-owner review, is in [docs/design.md](docs/design.md).

## Layout

| Path | What it is |
|---|---|
| `.github/workflows/verdict.yaml` | The required workflow: the `Prova` check |
| `.github/workflows/proofs.yaml` | This repository's own suite (`Prova suite`) |
| `scripts/collect.sh` | Gathers a commit's `prova-results-*` records |
| `scripts/compare.sh` | Compares the head's records with the base's |
| `docs/design.md` | The claims the verdict makes |
| `proofs/` | The proofs of those claims |

## Running the proofs

```sh
prova         # the suite
prova owed    # every claim in docs/design.md is covered
```

The repository is public because 41 of the 45 gated repositories are, and GitHub Actions won't let
a public repository run a workflow stored in a private or internal one. It holds no secrets.
