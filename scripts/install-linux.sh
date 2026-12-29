#!/usr/bin/env bash
set -Eeuo pipefail

REPOSITORY='Nascent-Global/FinTrack'
ASSET='FinTrack-linux-x64.tar.gz'
API_URL="https://api.github.com/repos/${REPOSITORY}/releases/latest"

fail() {
  printf 'FinTrack installer: %s\n' "$1" >&2
  exit 1
}

for command_name in tar sed mktemp; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command not found: ${command_name}"
done

case "$(uname -m)" in
  x86_64|amd64) ;;
  *) fail 'the current Linux release is built for x86_64 systems.' ;;
esac

if command -v curl >/dev/null 2>&1; then
  fetch() { curl --fail --location --silent --show-error "$@"; }
  download() { curl --fail --location --silent --show-error --output "$1" "$2"; }
elif command -v wget >/dev/null 2>&1; then
  fetch() { wget --quiet --output-document=- "$@"; }
  download() { wget --quiet --output-document="$1" "$2"; }
else
  fail 'install curl or wget, then run this script again.'
fi

if [[ -z "${HOME:-}" ]]; then
  fail 'HOME is not set.'
fi

release_json="$(fetch "$API_URL")" || fail 'could not read the latest GitHub Release.'
tag="$(printf '%s\n' "$release_json" | sed -n 's/^[[:space:]]*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
[[ -n "$tag" ]] || fail 'no published FinTrack release was found.'
safe_tag="${tag//[^a-zA-Z0-9._-]/_}"

download_url="https://github.com/${REPOSITORY}/releases/download/${tag}/${ASSET}"
install_root="${HOME}/.local/opt/fintrack"
release_dir="${install_root}/releases/${safe_tag}"
applications_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/applications"
temporary_dir="$(mktemp -d)"
trap 'rm -rf "$temporary_dir"' EXIT

if [[ ! -x "${release_dir}/bundle/fintrack" ]]; then
  printf 'Downloading FinTrack %s for Linux…\n' "$tag"
  archive="${temporary_dir}/${ASSET}"
  download "$archive" "$download_url" || fail 'download failed. Check your internet connection and try again.'
  tar -xzf "$archive" -C "$temporary_dir" || fail 'the downloaded Linux package could not be unpacked.'
  [[ -x "${temporary_dir}/bundle/fintrack" ]] || fail 'the release archive does not contain the FinTrack application.'

  mkdir -p "${release_dir}/bundle"
  cp -a "${temporary_dir}/bundle/." "${release_dir}/bundle/"
fi

mkdir -p "$install_root"
link_temp="${install_root}/current.new.$$"
ln -s "releases/${safe_tag}" "$link_temp"
mv -Tf "$link_temp" "${install_root}/current"

app_path="${install_root}/current/bundle/fintrack"
icon_path="${install_root}/current/bundle/data/flutter_assets/assets/fintrack_icon.png"
[[ -x "$app_path" ]] || fail 'the installed application executable is missing.'
[[ -f "$icon_path" ]] || fail 'the installed application icon is missing.'

mkdir -p "$applications_dir"
desktop_file="${applications_dir}/fintrack.desktop"
desktop_tmp="${temporary_dir}/fintrack.desktop"
escape_exec() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '"%s"' "$value"
}
escape_value() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value// /\\s}"
  value="${value//$'\t'/\\t}"
  value="${value//\"/\\\"}"
  printf '%s' "$value"
}
{
  printf '[Desktop Entry]\n'
  printf 'Version=1.0\n'
  printf 'Type=Application\n'
  printf 'Name=FinTrack\n'
  printf 'Comment=Offline-first personal finance tracker\n'
  printf 'Exec=%s\n' "$(escape_exec "$app_path")"
  printf 'Icon=%s\n' "$(escape_value "$icon_path")"
  printf 'Terminal=false\n'
  printf 'Categories=Office;Finance;\n'
  printf 'StartupWMClass=fintrack\n'
} > "$desktop_tmp"
install -m 0644 "$desktop_tmp" "$desktop_file"

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$applications_dir" >/dev/null 2>&1 || true
fi

printf 'FinTrack %s is installed. Open “FinTrack” from your application menu.\n' "$tag"
printf 'Launcher: %s\n' "$desktop_file"
printf 'To start it now: %s\n' "$app_path"

if command -v ldd >/dev/null 2>&1; then
  missing_libraries="$(ldd "$app_path" 2>/dev/null | sed -n 's/^[[:space:]]*\([^[:space:]]*\)[[:space:]]*=> not found.*/\1/p')"
  if [[ -n "$missing_libraries" ]]; then
    printf '\nSome Linux runtime libraries are missing on this system:\n%s\n' "$missing_libraries" >&2
    printf 'Install the matching GTK 3/runtime packages from your distribution, then launch FinTrack again.\n' >&2
  fi
fi
