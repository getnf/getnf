#!/usr/bin/env bash
# Run from the repository root: bash tests/arguments.sh
set -euo pipefail

fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT

export HOME="$fixture/home" XDG_DATA_HOME="$fixture/data" TMPDIR="$fixture/tmp"
export GETNF_UNEXPECTED_CALLS="$fixture/unexpected"
global_font="$fixture/global-fonts/Hack"
marker="$XDG_DATA_HOME/getnf/releases/Hack_release.global.txt"
mkdir -p "$HOME" "$TMPDIR" "$fixture/bin" "$global_font" "${marker%/*}"
printf '%s\n' v1 > "$marker"
# Redirect both potential system font directories into the fixture.
# shellcheck disable=SC2016
sed -e 's|FONT_DIR="/usr/local/share/fonts"|FONT_DIR="${HOME}/../global-fonts"|' \
    -e 's|FONT_DIR="/Library/Fonts"|FONT_DIR="${HOME}/../global-fonts"|' \
    getnf > "$fixture/getnf"

cat > "$fixture/bin/unexpected" << 'MOCK'
#!/usr/bin/env bash
printf '%s\n' "${0##*/}" >> "$GETNF_UNEXPECTED_CALLS"
exit 99
MOCK
chmod +x "$fixture/bin/unexpected"
for cmd in curl sudo mktemp mkdir xdg-user-dir rm fzf; do
    ln -s unexpected "$fixture/bin/$cmd"
done

run_getnf() (
    cd -- "$fixture"
    PATH="$fixture/bin:$PATH" bash "$fixture/getnf" "$@" < /dev/null
)

run_getnf -h > "$fixture/help" 2> "$fixture/stderr"
test -s "$fixture/help"
test ! -s "$fixture/stderr"

expect_usage_error() {
    local message="$1" status=0
    shift
    run_getnf "$@" > "$fixture/stdout" 2> "$fixture/stderr" || status=$?
    if [[ "$status" != 1 ]]; then
        printf 'Expected exit status 1 for <%s>, got %s\n' "$*" "$status" >&2
        exit 1
    fi
    test ! -s "$fixture/stdout"
    printf '%s\n\n' "$message" > "$fixture/expected"
    cat "$fixture/help" >> "$fixture/expected"
    diff -u "$fixture/expected" "$fixture/stderr"
}

expect_usage_error 'Unknown option: -x' -x
expect_usage_error 'Unknown option: -x' -gx
expect_usage_error "Option '-i' requires at least one font name." -i
expect_usage_error "Option '-u' requires at least one font name." -u
expect_usage_error 'Unexpected argument: Other. Quote multiple font names.' -u Hack Other

# Test every distinct pair in both orders, with a managed global font present
# so accidental uninstall dispatch would reach sudo.
operations=(-l -L -f -iHack -uHack -U)
for first in "${operations[@]}"; do
    for second in "${operations[@]}"; do
        [[ "$first" != "$second" ]] || continue
        expect_usage_error "Options '${first:0:2}' and '${second:0:2}' cannot be combined." \
            -g "$first" "$second"
    done
done
expect_usage_error "Options '-i' and '-f' cannot be combined." -i Hack -gf
expect_usage_error "Options '-f' and '-i' cannot be combined." -gfi Hack
expect_usage_error "Options '-u' and '-U' cannot be combined." -u Hack -gU
expect_usage_error "Options '-U' and '-u' cannot be combined." -gUu Hack
expect_usage_error "Options '-i' and '-f' cannot be combined." -i '' -f

for scope_order in before after grouped; do
    case "$scope_order" in
        before) run_getnf -g -l ;;
        after) run_getnf -l -g ;;
        grouped) run_getnf -gl -l ;;
    esac > "$fixture/stdout" 2> "$fixture/stderr"
    diff -u <(printf '\nInstalled Nerd Fonts (globally):\nHack - v1\n') "$fixture/stdout"
    test ! -s "$fixture/stderr"
done

run_getnf -flh > "$fixture/stdout" 2> "$fixture/stderr"
diff -u "$fixture/help" "$fixture/stdout"
test ! -s "$fixture/stderr"
run_getnf -V > "$fixture/version"
run_getnf -flV > "$fixture/stdout" 2> "$fixture/stderr"
diff -u "$fixture/version" "$fixture/stdout"
test ! -s "$fixture/stderr"

if [[ -e "$GETNF_UNEXPECTED_CALLS" ]]; then
    printf 'Unexpected calls during argument tests:\n' >&2
    cat "$GETNF_UNEXPECTED_CALLS" >&2
    exit 1
fi
test -d "$global_font"
test -f "$marker"
test -z "$(find "$HOME" "$TMPDIR" -mindepth 1 -print)"
