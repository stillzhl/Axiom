#!/usr/bin/env sh
set -eu

REPO="${AXIOM_REPO:-stillzhl/Axiom}"
INSTALL_DIR="${AXIOM_INSTALL_DIR:-$HOME/.local/bin}"
VERSION="${AXIOM_VERSION:-}"
BASE_URL="${AXIOM_INSTALL_BASE_URL:-}"

usage() {
  cat <<'EOF'
Install a prebuilt, SHA-256 verified Axiom binary.

Usage:
  install.sh [--version vX.Y.Z] [--install-dir DIR] [--repo OWNER/NAME]

Options:
  --version vX.Y.Z     Release tag to install (defaults to latest GitHub release)
  --install-dir DIR    Destination directory (default: $HOME/.local/bin)
  --repo OWNER/NAME    GitHub repository slug (default: stillzhl/Axiom)
  -h, --help           Show this help message

Environment overrides:
  AXIOM_VERSION            Default release version
  AXIOM_INSTALL_DIR        Default destination directory
  AXIOM_REPO               Default GitHub repository
  AXIOM_INSTALL_BASE_URL   Download archive & SHA256SUMS from this base URL
                           instead of GitHub Releases (useful for offline tests)
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)
      [ "$#" -ge 2 ] || { printf 'error: --version requires an argument\n' >&2; exit 1; }
      VERSION="$2"
      shift 2
      ;;
    --install-dir)
      [ "$#" -ge 2 ] || { printf 'error: --install-dir requires an argument\n' >&2; exit 1; }
      INSTALL_DIR="$2"
      shift 2
      ;;
    --repo)
      [ "$#" -ge 2 ] || { printf 'error: --repo requires an argument\n' >&2; exit 1; }
      REPO="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'error: unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'error: required command not found: %s\n' "$1" >&2
    exit 1
  fi
}

need_cmd curl
need_cmd tar
need_cmd uname

compute_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    printf 'error: neither sha256sum nor shasum found on PATH\n' >&2
    exit 1
  fi
}

detect_target() {
  os="$(uname -s)"
  arch="$(uname -m)"
  case "$os:$arch" in
    Linux:x86_64|Linux:amd64)
      printf 'linux-x86_64'
      ;;
    Linux:aarch64|Linux:arm64)
      printf 'linux-arm64'
      ;;
    Darwin:arm64|Darwin:aarch64)
      printf 'darwin-arm64'
      ;;
    *)
      printf 'error: unsupported platform %s/%s\n' "$os" "$arch" >&2
      printf 'Build from source instead (requires sbcl, libsqlite3, git, curl):\n' >&2
      printf '  git clone https://github.com/%s.git && cd Axiom && ./scripts/axiom lang-spec --format json\n' "$REPO" >&2
      exit 1
      ;;
  esac
}

TARGET="$(detect_target)"

if [ -z "$VERSION" ]; then
  if [ -n "$BASE_URL" ]; then
    printf 'error: --version (or AXIOM_VERSION) is required when AXIOM_INSTALL_BASE_URL is set\n' >&2
    exit 1
  fi
  api_url="https://api.github.com/repos/${REPO}/releases/latest"
  release_json="$(curl -fsSL -H 'Accept: application/vnd.github+json' "$api_url" 2>/dev/null || true)"
  VERSION="$(printf '%s\n' "$release_json" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  if [ -z "$VERSION" ]; then
    printf 'error: no published release found at https://github.com/%s/releases\n' "$REPO" >&2
    printf 'To build Axiom from source instead (requires sbcl, libsqlite3, git, curl):\n' >&2
    printf '  git clone https://github.com/%s.git && cd Axiom && ./scripts/axiom lang-spec --format json\n' "$REPO" >&2
    exit 1
  fi
fi

ARCHIVE="axiom-${VERSION}-${TARGET}.tar.gz"
if [ -n "$BASE_URL" ]; then
  CLEAN_BASE="$(printf '%s' "$BASE_URL" | sed 's:/*$::')"
  ARCHIVE_URL="${CLEAN_BASE}/${ARCHIVE}"
  SUMS_URL="${CLEAN_BASE}/SHA256SUMS"
else
  ARCHIVE_URL="https://github.com/${REPO}/releases/download/${VERSION}/${ARCHIVE}"
  SUMS_URL="https://github.com/${REPO}/releases/download/${VERSION}/SHA256SUMS"
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/axiom-install-XXXXXX")"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT INT TERM

printf 'Downloading %s (%s)...\n' "$ARCHIVE" "$VERSION"
curl -fsSL "$SUMS_URL" -o "$TMP_DIR/SHA256SUMS"
curl -fsSL "$ARCHIVE_URL" -o "$TMP_DIR/$ARCHIVE"

EXPECTED_SHA="$(awk -v f="$ARCHIVE" '
  {
    name = $2
    sub(/^\*/, "", name)
    if (name == f) {
      print tolower($1)
      exit
    }
  }
' "$TMP_DIR/SHA256SUMS")"

case "$EXPECTED_SHA" in
  [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])
    ;;
  *)
    printf 'error: SHA256SUMS is missing a valid SHA-256 entry for %s\n' "$ARCHIVE" >&2
    exit 1
    ;;
esac

ACTUAL_SHA="$(compute_sha256 "$TMP_DIR/$ARCHIVE" | tr 'A-F' 'a-f')"
if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
  printf 'error: SHA-256 verification failed for %s\n' "$ARCHIVE" >&2
  printf '  expected: %s\n' "$EXPECTED_SHA" >&2
  printf '  actual:   %s\n' "$ACTUAL_SHA" >&2
  exit 1
fi
printf 'Verified SHA-256: %s\n' "$ACTUAL_SHA"

tar -C "$TMP_DIR" -xzf "$TMP_DIR/$ARCHIVE"
EXTRACTED_BIN="$TMP_DIR/axiom-${VERSION}-${TARGET}/axiom"
if [ ! -f "$EXTRACTED_BIN" ]; then
  printf 'error: expected binary axiom-%s-%s/axiom not found in archive\n' "$VERSION" "$TARGET" >&2
  exit 1
fi

mkdir -p "$INSTALL_DIR"
TMP_TARGET="${INSTALL_DIR}/.axiom.tmp.$$"
cp "$EXTRACTED_BIN" "$TMP_TARGET"
chmod 0755 "$TMP_TARGET"
mv -f "$TMP_TARGET" "${INSTALL_DIR}/axiom"

"${INSTALL_DIR}/axiom" lang-spec --format json >/dev/null
printf 'Installed Axiom %s to %s/axiom\n' "$VERSION" "$INSTALL_DIR"

case ":${PATH:-}:" in
  *":${INSTALL_DIR}:"*)
    ;;
  *)
    printf 'Add %s to your PATH to run `axiom` directly:\n' "$INSTALL_DIR"
    printf '  export PATH="%s:$PATH"\n' "$INSTALL_DIR"
    ;;
esac
