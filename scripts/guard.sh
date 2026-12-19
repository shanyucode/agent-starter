#!/usr/bin/env bash
# Zero-dependency guardrail script shared by local pre-push and GitHub Actions CI.
set -euo pipefail

cd "$(dirname "$0")/.."

MAX_FILE_LINES="${MAX_FILE_LINES:-2000}"
WARN_PR_LINES="${WARN_PR_LINES:-1500}"
MAX_PR_LINES="${MAX_PR_LINES:-2000}"
PR_LABELS=",${PR_LABELS:-},"

fail=0
log()  { printf '[guard] %s\n' "$*"; }
warn() { printf '[guard][WARN] %s\n' "$*" >&2; }
err()  { printf '[guard][FAIL] %s\n' "$*" >&2; fail=1; }

has_git=0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 && has_git=1

# Resolve diff base if on a branch / PR
BASE_REF=""
if [[ "$has_git" -eq 1 ]]; then
  if [[ -n "${GITHUB_BASE_REF:-}" ]] && git rev-parse --verify "origin/${GITHUB_BASE_REF}" >/dev/null 2>&1; then
    BASE_REF="origin/${GITHUB_BASE_REF}"
  elif git rev-parse --verify origin/main >/dev/null 2>&1; then
    cur_branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    [[ "$cur_branch" != "main" ]] && BASE_REF="origin/main"
  fi
fi

# 1. Frozen SPEC.md guard on Pull Requests (active only after base SPEC.md is marked frozen)
if [[ "${GITHUB_EVENT_NAME:-}" == "pull_request" && -n "$BASE_REF" ]]; then
  if git show "${BASE_REF}:SPEC.md" 2>/dev/null | head -n 10 | grep -Eq '^>[[:space:]]*(状态：[[:space:]]*已冻结|status:[[:space:]]*frozen)'; then
    if [[ "$PR_LABELS" != *",spec-approved,"* && "${GUARD_ALLOW_SPEC:-0}" != "1" ]]; then
      if git diff --name-only "${BASE_REF}...HEAD" -- SPEC.md | grep -q '^SPEC\.md$'; then
        err "Frozen SPEC.md changed without 'spec-approved' PR label. Confirm spec changes in Issue/PR first."
      fi
    fi
  fi
fi

# 2. Anti-cheat diff scan (block silent rule suppressions, skipped tests, and TS 'any')
if [[ "$has_git" -eq 1 ]]; then
  diff_cmd=(git diff --unified=0)
  if [[ -n "$BASE_REF" ]]; then
    diff_cmd=(git diff --unified=0 "${BASE_REF}")
  elif git rev-parse --verify HEAD >/dev/null 2>&1; then
    diff_cmd=(git diff --unified=0 HEAD)
  fi

  cheat_hits="$("${diff_cmd[@]}" 2>/dev/null | awk '
    /^\+\+\+ b\// { file = substr($0, 7); next }
    /^\+[^+]/ {
      if (file == "scripts/guard.sh" || file ~ /\.md$/) next
      line = substr($0, 2)
      if (line ~ /guard:allow\(/) next
      if (line ~ /(eslint-disable|@ts-ignore|@ts-expect-error|type:[[:space:]]*ignore|nolint|@Disabled|@SuppressWarnings|\.(skip|only)\(|t\.Skip\()/) {
        printf "  %s: %s\n", file, line
        next
      }
      if (file ~ /\.(ts|tsx|vue)$/ && line ~ /(:[[:space:]]*any([^a-zA-Z0-9_]|$)|as[[:space:]]+any([^a-zA-Z0-9_]|$)|<any>)/) {
        printf "  %s (forbidden any): %s\n", file, line
      }
      if (file ~ /(^|\/)src\/main\/.*\.java$/) {
        if (line ~ /(LambdaQueryWrapper|LambdaUpdateWrapper|QueryWrapper|UpdateWrapper|Wrappers\.)/) {
          printf "  %s (forbidden MP Wrapper in src/main, use Mapper XML): %s\n", file, line
        }
        if (line ~ /@(Select|Update|Insert|Delete)[[:space:]]*\(/) {
          printf "  %s (forbidden MyBatis SQL annotation, use Mapper XML): %s\n", file, line
        }
        if (line ~ /^package[[:space:]]+[a-zA-Z0-9_.]+\.internal([.;]|$)/) {
          printf "  %s (forbidden flat internal package): %s\n", file, line
        }
      }
      if (file ~ /Mapper\.xml$/ && line ~ /[Ss][Ee][Ll][Ee][Cc][Tt][[:space:]]+\*/) {
        printf "  %s (forbidden SELECT * in Mapper XML): %s\n", file, line
      }
    }
  ')"
  if [[ -n "$cheat_hits" ]]; then
    err $'Forbidden suppression / skip / explicit any added (add guard:allow(reason) only if owner-approved):\n'"$cheat_hits"
  fi
fi

# 3. Production source file line budget (prevent AI monolith-stuffing)
list_files() {
  if [[ "$has_git" -eq 1 ]]; then
    git ls-files
  else
    find . -type f -not -path '*/.*' | sed 's|^\./||'
  fi
}

oversized=""
while IFS= read -r f; do
  [[ -z "$f" || ! -f "$f" ]] && continue
  case "$f" in
    *.min.*|*.gen.*|*.pb.go|node_modules/*|dist/*|build/*|target/*|vendor/*) continue ;;
    *_test.*|*.test.*|*.spec.*|*Spec.groovy|*Test.java|*Tests.java|*IT.java|src/test/*|*/src/test/*|test/*|tests/*|__tests__/*) continue ;;
    *.go|*.java|*.ts|*.tsx|*.js|*.jsx|*.vue|*.svelte|*.py|*.rs|*.swift|*.kt|*.c|*.cc|*.cpp) ;;
    *) continue ;;
  esac
  head -n 5 "$f" 2>/dev/null | grep -q 'guard:allow-file-size' && continue
  lines="$(wc -l < "$f" | tr -d ' ')"
  if [[ "$lines" -gt "$MAX_FILE_LINES" ]]; then
    oversized+="  ${f} (${lines} lines > ${MAX_FILE_LINES})"$'\n'
  fi
done < <(list_files)

if [[ -n "$oversized" ]]; then
  err $'Source file size budget exceeded (split module instead of raising limit):\n'"${oversized%$'\n'}"
fi

# 4. Atomic PR diff size budget (non-test, non-doc, non-lockfile additions)
if [[ -n "$BASE_REF" ]]; then
  added_lines="$(git diff --numstat "${BASE_REF}...HEAD" | awk '
    $1 ~ /^[0-9]+$/ {
      f = $3
      if (f ~ /(\.md$|\.lock$|lock\.json$|lock\.yaml$|^go\.sum$|migration\/|_test\.|\.test\.|\.spec\.|Spec\.groovy$|Test\.java$|IT\.java$|(^|\/)src\/test\/|^test\/|^tests\/)/) next
      sum += $1
    }
    END { print sum + 0 }
  ')"
  if [[ "$added_lines" -gt "$MAX_PR_LINES" && "$PR_LABELS" != *",large-pr-ok,"* && "${GUARD_ALLOW_LARGE:-0}" != "1" ]]; then
    err "PR adds ${added_lines} non-test lines (> ${MAX_PR_LINES}). Slice into smaller atomic PRs (or add 'large-pr-ok' label)."
  elif [[ "$added_lines" -gt "$WARN_PR_LINES" ]]; then
    warn "PR adds ${added_lines} non-test lines (> ${WARN_PR_LINES} target). Prefer smaller slices."
  fi
fi

# 5. Native build / lint / test runner
if [[ -n "${GUARD_CMD:-}" ]]; then
  log "Running custom GUARD_CMD: $GUARD_CMD"
  eval "$GUARD_CMD"
else
  ran_any=0
  if [[ -f go.mod ]]; then
    ran_any=1
    log "Checking Go format, vet, and tests..."
    unformatted="$(gofmt -l .)"
    [[ -n "$unformatted" ]] && err $'Unformatted Go files:\n'"$unformatted"
    go vet ./...
    go test -race ./...
  fi
  if [[ -f package.json ]]; then
    ran_any=1
    pm="npm"
    [[ -f pnpm-lock.yaml ]] && pm="pnpm"
    [[ -f yarn.lock ]] && pm="yarn"
    log "Checking JS/TS scripts via ${pm}..."
    if node -e 'const s=require("./package.json").scripts||{}; process.exit(s.lint?0:1)'; then "$pm" run lint; fi
    if node -e 'const s=require("./package.json").scripts||{}; process.exit(s.typecheck?0:1)'; then "$pm" run typecheck; fi
    if node -e 'const s=require("./package.json").scripts||{}; process.exit(s.test?0:1)'; then "$pm" test; fi
  fi
  if [[ -f mvnw ]]; then
    ran_any=1; log "Running ./mvnw test..."; ./mvnw -B test
  elif [[ -f pom.xml ]]; then
    ran_any=1; log "Running mvn test..."; mvn -B test
  fi
  if [[ -f Cargo.toml ]]; then
    ran_any=1; log "Running cargo test..."; cargo test
  fi
  if [[ -f pyproject.toml ]] && command -v pytest >/dev/null 2>&1; then
    ran_any=1; log "Running pytest..."; pytest
  fi
  [[ "$ran_any" -eq 0 ]] && log "Static guardrails passed (no language manifest configured yet)."
fi

[[ "$fail" -ne 0 ]] && exit 1
log "All guardrails green."
