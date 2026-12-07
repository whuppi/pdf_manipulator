#!/usr/bin/env bash
# Changelog shape wall, the part of the standard (the comment block at the
# top of CHANGELOG.md) a reviewer would otherwise have to count by hand:
#   - a bullet is one change in one sentence: at most 60 words (80 for a
#     **Breaking** bullet, whose migration is inline), no trailing period,
#     no PR link (the release tooling appends the commit list);
#   - an issue is named only as its link, ([#N](issue url)), and a reporter
#     only as "reported by [@user](profile url)";
#   - no `###` subsection and no GitHub alert block: bullet order and the
#     bold tags carry the categories;
#   - in each entry the **Action:** bullets come first, then **Breaking:**,
#     then the rest;
#   - one prose paragraph may lead an entry, at most 80 words, its
#     migration-guide sentence not counted.
# Stamped from whuppi/ci; edit it there.
#
# Words are counted after dropping link targets, so a long GitHub URL
# never pushes a short bullet over the line. A bullet that wraps onto
# indented continuation lines is counted as one bullet.
set -euo pipefail

cd "$(dirname "$0")/.."

# owner/name of this repository, from its origin remote; empty outside a clone.
repo=$(git remote get-url origin 2>/dev/null | sed -E 's#^.*github\.com[:/]##; s#\.git$##') || repo=""
repo=${repo:-"(no repository)"}

limit=60
breaking_limit=80
bad=0

check_bullet() {
  local file="$1" line_no="$2" body="$3"
  local stripped count max
  stripped=$(printf '%s' "$body" | sed -E 's/\]\([^)]*\)/]/g')
  read -ra words <<< "$stripped"
  count=${#words[@]}
  max=$limit
  case "$body" in
    "**Breaking"*) max=$breaking_limit ;;
  esac
  if [ "$count" -gt "$max" ]; then
    echo "$file:$line_no: $count words (limit $max): ${body:0:80}…"
    bad=1
  fi
  case "$stripped" in
    *.) echo "$file:$line_no: ends with a period: ${body:0:80}…"; bad=1 ;;
  esac
  # Only this repository's PRs: the release tooling lists those under every
  # entry. A PR in another repository (a contributor's engine fix) may be the
  # credit, since no commit list here reaches it.
  if printf '%s' "$body" | grep -E "\[PR #[0-9]+\]|github\.com/$repo/pull/[0-9]+" >/dev/null; then
    echo "$file:$line_no: links a PR of this repository; the release tooling appends the commit list: ${body:0:80}…"
    bad=1
  fi
  # The issue credit: an issue is named only as a link to itself, a reporter
  # only as a link to their profile, and "reported by" is followed by one.
  # Code spans are not prose, so `#232F` inside one is not an issue.
  local credit
  credit=$(printf '%s' "$body" | REPO="$repo" perl -ne '
    my $repo = $ENV{REPO};
    s/`[^`]*`//g;
    for my $at (/reported by(?!\s+\[@)/g) { print "\"reported by\" is not followed by [\@user](https://github.com/user)\n" }
    while (/\[([^\]]*)\]\(([^)]*)\)/g) {
      my ($text, $url) = ($1, $2);
      if ($text =~ /^#(\d+)$/) {
        my $n = $1;
        if ($url =~ m{^https://github\.com/([^/]+/[^/]+)/issues/(\d+)$} && $2 eq $n && $1 ne $repo) { print "[#$n] is an issue of $1; name it [$1#$n]\n" }
        elsif ($url ne "https://github.com/$repo/issues/$n") { print "[#$n] links $url, not its issue https://github.com/$repo/issues/$n\n" }
      }
      if ($text =~ /^@(\S+)$/ && $url ne "https://github.com/$1") { print "[\@$1] links $url, not https://github.com/$1\n" }
    }
    s/\[[^\]]*\]\([^)]*\)//g;
    while (/(?<![\w.\/-])([\w.-]+\/[\w.-]+)#(\d+)\b/g) { print "$1#$2 is named outside a link; write [$1#$2](https://github.com/$1/issues/$2)\n" }
    s/[\w.-]+\/[\w.-]+#\d+//g;
    while (/(?<![\w\/&])#(\d+)\b/g) { print "#$1 is named outside a link; write ([#$1](https://github.com/$repo/issues/$1)), with \" reported by [\@user](https://github.com/user)\" when someone else opened it\n" }
  ')
  if [ -n "$credit" ]; then
    while IFS= read -r why; do
      echo "$file:$line_no: $why: ${body:0:80}…"
    done <<< "$credit"
    bad=1
  fi
}

for file in CHANGELOG.md CHANGELOG.pre.md; do
  [ -f "$file" ] || continue
  line_no=0
  in_header=0
  bullet=""
  bullet_line=0
  prose_blocks=0
  in_prose=0
  while IFS= read -r line; do
    line_no=$((line_no + 1))
    case "$line" in
      "<!--"*) case "$line" in *"-->"*) continue ;; esac; in_header=1 ;;
    esac
    if [ "$in_header" -eq 1 ]; then
      case "$line" in
        *"-->"*) in_header=0 ;;
      esac
      continue
    fi
    case "$line" in
      "- "*)
        [ -n "$bullet" ] && check_bullet "$file" "$bullet_line" "$bullet"
        bullet=${line#- }
        bullet_line=$line_no
        in_prose=0
        continue
        ;;
      "  "*)
        if [ -n "$bullet" ]; then
          bullet="$bullet ${line#"${line%%[![:space:]]*}"}"
          continue
        fi
        ;;
      "### "*)
        echo "$file:$line_no: a ### subsection; bullet order carries the categories"
        bad=1
        ;;
      "> [!"*)
        echo "$file:$line_no: a GitHub alert block; the bold tags carry the emphasis"
        bad=1
        ;;
      "## "*) prose_blocks=0; in_prose=0 ;;
    esac
    [ -n "$bullet" ] && check_bullet "$file" "$bullet_line" "$bullet"
    bullet=""
    case "$line" in
      ""|"#"*|"<!--"*|"  "*) in_prose=0 ;;
      *)
        if [ "$in_prose" -eq 0 ]; then
          prose_blocks=$((prose_blocks + 1))
          in_prose=1
          if [ "$prose_blocks" -gt 1 ]; then
            echo "$file:$line_no: a prose paragraph; one lead line may open an entry, the rest are bullets: ${line:0:80}…"
            bad=1
          fi
        fi
        ;;
    esac
  done < "$file"
  [ -n "$bullet" ] && check_bullet "$file" "$bullet_line" "$bullet"
done

# Bullet order and the lead's length, per entry. The comment block at the
# top of a file is the standard itself, so it is skipped.
for file in CHANGELOG.md CHANGELOG.pre.md; do
  [ -f "$file" ] || continue
  found=$(awk '
    function words(t,   n, a) {
      gsub(/\]\([^)]*\)/, "]", t)
      gsub(/^[ \t]+|[ \t]+$/, "", t)
      return t == "" ? 0 : split(t, a, /[ \t]+/)
    }
    function close_lead() {
      if (lead == "") return
      gsub(/Migrating from [^:]*: the \[migration guide\]\([^)]*\) has the before and after code [^.]*\./, "", lead)
      gsub(/(^|[ ])>/, " ", lead)
      if (words(lead) > 80) printf "%s:%d: the lead paragraph has %d words (limit 80, the migration sentence not counted)\n", FILENAME, head, words(lead)
      lead = ""
    }
    /^<!--/ && !/-->/ { incomment = 1; next }
    incomment { if (/-->/) incomment = 0; next }
    /^## / { close_lead(); head = NR; rank = 0; bullets = 0; next }
    head == 0 { next }
    /^- / {
      if (!bullets) close_lead()
      bullets = 1
      r = 2
      if (/^- \*\*Action:\*\*/) r = 0
      else if (/^- \*\*Breaking/) r = 1
      if (r < rank) printf "%s:%d: an %s bullet after a later kind; the order is Action, Breaking, then the rest\n", FILENAME, NR, (r == 0 ? "Action" : "Breaking")
      if (r > rank) rank = r
      next
    }
    !bullets && !/^<!--/ && NF { lead = lead " " $0 }
    END { close_lead() }
  ' "$file")
  if [ -n "$found" ]; then
    printf '%s\n' "$found"
    bad=1
  fi
done

if [ "$bad" -ne 0 ]; then
  echo
  echo "A changelog bullet is one sentence: what changed and what you do about"
  echo "it. The cause and the proof go in the PR (the entry's commit list"
  echo "reaches it). Cut the bullet or the lead; do not raise the limit. Put"
  echo "the bullets in the order the standard gives."
  exit 1
fi
