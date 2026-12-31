#!/usr/bin/env bash
# Publish installer release assets to GitHub Releases via `gh`.
#
# Usage:
#   ./scripts/publish-github.sh OWNER/REPO [VERSION] [--dry-run]
#
# Requires: git push already done (or RELEASE_TARGET branch/tag exists), gh
# installed and authenticated (`gh auth login`), payload assets in payload/
# and the installer tarball in dist/ (built automatically if missing).
# Apple firmware (firmware/), tools/bin/ipsw and logs/ are NEVER uploaded.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
NAME="ipad-mini2-archlinux-installer"

die() { echo "[-] publish-github: $*" >&2; exit 1; }
note() { echo "[*] publish-github: $*"; }

usage() {
    cat <<'EOF'
Usage: ./scripts/publish-github.sh OWNER/REPO [VERSION] [--dry-run]

Creates (or updates) GitHub Release vVERSION and uploads:
  payload/rootfs.tar.gz, boot.tar.gz, overlay.tar.gz, e2fs-bundle.tar.gz,
  newgpt-head.bin, newgpt-tail.bin, SHA256SUMS,
  dist/ipad-mini2-archlinux-installer-vVERSION.tar.gz + .sha256.

Options:
  --dry-run       проверить файлы/контрольные суммы и показать команды, ничего не загружая
  --allow-dirty   не проверять чистоту git-дерева
  -h, --help      эта справка

Переменные:
  RELEASE_TARGET  ветка/коммит для нового тега (по умолчанию main)
EOF
}

REPO=""
VERSION="1.0.0"
DRY_RUN=0
ALLOW_DIRTY=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) DRY_RUN=1; shift ;;
        --allow-dirty) ALLOW_DIRTY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) die "неизвестный параметр: $1" ;;
        *)
            if [[ -z "$REPO" ]]; then
                REPO="$1"
            elif [[ "$VERSION" == "1.0.0" ]]; then
                VERSION="${1#v}"
            else
                die "лишний аргумент: $1"
            fi
            shift
            ;;
    esac
done

[[ -n "$REPO" ]] || { usage >&2; exit 2; }
[[ "$REPO" == */* ]] || die "укажите репозиторий в формате OWNER/REPO"
[[ "$VERSION" =~ ^[0-9A-Za-z._-]+$ ]] || die "некорректная версия: $VERSION"
TAG="v${VERSION}"
NOTES="$ROOT_DIR/RELEASE_NOTES.md"
TARGET="${RELEASE_TARGET:-main}"

[[ -f "$NOTES" ]] || die "нет $NOTES"
[[ -f "$ROOT_DIR/payload/SHA256SUMS" ]] || die "нет payload/SHA256SUMS"

ASSETS=(
    "$ROOT_DIR/payload/rootfs.tar.gz"
    "$ROOT_DIR/payload/boot.tar.gz"
    "$ROOT_DIR/payload/overlay.tar.gz"
    "$ROOT_DIR/payload/e2fs-bundle.tar.gz"
    "$ROOT_DIR/payload/newgpt-head.bin"
    "$ROOT_DIR/payload/newgpt-tail.bin"
    "$ROOT_DIR/payload/SHA256SUMS"
)
DIST_TGZ="$ROOT_DIR/dist/${NAME}-v${VERSION}.tar.gz"
DIST_SHA="${DIST_TGZ}.sha256"

note "проверка payload SHA256SUMS..."
(cd "$ROOT_DIR/payload" && sha256sum -c SHA256SUMS)

if [[ ! -f "$DIST_TGZ" || ! -f "$DIST_SHA" ]]; then
    note "релизный архив не найден — собираю его..."
    VERSION="$VERSION" "$ROOT_DIR/scripts/package-release.sh"
fi
note "проверка SHA256 релизного архива..."
(cd "$ROOT_DIR/dist" && sha256sum -c "$(basename "$DIST_SHA")")

for f in "${ASSETS[@]}" "$DIST_TGZ" "$DIST_SHA"; do
    [[ -f "$f" ]] || die "не найден ассет: $f"
done

# Safety: make sure the asset list contains no Apple firmware / ipsw / logs.
for f in "${ASSETS[@]}" "$DIST_TGZ" "$DIST_SHA"; do
    case "$f" in
        */firmware/*|*/logs/*|*/tools/bin/ipsw) die "запрещённый файл в списке ассетов: $f" ;;
    esac
done

if [[ "$DRY_RUN" -eq 1 ]]; then
    note "dry-run: ассеты готовы к загрузке в https://github.com/${REPO}/releases/tag/${TAG}"
    for f in "${ASSETS[@]}" "$DIST_TGZ" "$DIST_SHA"; do
        printf '  %10s  %s\n' "$(stat -c '%s' "$f")" "${f#"$ROOT_DIR"/}"
    done
    note "dry-run: ничего не загружено"
    exit 0
fi

command -v gh >/dev/null 2>&1 || die "gh не установлен: https://cli.github.com/ (или загрузите файлы через веб-интерфейс Releases)"
gh auth status >/dev/null 2>&1 || die "gh не авторизован: выполните gh auth login"

if [[ "$ALLOW_DIRTY" -eq 0 && -d "$ROOT_DIR/.git" ]]; then
    if [[ -n "$(git -C "$ROOT_DIR" status --porcelain)" ]]; then
        die "git-дерево грязное; закоммитьте изменения или используйте --allow-dirty"
    fi
fi

if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
    note "релиз $TAG уже существует — обновляю ассеты (--clobber)"
    gh release upload "$TAG" -R "$REPO" --clobber "${ASSETS[@]}" "$DIST_TGZ" "$DIST_SHA"
else
    note "создаю релиз $TAG в $REPO (target: $TARGET)..."
    gh release create "$TAG" -R "$REPO" \
        --target "$TARGET" \
        --title "iPad mini 2 Arch Linux ARM Installer ${TAG}" \
        --notes-file "$NOTES" \
        "${ASSETS[@]}" "$DIST_TGZ" "$DIST_SHA"
fi

note "готово: https://github.com/${REPO}/releases/tag/${TAG}"
