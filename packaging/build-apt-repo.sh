#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 ]]; then
    echo "Usage: $0 PACKAGE.deb OUTPUT_DIRECTORY [GPG_PASSPHRASE_FILE]" >&2
    exit 2
fi

PACKAGE_PATH="$(realpath "$1")"
mkdir -p "$2"
OUTPUT_DIR="$(cd "$2" && pwd)"
PASSPHRASE_FILE="${3:-}"
PACKAGE_NAME="bilberry-flash-checker"
ARCHITECTURES=(amd64 arm64 armhf i386 ppc64el riscv64 s390x)

if [[ "$(dpkg-deb -f "$PACKAGE_PATH" Package)" != "$PACKAGE_NAME" ]]; then
    echo "Unexpected package name in $PACKAGE_PATH" >&2
    exit 1
fi

if [[ "$(dpkg-deb -f "$PACKAGE_PATH" Architecture)" != "all" ]]; then
    echo "Expected an architecture-independent package in $PACKAGE_PATH" >&2
    exit 1
fi

if ! command -v dpkg-scanpackages >/dev/null 2>&1; then
    echo "dpkg-scanpackages is required (install dpkg-dev)." >&2
    exit 1
fi

if ! command -v gpg >/dev/null 2>&1; then
    echo "gpg is required to sign the APT repository." >&2
    exit 1
fi

mkdir -p "$OUTPUT_DIR/pool/main/b/$PACKAGE_NAME"
cp "$PACKAGE_PATH" "$OUTPUT_DIR/pool/main/b/$PACKAGE_NAME/"

for architecture in "${ARCHITECTURES[@]}"; do
    index_dir="$OUTPUT_DIR/dists/stable/main/binary-$architecture"
    mkdir -p "$index_dir"
    (
        cd "$OUTPUT_DIR"
        dpkg-scanpackages --multiversion pool/main /dev/null > "$index_dir/Packages"
        gzip -9n -c "$index_dir/Packages" > "$index_dir/Packages.gz"
    )
done

release_file="$OUTPUT_DIR/dists/stable/Release"
mkdir -p "$(dirname "$release_file")"
{
    echo "Origin: PercevalSA"
    echo "Label: Bilberry Flash Checker"
    echo "Suite: stable"
    echo "Codename: stable"
    echo "Date: $(date -Ru)"
    echo "Architectures: ${ARCHITECTURES[*]}"
    echo "Components: main"
    echo "Description: Bilberry Flash Checker APT repository"
    echo "SHA256:"
    while IFS= read -r -d '' index_file; do
        relative_path="${index_file#"$OUTPUT_DIR/"}"
        checksum="$(sha256sum "$index_file" | cut -d ' ' -f 1)"
        size="$(stat -c '%s' "$index_file")"
        printf ' %s %s %s\n' "$checksum" "$size" "$relative_path"
    done < <(find "$OUTPUT_DIR/dists/stable/main" -type f \( -name Packages -o -name Packages.gz \) -print0 | sort -z)
} > "$release_file"

key_fingerprint="$(gpg --batch --with-colons --list-secret-keys | awk -F: '$1 == "fpr" { print $10; exit }')"
if [[ -z "$key_fingerprint" ]]; then
    echo "No private signing key was imported into GPG." >&2
    exit 1
fi

gpg_options=(--batch --yes --local-user "$key_fingerprint")
if [[ -n "$PASSPHRASE_FILE" ]]; then
    if [[ ! -f "$PASSPHRASE_FILE" ]]; then
        echo "GPG passphrase file not found: $PASSPHRASE_FILE" >&2
        exit 1
    fi
    gpg_options+=(--pinentry-mode loopback --passphrase-file "$PASSPHRASE_FILE")
fi

gpg "${gpg_options[@]}" --digest-algo SHA256 --clearsign --output "$OUTPUT_DIR/dists/stable/InRelease" "$release_file"
gpg "${gpg_options[@]}" --digest-algo SHA256 --armor --detach-sign --output "$release_file.gpg" "$release_file"
gpg --batch --armor --export "$key_fingerprint" > "$OUTPUT_DIR/archive-keyring.asc"
