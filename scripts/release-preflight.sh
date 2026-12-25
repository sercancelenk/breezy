#!/bin/bash
# Yayın öncesi ucuz denetim (Linux'ta saniyeler sürer), Mac runner'ı boşuna açılmasın.
# Gerekenler: VERSION, GITHUB_REPOSITORY, GITHUB_REF, TEST_WORKFLOW ve gh oturumu.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "::error::$*"; exit 1; }

[ "$GITHUB_REF" = "refs/heads/main" ] || fail "Yayın yalnızca main'den çıkar (seçilen: $GITHUB_REF)."
[[ "$VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || fail "Sürüm 1.0.0 biçiminde olmalı (gelen: $VERSION)."

[ -f ".github/release-notes/$VERSION.md" ] || fail ".github/release-notes/$VERSION.md yok, önce sürüm notunu ekle."

PUBLISHED="$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" --jq '.[] | select(.draft | not) | .tag_name | ltrimstr("v")')"
LATEST="$(sort -V <<<"$PUBLISHED" | tail -n 1)"
if [ -n "$LATEST" ]; then
  [ "$VERSION" != "$LATEST" ] && [ "$(printf '%s\n%s\n' "$LATEST" "$VERSION" | sort -V | tail -n 1)" = "$VERSION" ] \
    || fail "$VERSION, yayındaki $LATEST sürümünden büyük olmalı."
fi

# Testler burada yeniden koşmaz: aynı içeriği (git tree) yeşil koşmuş bir test çalıştırması aranır.
# Böylece test edilmiş dal main'e aynı içerikle girdiyse ikinci bir koşu gerekmez.
TREE="$(git rev-parse 'HEAD^{tree}')"
RUNS="$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$TEST_WORKFLOW/runs?status=success&per_page=100")" \
  || fail "$TEST_WORKFLOW çalıştırmaları okunamadı."
GREEN="$(jq -r --arg tree "$TREE" --arg repo "$GITHUB_REPOSITORY" '
  [.workflow_runs[]
   | select(.event == "push" or .event == "workflow_dispatch")
   | select(.head_repository.full_name == $repo)
   | select(.head_commit.tree_id == $tree)][0].html_url // ""' <<<"$RUNS")"
[ -n "$GREEN" ] || fail "Bu içerik için yeşil test yok. Önce $TEST_WORKFLOW bu commit'te geçmeli."
echo "Yeşil test: $GREEN"
echo "Sürüm $VERSION için denetim tamam (yayındaki son sürüm: ${LATEST:-yok})."
