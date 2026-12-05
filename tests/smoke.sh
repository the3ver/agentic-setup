#!/usr/bin/env bash
# Smoke test for inventory.sh: builds a small throwaway repo with known history and pipeline facts and checks the output.
# The fixture is deliberately neither Java nor JavaScript: the script must stay stack-independent.
# Usage: bash tests/smoke.sh   (exit 0 = all checks green)
set -uo pipefail
inv="$(cd "$(dirname "$0")/.." && pwd)/skills/tighten-the-loop/inventory.sh"
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT

cd "$repo"
git init -q -b main
git config user.email test@example.com
git config user.name test
commit() { git add -A && git commit -q -m "$1"; }

mkdir -p app tests
printf '[project]\nname = "fixture"\nversion = "1.2.3"\n' > pyproject.toml
printf 'def parse(x):\n    return x\n' > app/parser.py
printf 'def test_parse():\n    assert True\n' > tests/test_parser.py
printf '@AGENTS.md\n' > CLAUDE.md
printf '# Agents\n' > AGENTS.md
printf 'build/\nconfig.json\n.agents/\n' > .gitignore
printf '# Fixture\n\nVersion 1.2.3\n\n```bash\n# run all tests\npython -m pytest -q\n```\n' > README.md
# Manifest and lockfile; the lockfile's own version lags far behind (outside the 1.2 family)
printf '{"name": "fixture", "version": "1.2.2"}\n' > package.json
printf '{"name": "fixture", "version": "0.1.0", "packages": {"": {"version": "0.1.0"}}}\n' > package-lock.json
printf 'export default { retries: 2 };\n' > playwright.config.js
printf '@echo off\r\necho build\r\n' > build.bat
printf 'line one\r\nline two\n' > mixed.txt
commit "feat: parser"
printf 'def parse(x):\n    return x.strip()\n' > app/parser.py
commit "fix(parser): strip input"
printf 'def parse(x):\n    return x.strip().lower()\n' > app/parser.py
# A version-only touch inside a repair commit must not count as a hotspot
printf '{"name": "fixture", "version": "1.2.3"}\n' > package.json
commit "fix(parser): normalise case"
printf 'def test_parse():\n    assert parse(" A ") == "a"\n' > tests/test_parser.py
commit "test: make flaky parser test deterministic"
printf 'x' > notes.txt
commit "chore: fixed wording in notes"
# A repair hidden in a feature commit, together with a binary test artefact
printf 'def parse(x):\n    return x.strip().lower() or None\n' > app/parser.py
printf '\x89PNG\x00\x01' > shot.png
commit "feat(parser): fix race finish bug, add empty check"
git tag v1.2.3
# Version moves past the tag in the manifest only; README keeps the old value
printf '[project]\nname = "fixture"\nversion = "1.2.4"\n' > pyproject.toml
printf '{"name": "fixture", "version": "1.2.4", "scripts": {"test": "pytest -q", "lint": "ruff check ."}}\n' > package.json
commit "chore(release): 1.2.4"
git switch -q -c stranded && git commit -q --allow-empty -m "fix: stranded repair" && git switch -q main
mkdir -p build && printf 'artefact' > build/out.bin
printf '{"iban": "x"}' > config.json
mkdir -p .agents && printf '# local agent notes\n' > .agents/AGENTS.md
# Configuration of other coding agents
mkdir -p .gemini .cursor/rules && printf '{"hooks": {"AfterTool": []}}\n' > .gemini/settings.json && printf 'x' > .cursor/rules/style.mdc
mkdir -p .claude && printf '{\n  "permissions": {\n    "deny": [\n      "Read(./logs/**)",\n      "Bash(git push --force:*)"\n    ]\n  }\n}\n' > .claude/settings.local.json

out=$(bash "$inv" . 2>&1)
status=$?
fail=0
expect() { grep -qE -- "$1" <<<"$out" || { echo "MISSING: $1"; fail=1; }; }
absent() { ! grep -qE -- "$1" <<<"$out" || { echo "UNEXPECTED: $1"; fail=1; }; }

[ $status -eq 0 ] || { echo "exit $status instead of 0"; fail=1; }
expect 'Repair commits: 4 of 7'
expect 'make flaky parser test deterministic'
expect 'fix race finish bug.*\[embedded repair\]'
absent 'fixed wording'
expect '^- 3 app/parser\.py'
absent '^- [0-9]+ (package\.json|shot\.png)'
expect 'Binary files changed by repair commits: 1'
expect 'unmerged: stranded'
expect 'Latest tag: v1\.2\.3-1-.*\(HEAD is past the tag\)'
expect 'Current version: 1\.2\.4, declared in: .*pyproject\.toml'
expect 'Manifest versions: .*package\.json 1\.2\.4.*package-lock\.json 0\.1\.0.*pyproject\.toml 1\.2\.4'
expect '^- npm script test: pytest -q'
expect '^- npm script lint: ruff check \.'
expect 'settings\.local\.json: hooks: -, deny rules: 2'
# Needs only bash, git and coreutils/awk: no Python
! grep -qE '(^|[ ($])(python3?|py) |"\$py"' "$inv" || { echo "inventory.sh still uses Python"; fail=1; }
expect 'MISMATCH: manifests and lockfiles disagree'
expect 'MISMATCH: other versions of the 1\.2 family'
expect '^  - 1\.2\.3 in README\.md'
expect 'mixed: mixed\.txt'
expect 'script: build\.bat'
expect 'documented in README\.md: python -m pytest -q'
absent 'documented in README\.md: #'
expect 'playwright\.config\.js: .*retries: 2'
expect '\.agents/ is git-ignored'
expect '^- \.gemini/settings\.json \(mentions hooks\)'
expect '^- \.cursor/rules/: style\.mdc'
expect '^- config\.json \(no deny rule\)'
expect 'Commit-time hooks:'
expect '^- none'
expect '\| py \| 2 \|'
absent '\| gitignore \|'
expect 'imports AGENTS\.md'
expect '^- build/ .*\(unprotected\)'
expect 'no CI configuration found'
expect 'no \.gitattributes'
absent 'awk: '
[ "$(grep -c '^- AGENTS\.md' <<<"$out")" -eq 0 ] || { echo "AGENTS.md counted twice"; fail=1; }

# A fresh repo (one commit, no tags, no repairs) must still produce a complete inventory
fresh=$(mktemp -d)
trap 'rm -rf "$repo" "$fresh"' EXIT
(cd "$fresh" && git init -q -b main && git config user.email t@example.com && git config user.name t \
  && printf 'fn main() {}\n' > main.rs && printf '[package]\nname = "x"\n' > Cargo.toml \
  && git add -A && git commit -q -m "initial commit")
# A user home with another agent's global instructions
fakehome=$(mktemp -d)
trap 'rm -rf "$repo" "$fresh" "$fakehome"' EXIT
mkdir -p "$fakehome/.gemini" && printf 'be terse\n' > "$fakehome/.gemini/GEMINI.md"
out=$(HOME="$fakehome" bash "$inv" "$fresh" 2>&1)
status=$?
[ $status -eq 0 ] || { echo "fresh repo: exit $status instead of 0"; fail=1; }
expect 'Repair commits: 0 of 1'
expect 'Latest tag: none'
expect 'no declared version found'
expect '\| rs \| 1 \|'
expect 'Cargo\.toml'
expect '## Noise sources'
expect '^- ~/\.gemini/GEMINI\.md \(1 lines'
absent 'awk: |fatal:'

# Android Gradle: the app version sits under versionName, not a bare version key; plugin versions,
# versionCode and SDK levels must not count. Kotlin DSL and Groovy DSL each in their own repo.
android() {
  local dir; dir=$(mktemp -d)
  (cd "$dir" && git init -q -b main && git config user.email t@example.com && git config user.name t \
    && mkdir -p app && printf '%s\n' "$2" > "app/$1" \
    && printf 'plugins {\n    id("com.android.application") version "9.5.3" apply false\n}\n' > "settings.$1" \
    && git add -A && git commit -q -m "initial commit")
  echo "$dir"
}
kts=$(android build.gradle.kts 'android {
    compileSdk = 36
    defaultConfig {
        minSdk = 26
        versionCode = 2
        versionName = "0.1.1"
    }
}')
groovy=$(android build.gradle 'android {
    compileSdk 36
    defaultConfig {
        versionCode 7
        versionName "2.3.4"
    }
}')
trap 'rm -rf "$repo" "$fresh" "$fakehome" "$kts" "$groovy"' EXIT
out=$(HOME="$fakehome" bash "$inv" "$kts" 2>&1)
expect 'Current version: 0\.1\.1, declared in: app/build\.gradle\.kts'
absent '9\.5\.3'
out=$(HOME="$fakehome" bash "$inv" "$groovy" 2>&1)
expect 'Current version: 2\.3\.4, declared in: app/build\.gradle'
absent 'Current version: 9\.5\.3'

if [ $fail -eq 0 ]; then echo "SMOKE OK"; else echo "--- output ---"; echo "$out"; fi
exit $fail
