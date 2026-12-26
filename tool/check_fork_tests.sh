#!/usr/bin/env bash
# Fork test wall (docs/UPDATING.md, S2): our tests live in fork-only code
# (src/host/), never in upstream code or the fork's tests/ tree.
#
# Five checks per vendored engine:
#   1. no `#[test]` added to upstream code: a file of src/ outside host/, or
#      of tests/, holds no more `#[test]` than it did at the base tag
#   2. no PdfDocument / DocumentEditor inside a host/ `#[cfg(test)]` module,
#      except in src/host/engine_proofs/
#   3. every `#[test]` in src/host/engine_proofs/ has a doc comment, which
#      says why no Dart battery can observe what it proves
#   4. no file of ours added under tests/ (compared with the base tag)
#   5. no wall clock (`Instant::now`, `SystemTime::now`) in an engine proof:
#      a timing proof reads host::cpu_clock, which the machine's load does
#      not move
#
# Checks 1 and 4 need the fork's base tag, which build_lib.sh's fork_base_tag
# finds as make analyze does. A fork that is not checked out, or has no base
# tag, fails: no check is skipped.
#
# The wall covers pdf_oxide and office_oxide. vendor/tiny_skia and
# vendor/ttf_parser are outside it on purpose: those forks have no fork-only
# code to hold a test, and what they change (a pixmap that shows a window of
# a larger plane; the width of a glyph in a CID-keyed CFF font) can only be
# proved in their own output, so their tests live in their `tests/` and in
# test modules of their `src/`, between patch markers. `make test-rust`
# runs them.
set -euo pipefail

cd "$(dirname "$0")/.."

export PKG_ROOT=.
# shellcheck source=build_lib.sh
source tool/build_lib.sh

bad=0

# Number of `#[test]` lines in stdin.
count_tests() {
  grep -c '#\[test\]' || true
}

check_engine() {
  local dir=$1 host=$2 base
  base=$(fork_base_tag "$(basename "$dir")") || {
    bad=1
    return 0  # passes: bad=1 already fails the run
  }

  # 1. tests added to upstream code
  local file now was
  while IFS= read -r file; do
    case "$file" in src/"$host"/*) continue ;; esac
    [ -f "$dir/$file" ] || continue  # passes: a file the fork deleted holds no test
    now=$(count_tests < "$dir/$file")
    # A file the base does not hold is ours: it had none.
    was=$( { git -C "$dir" show "$base:$file" 2>/dev/null || true; } | count_tests)
    if [ "$now" -gt "$was" ]; then
      echo "$dir/$file: $((now - was)) #[test] added to upstream code — put it in $dir/src/$host/engine_proofs/ or in a Dart battery in test/ops/"
      bad=1
    fi
  done < <(git -C "$dir" ls-files -- src tests | grep '\.rs$')

  # 2. document-level types inside fork-only test modules. A plain #[cfg(test)]
  #    module is pure; a feature-negated test module is a trim probe run by
  #    tool/shake_audit.sh (which selects tests by the substring trim_probe),
  #    allowed a minimal PDF, and must carry trim_probe in its module name.
  #    src/host/engine_proofs/ is exempt: it exists to open documents.
  while IFS= read -r file; do
    case "$file" in "$dir/src/$host/engine_proofs/"*) continue ;; esac
    if awk '
        /#\[cfg\(all\(test, *not\(feature/ { probe = 1; next }
        probe == 1 { probe = 0; if ($0 !~ /^(pub(\(crate\))? )?mod [a-z_]*trim_probe/) { misnamed = 1 }; next }
        /#\[cfg\(.*test/ { inside = 1; depth = 0; opened = 0 }
        inside {
          if ($0 ~ /(PdfDocument|DocumentEditor)/) { found = 1 }
          n = gsub(/\{/, "{"); m = gsub(/\}/, "}")
          depth += n - m; if (n > 0) { opened = 1 }
          if (opened && depth <= 0) { inside = 0 }
        }
        END { exit (found || misnamed) ? 0 : 1 }' "$file"; then
      echo "$file: a fork-only test opens a document, or a feature-negated test module is not a trim_probe — put it in $dir/src/$host/engine_proofs/ or in a Dart battery in test/ops/"
      bad=1
    fi
  done < <(grep -rl '#\[cfg(.*test' "$dir/src/$host" 2>/dev/null || true)

  # 3. engine proofs say why a Dart battery cannot see them
  while IFS= read -r file; do
    awk -v f="$file" '
        /^[ \t]*#\[test\]/ && prev !~ /^[ \t]*\/\/\// {
          print f ":" NR ": a #[test] with no doc comment — say why no Dart battery can observe it"
          missing = 1
        }
        { prev = $0 }
        END { exit missing ? 1 : 0 }' "$file" || bad=1
  done < <(find "$dir/src/$host/engine_proofs" -name '*.rs' 2>/dev/null || true)

  # 5. engine proofs time on the thread's CPU clock, never the wall clock
  if [ -d "$dir/src/$host/engine_proofs" ]; then
    local walls
    walls=$(grep -rn -E 'Instant::now|SystemTime::now' "$dir/src/$host/engine_proofs" 2>/dev/null || true)
    if [ -n "$walls" ]; then
      while IFS= read -r line; do
        echo "${line%%:[!0-9]*}: the wall clock in an engine proof; a busy machine fails it, so time on host::cpu_clock"
      done <<<"$walls"
      bad=1
    fi
  fi

  # 4. files of ours under tests/
  local added
  added=$(git -C "$dir" diff --name-only --diff-filter=A "$base" -- tests) || {
    echo "$dir: the diff against $base failed"
    bad=1
  }
  if [ -n "$added" ]; then
    echo "$dir: test files added under tests/ since $base:"
    printf '  %s\n' $added
    bad=1
  fi
}

check_engine vendor/pdf_oxide host
check_engine vendor/office_oxide host

if [ "$bad" -ne 0 ]; then
  echo
  echo "docs/UPDATING.md, S2: upstream code gets no tests. Fork-only code (src/host/)"
  echo "unit-tests pure functions; a proof that opens a document goes in"
  echo "src/host/engine_proofs/ with a doc comment saying why no Dart battery"
  echo "can observe it; every other proof is a Dart battery in test/ops/."
  exit 1
fi
