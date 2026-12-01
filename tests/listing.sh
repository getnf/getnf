#!/usr/bin/env bash
# Exercise the CLI with isolated font paths and fail on startup side effects.
set -euo pipefail
repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT

export HOME="$fixture/home" XDG_DATA_HOME="$fixture/data"
export GETNF_UNEXPECTED_CALLS="$fixture/unexpected"
export LC_ALL=C
state="$XDG_DATA_HOME/getnf"
global_fonts="$fixture/global-fonts"
if [[ "$(uname)" == Darwin ]]; then
    local_fonts="$HOME/Library/Fonts"
else
    local_fonts="$HOME/.local/share/fonts"
fi

mkdir -p "$HOME" "$fixture/bin"
# Redirect only the global path assignments, leaving scope selection intact.
# shellcheck disable=SC2016
sed -e 's|FONT_DIR="/usr/local/share/fonts"|FONT_DIR="${HOME}/../global-fonts"|' \
    -e 's|FONT_DIR="/Library/Fonts"|FONT_DIR="${HOME}/../global-fonts"|' \
    "$repo_root/getnf" > "$fixture/getnf"

cat > "$fixture/bin/unexpected" << 'MOCK'
#!/usr/bin/env bash
printf '%s\n' "${0##*/}" >> "$GETNF_UNEXPECTED_CALLS"
exit 99
MOCK
chmod +x "$fixture/bin/unexpected"
for cmd in curl sudo mktemp mkdir xdg-user-dir; do
    ln -s unexpected "$fixture/bin/$cmd"
done

check_listing() {
    local expected="$1"
    shift
    PATH="$fixture/bin:$PATH" bash "$fixture/getnf" "$@" > "$fixture/stdout" 2> "$fixture/stderr"
    diff -u <(printf '%s\n' "$expected") "$fixture/stdout"
    test ! -s "$fixture/stderr"
    test ! -e "$GETNF_UNEXPECTED_CALLS"
}

check_listing 'No installed Nerd Fonts found.' -l
check_listing 'No globally installed Nerd Fonts found.' -gl
test ! -e "$XDG_DATA_HOME"
test ! -e "$local_fonts"
test ! -e "$global_fonts"

mkdir -p "$state/releases" "$local_fonts"/{Hack,LocalOnly,Legacy} "$global_fonts"/{Hack,GlobalOnly,Legacy}
printf '%s\n' v1 > "$state/releases/Hack_release.txt"
printf '%s\n' v2 > "$state/releases/Hack_release.global.txt"
printf '%s\n' v3 > "$state/releases/LocalOnly_release.txt"
printf '%s\n' v4 > "$state/releases/GlobalOnly_release.global.txt"
printf '%s\n' v5 > "$state/releases/Stale_release.txt"
printf '%s\n' v6 > "$state/releases/RegularFile_release.txt"
touch "$local_fonts/RegularFile"
# A directory whose record belongs to the other scope is not marked here.
mkdir "$global_fonts/LocalOnly" "$local_fonts/GlobalOnly"

check_listing $'\nInstalled Nerd Fonts:\nHack - v1\nLocalOnly - v3' -l
check_listing $'\nInstalled Nerd Fonts (globally):\nGlobalOnly - v4\nHack - v2' -gl

printf '%s\n' Leg Legacy LegacyExtra RegularFile > "$state/all_fonts.txt"
mkdir "$local_fonts/Legac" "$global_fonts/Legac"
check_listing $'\nInstalled Nerd Fonts:\nHack - v1\nLocalOnly - v3' -kl
check_listing $'\nInstalled Nerd Fonts (globally):\nGlobalOnly - v4\nHack - v2' -l -g

printf '%s\n' v3.5.1 Legacy > "$state/all_fonts.txt"
check_listing $'\nInstalled Nerd Fonts:\nHack - v1\nLegacy - unknown version\nLocalOnly - v3' -l
check_listing $'\nInstalled Nerd Fonts (globally):\nGlobalOnly - v4\nHack - v2\nLegacy - unknown version' -gl
printf 'Offline installed-font listing tests passed\n'
