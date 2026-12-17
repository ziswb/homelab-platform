#!/usr/bin/env python3
"""Structure checks for the collection (tier 1 CI; runs locally too).

- every role under roles/ has README.md and meta/argument_specs.yml;
- every playbook under playbooks/ is a .yml file;
- every Molecule scenario (extensions/molecule/*/molecule.yml) uses the Docker
  driver: never `delegated`, which would run against a real host;
- every Renovate-pinned role default (a `# renovate:` line above it in
  defaults/main.yml) has the same value as its default in
  meta/argument_specs.yml and in the role README's variable table. Renovate
  changes only the pinned line, so a bump must update the other two.

Run from the repository root: scripts/check-structure.py
"""
import re
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent


def check_roles(errors):
    roles = ROOT / "roles"
    for role in sorted(p for p in roles.iterdir() if p.is_dir()) if roles.is_dir() else []:
        for required in ("README.md", "meta/argument_specs.yml"):
            if not (role / required).is_file():
                errors.append(f"roles/{role.name}: missing {required}")


def check_playbooks(errors):
    playbooks = ROOT / "playbooks"
    for path in sorted(playbooks.iterdir()) if playbooks.is_dir() else []:
        if path.is_file() and path.name != ".gitkeep" and path.suffix != ".yml":
            errors.append(f"playbooks/{path.name}: playbooks end in .yml")


def check_molecule(errors):
    for path in sorted((ROOT / "extensions" / "molecule").glob("*/molecule.yml")):
        rel = path.relative_to(ROOT)
        with path.open(encoding="utf-8") as fh:
            config = yaml.safe_load(fh) or {}
        driver = (config.get("driver") or {}).get("name")
        if driver != "docker":
            errors.append(f"{rel}: driver is {driver!r}; only the Docker driver is allowed")
        for platform in config.get("platforms") or []:
            if not platform.get("image"):
                errors.append(f"{rel}: platform {platform.get('name')!r} has no image")


def spec_defaults(specs):
    """Map each option name in an argument spec to its default, all entry points."""
    found = {}
    for entry in (specs.get("argument_specs") or {}).values():
        for name, option in ((entry or {}).get("options") or {}).items():
            if isinstance(option, dict) and "default" in option:
                found[name] = option["default"]
    return found


def check_pinned_versions(errors):
    for defaults_path in sorted((ROOT / "roles").glob("*/defaults/main.yml")):
        role = defaults_path.parent.parent
        lines = defaults_path.read_text(encoding="utf-8").splitlines()
        pinned = []
        for i, line in enumerate(lines[:-1]):
            if line.lstrip().startswith("# renovate:"):
                match = re.match(r"^([A-Za-z0-9_]+):", lines[i + 1])
                if not match:
                    errors.append(f"{defaults_path.relative_to(ROOT)}:{i + 1}: "
                                  "a # renovate: line must sit directly above the variable")
                    continue
                pinned.append(match.group(1))
        if not pinned:
            continue
        defaults = yaml.safe_load(defaults_path.read_text(encoding="utf-8")) or {}
        specs_path = role / "meta" / "argument_specs.yml"
        specs = spec_defaults(yaml.safe_load(specs_path.read_text(encoding="utf-8")) or {}) \
            if specs_path.is_file() else {}
        readme_path = role / "README.md"
        readme = readme_path.read_text(encoding="utf-8").splitlines() if readme_path.is_file() else []
        for name in pinned:
            value = str(defaults.get(name))
            rel = f"roles/{role.name}"
            if name not in specs:
                errors.append(f"{rel}: {name} has no default in meta/argument_specs.yml")
            elif str(specs[name]) != value:
                errors.append(f"{rel}: {name} is {value} in defaults/main.yml "
                              f"but {specs[name]} in meta/argument_specs.yml")
            rows = [line for line in readme if line.startswith("|") and f"`{name}`" in line]
            cell = re.compile(r'`"?' + re.escape(value) + r'"?`')
            if not rows:
                errors.append(f"{rel}: {name} is missing from the README's variable table")
            elif not any(cell.search(row) for row in rows):
                errors.append(f"{rel}: {name} is {value} in defaults/main.yml "
                              f"but not in the README's variable table")


def main():
    errors = []
    check_roles(errors)
    check_playbooks(errors)
    check_molecule(errors)
    check_pinned_versions(errors)
    for error in errors:
        print(f"check-structure: {error}", file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
