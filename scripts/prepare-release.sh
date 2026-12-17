#!/usr/bin/env bash
# Prepare a release PR from the Renovate PRs merged since the last tag
# (ADR-0016): branch release/next from main with galaxy.yml's version raised
# and a CHANGELOG section listing the updates. It never tags: the maintainer
# merges the PR, runs scripts/sign-release.sh vX.Y.Z on main and pushes the
# signed tag (ADR-0004).
#
# A patch release, or a minor one if a merged PR carries the label
# `update:major` (an upstream major). Nothing is prepared when a commit since
# the last tag came from anyone but Renovate or Dependabot (the maintainer
# releases by hand), when CHANGELOG.md's Unreleased section is not empty, or
# when main already holds a version that has no tag yet. In each of these
# cases an open release PR no longer matches main: it is closed, so that a
# stale list of updates is never merged as release notes.
#
# A merge commit whose tree equals one of its parents' (a `git pull` that
# merged main into an older main) changes nothing and is not counted; the PRs
# it brings in are, wherever they sit in the history. Any other merge commit
# counts as the maintainer's.
#
# Usage: scripts/prepare-release.sh   (in CI: .github/workflows/prepare-release.yml)
# Needs git, gh (GH_TOKEN), python3; GITHUB_REPOSITORY=<owner>/<repo>.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
BRANCH=release/next
note() { echo "prepare-release: $*"; }
# Stop without preparing; close a release PR that main has moved past.
stop() {
    note "$1"
    local open
    open=$(gh pr list --head "${BRANCH}" --state open --json number --jq '.[0].number // empty')
    if [[ -n "${open}" ]]; then
        gh pr close "${open}" --delete-branch --comment "Closed by prepare-release.sh: $1. Its list of updates no longer matches main; release by hand (docs/continuous-update-workflow.md, section 5)."
        note "closed the stale release PR #${open}"
    fi
    exit 0
}

git fetch -q origin main --tags
LAST=$(git describe --tags --abbrev=0 --match 'v[0-9]*' origin/main)
on_main=$(git show origin/main:galaxy.yml | sed -n 's/^version: *//p')
[[ "v${on_main}" == "${LAST}" ]] ||
    stop "main holds ${on_main}, the last tag is ${LAST}: v${on_main} awaits its signed tag"

for m in $(git rev-list --merges "${LAST}..origin/main"); do
    tree=$(git rev-parse "${m}^{tree}")
    same=""
    for p in $(git rev-list --parents -n1 "${m}" | cut -d' ' -f2-); do
        [[ "$(git rev-parse "${p}^{tree}")" == "${tree}" ]] && same=1
    done
    [[ -n "${same}" ]] ||
        stop "${m:0:10} is a merge commit with changes of its own: the maintainer releases by hand"
done
commits=$(git rev-list --reverse --topo-order --no-merges "${LAST}..origin/main")
[[ -n "${commits}" ]] || { note "nothing since ${LAST}"; exit 0; }

entries="" bump=patch seen=","
for c in ${commits}; do
    pr=$(gh api "repos/${GITHUB_REPOSITORY}/commits/${c}/pulls" \
        --jq '[.[] | select(.merged_at != null)][0] // empty | [(.number | tostring), .user.login, ([.labels[].name] | join(",")), .title] | join("\u001f")')
    # Fields split by the unit separator: an empty field (no labels) stays one.
    IFS=$'\x1f' read -r n user labels title <<<"${pr:-}"
    # A PR merged without squashing has several commits: list it once.
    [[ -n "${n:-}" && "${seen}" == *",${n},"* ]] && continue
    seen+="${n:-},"
    case "${user:-}" in
    "renovate[bot]")
        # "Update dependency foo to v2" -> "foo to v2"
        title=${title#Update }; title=${title#dependency }
        entries+="- Updated: ${title} (#${n})"$'\n'
        [[ ",${labels}," == *",update:major,"* ]] && bump=minor
        ;;
    "dependabot[bot]") ;;  # CI tools, actions, test images: nothing that ships
    *)
        stop "${c:0:10} is not from a Renovate or Dependabot PR: the maintainer releases by hand"
        ;;
    esac
done
[[ -n "${entries}" ]] || stop "no Renovate PR since ${LAST}"

unreleased=$(git show origin/main:CHANGELOG.md | python3 -c '
import re, sys
m = re.search(r"^## Unreleased\n(.*?)(?=^## )", sys.stdin.read(), re.M | re.S)
print(m.group(1).strip() if m else "missing")')
[[ -z "${unreleased}" ]] || stop "CHANGELOG.md has Unreleased notes: the maintainer releases by hand"

IFS=. read -r major minor patch <<<"${LAST#v}"
if [[ "${bump}" == minor ]]; then VERSION="${major}.$((minor + 1)).0"; else VERSION="${major}.${minor}.$((patch + 1))"; fi
note "preparing ${VERSION} (${bump}) from ${LAST}"

git checkout -q -B "${BRANCH}" origin/main
sed -i "s/^version: ${on_main}\$/version: ${VERSION}/" galaxy.yml
grep -qx "version: ${VERSION}" galaxy.yml || { echo "galaxy.yml: version line not replaced" >&2; exit 1; }
# The install example names the latest tag.
sed -i "s/^\(    version: \)v[0-9.]*\(   # the latest vX.Y.Z tag\)/\1v${VERSION}\2/" README.md
grep -q "^    version: v${VERSION}   # the latest" README.md || { echo "README.md: version line not replaced" >&2; exit 1; }
summary="Dependency updates, prepared by CI from the merged Renovate PRs (ADR-0016)."
[[ "${bump}" == minor ]] && summary+=" Contains an upstream major: read its release notes before applying."
ENTRY="## ${VERSION}"$'\n\n'"${summary}"$'\n\n'"${entries}" python3 - <<'PY'
import os
path = "CHANGELOG.md"
s = open(path).read()
head = "## Unreleased\n\n"
assert s.count(head) == 1, "CHANGELOG.md: no single '## Unreleased' heading"
open(path, "w").write(s.replace(head, head + os.environ["ENTRY"] + "\n", 1))
PY
git -c user.name="github-actions[bot]" \
    -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit -q -am "${VERSION}: dependency updates"
git push -q --force origin "HEAD:refs/heads/${BRANCH}"

body="Prepared by CI (ADR-0016). Not a release until the tag is signed:

1. Approve the waiting CI and Gitleaks runs (*Approve workflows to run*), then
   review and merge this PR (squash).
2. On main: \`git pull && scripts/sign-release.sh v${VERSION}\`
3. \`git push origin v${VERSION}\`

${entries}"
n=$(gh pr list --head "${BRANCH}" --state open --json number --jq '.[0].number // empty')
if [[ -n "${n}" ]]; then
    gh pr edit "${n}" --title "Release v${VERSION}" --body "${body}"
else
    gh pr create --base main --head "${BRANCH}" --title "Release v${VERSION}" --body "${body}"
fi
