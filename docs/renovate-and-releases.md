# Renovate PRs, the Dependency Dashboard and releases

The maintainer's side of [ADR-0016](adr/0016-renovate-prs-and-prepared-releases.md):
what to do with what Renovate and Dependabot open, and how a merge becomes a
signed release. Nothing merges or tags by itself.

## The Dependency Dashboard

The issue *Dependency Dashboard*, kept up to date by Renovate on each run.

| Section | Means | What to do |
|---|---|---|
| Pending Approval | An upstream major (label `update:major` once it is a PR). | Read the upstream release notes; tick the box to get the PR, or leave it to stay on the old major. A merged major makes the next prepared release a minor one. |
| Open | A PR exists and waits for the maintainer. "Open" means not merged, nothing more. | Review and merge it (below), or close it to skip that version. |
| Awaiting Schedule, Rate-Limited | Renovate's own timing or limits. | Nothing; tick to get the PR now. |
| Errored | A failed lookup. | Tick to retry; one that keeps failing is a config issue in `renovate.json5`. |
| Detected Dependencies | Every marked pin and vendored component it found. | Nothing. |

A PR that CI re-vendored is no longer rebased by Renovate: on a conflict, tick
its rebase box on the Dashboard (CI re-vendors again).

## An open PR

**Renovate, a role pin** (an image, a chart version):

1. Read the upstream release notes from the old version to the new one
   (linked in the PR body).
2. CI green (`ci-ok`).
3. *Squash and merge*, title kept.

**Renovate, a vendored component** (MetalLB, prometheus-operator,
system-upgrade-controller, the Traefik CRDs): `revendor.yml` pushes the
re-vendored files onto the PR.

1. GitHub holds the CI runs of that push: on the PR, *Approve workflows to run*
   (once per pushed commit).
2. Review the upstream diff on the PR, plus the release notes.
3. CI green, then *Squash and merge*.

**Dependabot** (actions, CI tools, test images): CI green, then *Squash and
merge*. Nothing that ships; `prepare-release.sh` ignores these commits and
they do not block a prepared release.

## When a release is needed

A consuming site runs only signed tags, never `main` (ADR-0004). A change
reaches it only through a release; until then it exists for nobody.

| Merged since the last tag | Release? | Version |
|---|---|---|
| A Renovate update of a role pin or a vendored component | Yes, when it should reach the sites; several can wait for one release. Do not let a security fix wait. | Patch; minor if one was an upstream major (`update:major`) |
| A fix in a role (behaviour, a bug) | Yes | Patch |
| A new role, a new optional variable, a new feature behind a default that keeps today's behaviour | Yes | Minor |
| A new required variable, a renamed or removed variable, a changed inventory group | Yes | Major (ADR-0004: SemVer follows the argument specs) |
| Dependabot (actions, CI tools, test images), CI workflows, Molecule scenarios, docs only | No: nothing a site runs changes. It rides along with the next release. | — |

A release that carries only "no" rows is never needed. A commit of the last
row still makes the next release a hand release (`prepare-release.sh` accepts
only Renovate and Dependabot commits since the tag).

## From merged PRs to a release

1. After each merge to `main`, `prepare-release.yml` opens or updates the PR
   `release/next` (version raised in `galaxy.yml`, a CHANGELOG section listing
   the updates). It does so only when every commit since the last tag came
   from Renovate or Dependabot and CHANGELOG.md has no Unreleased notes;
   otherwise release by hand (below).
2. On `release/next`: *Approve workflows to run* (after each update of it),
   CI green. Merge it when the release should happen; several Renovate merges
   can wait for one release.
3. Locally, on an up-to-date `main`:
   `scripts/sign-release.sh vX.Y.Z` (it checks the tree, reproduces every
   vendored file, shows everything since the last signed tag and signs), then
   `git push origin vX.Y.Z`. `release.yml` builds the release.
4. A site that pins this collection by tag takes the new tag on its own
   terms; one with Renovate on its deployment repository gets a PR for it.

**By hand** (a fix or feature since the last tag, or Unreleased notes):
raise `version` in `galaxy.yml` (SemVer per the argument specs, CLAUDE.md),
move the Unreleased notes into the version's CHANGELOG section, merge, then
step 3.
