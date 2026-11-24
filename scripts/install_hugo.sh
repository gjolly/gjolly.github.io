#!/usr/bin/env bash
set -euo pipefail

# Install the latest extended release, as required by the site build.
case "$(uname -sm)" in
  'Linux x86_64') arch=amd64 ;;
  'Linux aarch64') arch=arm64 ;;
  *) echo 'Unsupported platform: Hugo installation requires Linux amd64 or arm64.' >&2; exit 1 ;;
esac

install_dir="${HOME}/.local/bin"
mkdir -p "$install_dir"
install_dir="$(cd "$install_dir" && pwd)"
temp_dir="$(mktemp -d)"
trap 'rm -rf "$temp_dir"' EXIT

release_url=https://github.com/gohugoio/hugo/releases
version="$(curl --fail --silent --show-error --location \
  https://api.github.com/repos/gohugoio/hugo/releases/latest \
  | python3 -c 'import json, sys; print(json.load(sys.stdin)["tag_name"].removeprefix("v"))')"
archive="hugo_extended_${version}_linux-${arch}.tar.gz"
checksums="hugo_${version}_checksums.txt"

for file in "$archive" "$checksums"; do
  curl --fail --silent --show-error --location --retry 3 \
    "${release_url}/download/v${version}/${file}" --output "${temp_dir}/${file}"
done

(
  cd "$temp_dir"
  # Check only the archive we downloaded, failing if its checksum is missing.
  awk -v archive="$archive" '$2 == archive { print }' "$checksums" \
    | sha256sum --check --strict -
)
tar -xzf "${temp_dir}/${archive}" -C "$temp_dir" hugo
install -m 0755 "${temp_dir}/hugo" "${install_dir}/hugo"

if [[ -n "${GITHUB_PATH:-}" ]]; then
  echo "$install_dir" >> "$GITHUB_PATH"
fi
"${install_dir}/hugo" version
