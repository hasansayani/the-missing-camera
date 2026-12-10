#!/bin/zsh
# Release pipeline for Lens: tests → package → privacy scan → commit → (ask) push → (ask) GitHub release.
# Adapted from Cascade's release.sh; follows the shared deployment standard (DEPLOYMENT_STANDARD.md).
#
# Usage:
#   scripts/release.sh --dry-run     run every check against the current version; changes nothing
#   scripts/release.sh <version>     e.g. 0.3. Needs a "## <version>" section in CHANGELOG.md first.
#
# The private repo (this folder) is never pushed. What is published is a scrubbed copy in
# $PUBLIC with a neutral author; it is the only repo with a GitHub remote.
# Optional: SIGN_IDENTITY / NOTARY_PROFILE are passed through to package.sh.
# Optional: ~/.config/release-denylist.txt, extra private strings (one per line) the scan must not find.
set -euo pipefail
cd "$(dirname "$0")/.."

# ---- Config: the only block to edit when copying this script to another app ----------------------
APP=Lens
PROJECT=Lens.xcodeproj
SCHEME=Lens
PBX=$PROJECT/project.pbxproj
PUBLIC=dist/Lens-public
NEUTRAL_NAME="Lens contributors"
NEUTRAL_EMAIL="lens@example.invalid"
# --------------------------------------------------------------------------------------------------

step() { print -P "\n%B→ $1%b" }
fail() { print -P "%F{red}✗ $1%f" >&2; exit 1 }
ok()   { print -P "%F{green}✓ $1%f" }
confirm() { local a; read -r "a?$1 [y/N] " </dev/tty; [[ $a == [yY] ]] }

current_version() { sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' "$PBX" | head -1 }
current_build()   { sed -n 's/.*CURRENT_PROJECT_VERSION = \(.*\);/\1/p' "$PBX" | head -1 }

# ---- Arguments ---------------------------------------------------------------------------------
DRY=0
case "${1:-}" in
  --dry-run) DRY=1; VERSION=$(current_version) ;;
  "" | -h | --help) sed -n '2,12p' "$0"; exit 0 ;;
  *) VERSION=$1 ;;
esac
TAG="v$VERSION"
[[ $VERSION =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]] || fail "Version must look like 0.3 or 0.3.1 (got '$VERSION')"

# On failure, say what already happened and how to undo it (see the standard, §8).
UNDO=()
TMP=$(mktemp -d)
on_exit() {
  local code=$?
  rm -rf "$TMP"
  if (( code != 0 && ${#UNDO} > 0 )); then
    print -P "\n%F{yellow}Stopped. To undo what already ran:%f"
    for u in "${UNDO[@]}"; do print "  $u"; done
  fi
}
trap on_exit EXIT

# ---- 1. Preflight ------------------------------------------------------------------------------
step "Preflight ($APP $VERSION$( ((DRY)) && print ', dry run'))"
command -v gh >/dev/null || fail "GitHub CLI not found: brew install gh"
gh auth status >/dev/null 2>&1 || fail "Not signed in to GitHub: gh auth login"
[[ -z $(git status --porcelain) ]] || fail "Working tree has uncommitted changes; commit or stash first."
[[ -d $PUBLIC/.git ]] || fail "No public copy at $PUBLIC (see the standard, §9)."
[[ -z $(git -C "$PUBLIC" status --porcelain) ]] || fail "$PUBLIC has uncommitted changes."
REMOTE=$(git -C "$PUBLIC" remote get-url origin) || fail "$PUBLIC has no 'origin' remote."
SLUG=$(print -r -- "$REMOTE" | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')
print "Public repo: $SLUG ($(gh repo view "$SLUG" --json visibility -q .visibility 2>/dev/null || print unknown))"
grep -q "^## $VERSION\$" CHANGELOG.md || fail "CHANGELOG.md has no '## $VERSION' section."
if (( ! DRY )); then
  [[ $VERSION != $(current_version) ]] || fail "$VERSION is already the current version; pick a new one."
  git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && fail "Tag $TAG already exists in this repo."
  git -C "$PUBLIC" rev-parse -q --verify "refs/tags/$TAG" >/dev/null && fail "Tag $TAG already exists in $PUBLIC."
  gh release view "$TAG" -R "$SLUG" >/dev/null 2>&1 && fail "Release $TAG already exists on GitHub."
fi
ok "Preflight passed"

# ---- 2. Bump version ---------------------------------------------------------------------------
if (( ! DRY )); then
  BUILD=$(( $(current_build) + 1 ))
  step "Version $(current_version) → $VERSION (build $BUILD)"
  sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $VERSION;/; s/CURRENT_PROJECT_VERSION = [^;]+;/CURRENT_PROJECT_VERSION = $BUILD;/" "$PBX"
  UNDO+=("git checkout -- $PBX        # revert the version bump")
fi

# ---- 3. Unit tests -----------------------------------------------------------------------------
step "Unit tests"
mkdir -p build
TESTLOG=build/release-tests.log
if ! xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -destination 'platform=macOS' \
       -derivedDataPath build/test >"$TESTLOG" 2>&1; then
  grep -E "error:|✘|failed" "$TESTLOG" | head -20
  fail "Tests failed (full log: $TESTLOG)"
fi
TESTS=$(grep -oE "Test run with [0-9]+ tests? in [0-9]+ suites? passed" "$TESTLOG" | tail -1)
ok "${TESTS:-Tests passed}"

# ---- 4. Package --------------------------------------------------------------------------------
step "Package"
scripts/package.sh
APPDIR=build/package/Build/Products/Release/$APP.app
ZIP=dist/$APP-$VERSION.zip
DMG=dist/$APP-$VERSION.dmg
SUMS=dist/SHA256SUMS.txt
[[ -f $ZIP && -f $DMG && -f $SUMS ]] || fail "package.sh did not produce $ZIP, $DMG and $SUMS"

# ---- 5. Stage the public tree (git-tracked files only, from the working tree) -------------------
step "Stage public tree"
STAGE=$TMP/stage
mkdir -p "$STAGE"
git ls-files -z | rsync -a --from0 --files-from=- ./ "$STAGE/"
ok "$(git ls-files | wc -l | tr -d ' ') files staged"

# ---- 6. Privacy scan ---------------------------------------------------------------------------
step "Privacy scan"
# Personal strings are read at run time, so this script itself contains none.
PERSONAL=()
for s in "$(git config user.name || true)" "$(git config user.email || true)" "$(id -F 2>/dev/null || true)" "$USER"; do
  [[ -n $s ]] && PERSONAL+=("$s")
done
DENYLIST=$HOME/.config/release-denylist.txt
[[ -f $DENYLIST ]] && while IFS= read -r line; do [[ -n $line ]] && PERSONAL+=("$line"); done <"$DENYLIST"
PATFILE=$TMP/personal.txt
print -rl -- "${PERSONAL[@]}" >"$PATFILE"

HITS=$TMP/hits.txt
: >"$HITS"
# Text files in the staged tree: personal strings, home paths, any non-example email, secret shapes.
grep -rIn -i -F -f "$PATFILE" "$STAGE" >>"$HITS" || true
grep -rIn -E '/Users/[A-Za-z0-9._-]+/' "$STAGE" >>"$HITS" || true
grep -rIn -E '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' "$STAGE" \
  | grep -v -E '@example\.(invalid|com)|git@github\.com|@[0-9]+x\.(png|jpg|pdf)' >>"$HITS" || true   # allowed: examples, SSH remote, @2x images
grep -rIn -E 'ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-ant-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY' "$STAGE" >>"$HITS" || true
# The built app (binary files too): personal strings only; package.sh already checked /Users/ paths.
LC_ALL=C grep -r -a -l -i -F -f "$PATFILE" "$APPDIR" | sed 's/^/app bundle: /' >>"$HITS" || true
if [[ -s $HITS ]]; then
  sed "s#$STAGE/##" "$HITS" | head -30
  fail "Privacy scan found $(wc -l <"$HITS" | tr -d ' ') match(es). Remove them, commit, and run again."
fi
ok "No personal data, home paths, emails or secrets (${#PERSONAL} personal patterns checked)"

# ---- 7. Stats (paste into README/REPORT if they changed) ----------------------------------------
step "Stats"
print "  Tests:   ${TESTS:-unknown}"
print "  Zip:     $(du -h "$ZIP" | cut -f1)   DMG: $(du -h "$DMG" | cut -f1)"
print "  App:     $(du -sh "$APPDIR" | cut -f1)   Binary: $(stat -f %z "$APPDIR/Contents/MacOS/$APP") bytes"

# ---- Dry run ends here: show what the public copy would receive ----------------------------------
if (( DRY )); then
  step "Files that would change in $PUBLIC"
  CHANGES=$(rsync -a -c --delete --dry-run --itemize-changes --exclude .git "$STAGE/" "$PUBLIC/" | grep -E '^(>f|\*deleting|cd)' || true)
  print -r -- "${CHANGES:-  (none)}"
  ok "Dry run complete: nothing was committed, pushed or published."
  exit 0
fi

# ---- 8. Commit the private repo (local only) ----------------------------------------------------
step "Commit private repo"
git commit -q -am "Release $VERSION"
git tag -a "$TAG" -m "$APP $VERSION"
UNDO=("git reset --hard HEAD~1 && git tag -d $TAG        # in $(pwd)")
ok "$(git log --oneline -1)"

# ---- 9. Sync and commit the public copy with the neutral identity -------------------------------
step "Commit public copy ($PUBLIC)"
rsync -a --delete --exclude .git "$STAGE/" "$PUBLIC/"
export GIT_AUTHOR_NAME=$NEUTRAL_NAME GIT_AUTHOR_EMAIL=$NEUTRAL_EMAIL
export GIT_COMMITTER_NAME=$NEUTRAL_NAME GIT_COMMITTER_EMAIL=$NEUTRAL_EMAIL
git -C "$PUBLIC" add -A
git -C "$PUBLIC" commit -q -m "$APP $VERSION"
git -C "$PUBLIC" tag -a "$TAG" -m "$APP $VERSION"
UNDO+=("git -C $PUBLIC reset --hard HEAD~1 && git -C $PUBLIC tag -d $TAG")
BAD=$(git -C "$PUBLIC" log --format='%ae%n%ce' | sort -u | grep -v -x -F "$NEUTRAL_EMAIL" || true)
[[ -z $BAD ]] || fail "Public history contains non-neutral identities: $BAD"
git -C "$PUBLIC" show --stat --format='%h %an <%ae>  %s' HEAD | tail -25
ok "Public copy committed; every commit uses $NEUTRAL_NAME <$NEUTRAL_EMAIL>"

# ---- 10–11. Push (asks first) ------------------------------------------------------------------
print
confirm "Push $APP $VERSION to github.com/$SLUG?" || { print "Not pushed. Commits stay local."; exit 0 }
step "Push"
git -C "$PUBLIC" -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
  push origin HEAD "refs/tags/$TAG"
UNDO=()   # Pushed: from here on, fix forward (the standard, §8).
ok "Pushed"

# ---- 12–13. GitHub release (asks first) --------------------------------------------------------
NOTES=$TMP/notes.md
awk -v v="## $VERSION" '$0==v{on=1; next} /^## /{on=0} on' CHANGELOG.md >"$NOTES"
print "\nRelease notes:"; sed 's/^/  /' "$NOTES"
confirm "Publish GitHub release $TAG with $(basename "$ZIP"), $(basename "$DMG") and $(basename "$SUMS")?" \
  || { print "Pushed, but no release published. Run gh release create later."; exit 0 }
step "Publish release"
gh release create "$TAG" "$ZIP" "$DMG" "$SUMS" -R "$SLUG" --title "$APP $VERSION" --notes-file "$NOTES" --latest
ok "Released: https://github.com/$SLUG/releases/tag/$TAG"
