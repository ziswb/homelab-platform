# Continuous update workflow — homelab-platform

How upstream updates get into this collection and from there to a site:
what runs by itself, what the operator (the maintainer) does, and why. Same
structure in all three repositories of the homelab
(`docs/continuous-update-workflow.md` in infrastructure and pvlogger-msa).
Decisions behind it: ADR-0004 (releases are signed tags, SemVer),
ADR-0012 (vendored upstream files), ADR-0015 (Dependabot), ADR-0016
(Renovate and prepared releases).

## 1. The three repositories at a glance

```
pvlogger-msa      ── tag chart/vX.Y.Z ──┐
                                        ├─> infrastructure: Renovate PR for the pin ─> deployed
homelab-platform  ── signed tag vX.Y.Z ─┘
```

Both public repositories release; only **infrastructure** (the private
deployment repository of the reference site) deploys. A merge here changes
nothing at a site until a signed release tag arrives there as a Renovate PR.

| | infrastructure | pvlogger-msa | homelab-platform (this repo) |
|---|---|---|---|
| Hosted on | Forgejo on the central host (private) | GitHub (public) | GitHub (public) |
| Renovate | self-hosted on the central host, hourly | Mend app, Saturdays 00–06 Zurich time | Mend app, no schedule |
| Dependabot | — | GitHub Actions pins | Actions, CI tools, test images |
| Who merges | the deployer (auto tier) or the operator | the operator | the operator |
| A merge on `main` … | is deployed (auto, approve) or deployed by the operator (manual) | changes nothing in production | changes nothing in production |
| Release | none: `main` is what runs | tag `chart/vX.Y.Z`: images + chart on GHCR | signed tag `vX.Y.Z`: GitHub Release |
| Reaches production via | itself | a PR in infrastructure for its chart pin | a PR in infrastructure for its pin in `ansible/requirements.yml` |

Why the signature: a site may apply this collection's patch releases
unattended and accepts only tags the maintainer signed. The signature is
the one gate between anything automated here and a running cluster, so
nothing CI or Renovate does may create a tag.

## 2. Who does what

Automatic steps are marked **[auto]**, the operator's **[you]**.

1. **[auto] Renovate** (`renovate.json5`, no schedule: PRs follow upstream
   releases closely) opens one PR per update of a pin marked `# renovate:`
   (in templates `{# renovate: … #}`) or of a vendored component (MetalLB,
   prometheus-operator, system-upgrade-controller, the Traefik CRDs). Majors
   wait on the Dashboard (section 3).
2. **[auto] Dependabot** (`.github/dependabot.yml`) opens weekly PRs,
   Saturdays: GitHub Actions, CI tools (`.github/requirements-ci.txt`), test
   images (patch only).
3. **[auto] `revendor.yml`** rewrites a vendored component on its Renovate
   PR with `scripts/refresh-vendored.sh`, so the PR shows the real upstream
   diff and `main` never holds a header that does not match its file.
4. **[auto] CI** on every PR, ending in `ci-ok`. Runs started by a push
   from a workflow (re-vendoring, the release PR) wait for **[you]** to
   click *Approve workflows to run*.
5. **[you] Review and merge** (section 4).
6. **[auto] `prepare-release.yml`** opens or updates the PR `release/next`
   after a merge, when it can (section 5).
7. **[you] Merge the release PR, sign and push the tag**; **[auto]**
   `release.yml` publishes the GitHub Release.
8. **[auto] infrastructure's Renovate** opens a PR for the new tag there;
   its deployer installs the collection only from a tag whose signature it
   checked (section 5, last step).

## 3. The Dependency Dashboard

The issue *Dependency Dashboard*, rewritten by Renovate on each run.

| Section | Means | What to do |
|---|---|---|
| Pending Approval | An upstream major (label `update:major` once it is a PR). | Read the upstream release notes, then tick the box to get the PR, or leave it to stay on the old major. |
| Open | A PR exists. "Open" means only *not merged yet*. | Section 4. |
| Awaiting Schedule, Rate-Limited | Renovate's own timing or limits. | Nothing; tick to get the PR now. |
| Errored | A failed lookup. | Tick to retry; one that keeps failing is a config issue. |
| Detected Dependencies | Every marked pin and vendored component. | Nothing. |

A PR that CI re-vendored is no longer rebased by Renovate: on a conflict,
tick its rebase box here (CI re-vendors again).

## 4. Pull requests: states and what to do

**What the PR shows:** the check `ci-ok`, possibly *Approve workflows to
run* (runs held by GitHub), the label `update:major`, Renovate's release
notes in the body.

- **Renovate, a role pin** (image, chart version): read the upstream
  release notes from the old version to the new; `ci-ok` green; *Squash and
  merge*, title kept. A pin in `defaults/main.yml` is also the default in the
  role's `meta/argument_specs.yml` and README, which Renovate does not touch:
  the structure check fails until a commit on the PR updates both (and any
  comment that describes the version, such as the operator a chart installs).
  The PR stays Renovate's, so the release is still prepared.
- **Renovate, a vendored component:** *Approve workflows to run* after
  `revendor.yml` pushed; review the upstream diff on the PR and the release
  notes; `ci-ok` green; *Squash and merge*.
- **`update:major`:** as above, and read the upstream upgrade guide against
  the role's values: the release it ends up in becomes a minor one.
- **Dependabot:** `ci-ok` green, *Squash and merge*. Ships nothing.
- **`release/next` ("Release vX.Y.Z"):** section 5.
- **Close** a PR to skip a version: Renovate does not reopen it.

## 5. Releasing

**When a release is needed:** a site runs only signed tags, never `main`,
so a change reaches it only through a release.

| Merged since the last tag | Release? | Version (ADR-0004) |
|---|---|---|
| A Renovate update of a role pin or a vendored component | Yes, when it should reach the sites; several can wait for one release, a security fix should not | Patch; minor if one was `update:major` |
| A fix in a role | Yes | Patch |
| A new role, a new optional variable or feature | Yes | Minor |
| A new required variable, a renamed or removed variable, a changed inventory group | Yes | Major |
| Dependabot, CI, Molecule scenarios, docs only | No: nothing a site runs changes; it goes along with the next release | — |

**What a release is:** the git tag `vX.Y.Z`, signed, on a commit of `main`
whose `galaxy.yml` says `version: X.Y.Z` and whose `CHANGELOG.md` has a
section `## X.Y.Z`. There is no Galaxy upload; sites install from the tag.

**Prepared by CI** — when every commit since the last tag came from a
Renovate or Dependabot PR and `CHANGELOG.md`'s `## Unreleased` is empty:

1. **[auto]** After each merge, `prepare-release.sh` writes the branch
   `release/next`: `galaxy.yml`'s version raised, the install example in
   README.md set to the new tag, a CHANGELOG section listing the Renovate
   PRs. It opens or updates the PR "Release vX.Y.Z".
2. **[you]** On that PR: *Approve workflows to run*, `ci-ok` green,
   *Squash and merge*.
3. **[you]** Locally: `git pull && scripts/sign-release.sh vX.Y.Z`. It
   refuses a dirty tree, a commit not on `origin/main`, a version mismatch;
   reproduces every vendored file byte for byte; shows everything since
   the last signed tag (only vendored files, NOTICE, CHANGELOG and version
   lines: confirm with `y`; anything else in full: type the version); signs
   and verifies the tag. It does not push.
4. **[you]** `git push origin vX.Y.Z`.
5. **[auto]** `release.yml` checks `galaxy.yml` and the CHANGELOG section
   against the tag, builds the collection and publishes a GitHub Release
   with that section and the tarball.

**By hand** — any other commit since the last tag (a fix, a feature, docs,
Unreleased notes, a merge commit with changes of its own); CI then prepares
nothing, says why in its log and closes an open "Release vX.Y.Z" PR, whose
list of updates no longer matches `main` (never merge a stale one). A merge
that only brings an older `main` up to date (a plain `git pull` that merged
instead of fast-forwarding) does not count; `git pull --ff-only` avoids it:

1. **[you]** On a branch: raise `version:` in `galaxy.yml`; in
   `CHANGELOG.md` add `## X.Y.Z` below an empty `## Unreleased` and move
   the notes into it (with the Renovate PRs as `- Updated: … (#N)`); set
   the README install example to `vX.Y.Z`. PR, `ci-ok` green, *Squash and
   merge*.
2. **[you]** Steps 3–5 above.

From the next tag on, CI prepares releases again.

**At the site** (infrastructure): Renovate opens a PR for the new tag,
`tier:auto` for a patch (deployed after three days unless a role listed
under `approve_roles` changed), `tier:approve` for a minor or major.

## 6. What Renovate does not cover

- Upstream components without a marker: a new pin gets a `# renovate:`
  marker in the same change.
- Vendored files are never edited by hand: only
  `scripts/refresh-vendored.sh <component> <version>`, which also writes
  the header and NOTICE.
- The Molecule platforms, the supported OS releases and Ansible itself:
  deliberate changes, with their own release notes.

## 7. When something fails

| What | What to do |
|---|---|
| `ci-ok` red on a Renovate PR | Read the role's change against upstream; fix on the branch (a re-vendored PR: tick its rebase box afterwards) or close the PR. |
| `revendor.yml` refuses a PR | The PR changes more than re-vendoring writes: close it and check `renovate.json5`. |
| `sign-release.sh` refuses | It says why (not on `origin/main`, version or CHANGELOG mismatch, vendored file not reproducible). Fix on `main`, then sign. |
| A released version is wrong | A new version; a pushed signed tag is never moved. Sites go back by pinning the previous tag. |

## 8. Routine

- **Weekend** (Dependabot's Saturday PRs): merge the green PRs, approve
  held workflow runs, decide on *Pending Approval*.
- **When a role-pin update or a fix was merged:** release (section 5); the
  site then gets its PR.

## 9. Reference

`renovate.json5`, `.github/dependabot.yml`, `.github/workflows/revendor.yml`,
`prepare-release.yml`, `release.yml`, `scripts/prepare-release.sh`,
`scripts/sign-release.sh`, `scripts/refresh-vendored.sh`, `CHANGELOG.md`,
ADR-0004, ADR-0012, ADR-0015, ADR-0016.
