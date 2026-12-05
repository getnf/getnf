#!/usr/bin/env bash
# Exercise both catalog listing scopes with isolated state and mocked GitHub.
set -euo pipefail
repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT

mkdir "$fixture/bin"
cat > "$fixture/bin/mock" << 'MOCK'
#!/usr/bin/env bash
state="$XDG_DATA_HOME/getnf"
case "${0##*/}" in
    curl)
        if [[ "${*: -1}" == 'https://api.github.com/repos/ryanoasis/nerd-fonts/releases/latest' &&
            " $* " == *' --fail '* && " $* " == *' --connect-timeout 10 --max-time 30 --retry 0 '* ]]; then
            printf '%s\n' curl >> "$CASE_DIR/requests"
            assets='https://github.com/ryanoasis/nerd-fonts/releases/download'
            case "$SCENARIO" in
                fresh | upgrade | save-failure)
                    printf '{"tag_name":"v2.0.0","assets":[{"name":"Hack.tar.xz","browser_download_url":"%s/v2.0.0/Hack.tar.xz"},{"browser_download_url":"%s/v2.0.0/FiraCode.tar.xz","name":"FiraCode.tar.xz"},{"name":"Duplicate","browser_download_url":"%s/v2.0.0/Hack.tar.xz"},{"name":"ZipOnly.zip","browser_download_url":"%s/v2.0.0/ZipOnly.zip"},{"name":"OtherRelease.tar.xz","browser_download_url":"%s/v1.0.0/OtherRelease.tar.xz"}]}' \
                        "$assets" "$assets" "$assets" "$assets" "$assets"
                    exit 0
                    ;;
                truncated-response)
                    printf '{"tag_name":"v2.0.0","assets":[{"name":"Partial.tar.xz","browser_download_url":"%s/v2.0.0/Partial.tar.xz"}]' "$assets"
                    exit 0
                    ;;
                invalid-response)
                    printf '{"tag_name":"v2.0.0","assets":[{"name":"ZipOnly.zip","browser_download_url":"%s/v2.0.0/ZipOnly.zip"}]}' "$assets"
                    exit 0
                    ;;
                *)
                    printf '%s\n' 'curl: mock request failed' >&2
                    printf '{"tag_name":"v2.0.0","assets":[{"name":"Partial.tar.xz","browser_download_url":"%s/v2.0.0/Partial.tar.xz"}]}' "$assets"
                    exit 22
                    ;;
            esac
        fi
        ;;
    mkdir)
        if [[ "$#" == 2 && "$1" == -p && "$2" == "$state" ]]; then
            command -p mkdir "$@"
            exit $?
        fi
        ;;
    mktemp)
        if [[ "$#" == 1 && "$1" == "$state/all_fonts.txt.tmp.XXXXXX" ]]; then
            command -p mktemp "$@"
            exit $?
        fi
        ;;
    mv)
        if [[ "${*: -1}" == "$state/all_fonts.txt" ]]; then
            [[ "$SCENARIO" != save-failure ]] || exit 1
            command -p mv "$@"
            exit $?
        fi
        ;;
esac
printf '%s %s\n' "${0##*/}" "$*" >> "$CASE_DIR/unexpected"
exit 99
MOCK
chmod +x "$fixture/bin/mock"
for cmd in curl mkdir mktemp mv sudo xdg-user-dir; do
    ln -s mock "$fixture/bin/$cmd"
done

for scenario in fresh upgrade cached legacy-cache invalid-response truncated-response missing-cache invalid-cache save-failure; do
    for flags in -L -gL; do
        case_dir="$fixture/$scenario$flags"
        state="$case_dir/data/getnf"
        mkdir -p "$case_dir/home"
        if [[ "$scenario" != fresh && "$scenario" != missing-cache ]]; then
            mkdir -p "$state"
            printf 'v1.0.0\n' > "$state/release.txt"
            case "$scenario" in
                upgrade | legacy-cache) printf 'OldFont\n' > "$case_dir/old" ;;
                invalid-cache) printf 'v1.0.0\nOldFont\n../bad\n' > "$case_dir/old" ;;
                *) printf 'v1.0.0\nOldFont\n' > "$case_dir/old" ;;
            esac
            cp "$case_dir/old" "$state/all_fonts.txt"
        fi

        status=0
        HOME="$case_dir/home" XDG_DATA_HOME="$case_dir/data" PATH="$fixture/bin:$PATH" \
            CASE_DIR="$case_dir" SCENARIO="$scenario" \
            bash "$repo_root/getnf" "$flags" > "$case_dir/stdout" 2> "$case_dir/stderr" || status=$?
        diff -u <(printf 'curl\n') "$case_dir/requests"
        test ! -e "$case_dir/unexpected"
        test ! -e "$state/releases"

        case "$scenario" in
            fresh | upgrade | save-failure)
                test "$status" -eq 0
                diff -u <(printf '\nNerd Fonts v2.0.0:\nFiraCode\nHack\n') "$case_dir/stdout"
                if [[ "$scenario" != save-failure ]]; then
                    diff -u <(printf 'v2.0.0\nFiraCode\nHack\n') "$state/all_fonts.txt"
                    test ! -s "$case_dir/stderr"
                else
                    grep -q 'Could not save metadata' "$case_dir/stderr"
                fi
                ;;
            cached | invalid-response | truncated-response)
                test "$status" -eq 0
                diff -u <(printf '\nNerd Fonts v1.0.0:\nOldFont\n') "$case_dir/stdout"
                diff -u <(printf '%s\n' 'Using cached font catalog, which may be stale.') "$case_dir/stderr"
                ;;
            missing-cache | invalid-cache | legacy-cache)
                test "$status" -ne 0
                test ! -s "$case_dir/stdout"
                diff -u <(printf '%s\n' 'Could not refresh the font catalog and no usable cached release catalog is available. Run getnf -L when online to refresh it.') "$case_dir/stderr"
                ;;
        esac

        if [[ -f "$case_dir/old" && "$scenario" != upgrade ]]; then
            cmp "$case_dir/old" "$state/all_fonts.txt"
            diff -u <(printf 'v1.0.0\n') "$state/release.txt"
        fi
        if [[ -d "$state" ]]; then
            test -z "$(find "$state" -name '*.tmp.*' -print)"
        fi
        if [[ "$scenario" == missing-cache ]]; then
            test ! -e "$case_dir/data"
        fi
    done
done
case_dir="$fixture/fresh-L"
# The installer uses the same tag and archive names as listing.
# shellcheck disable=SC2329,SC2034
(
    export HOME="$case_dir/home" XDG_DATA_HOME="$case_dir/data"
    # shellcheck source=/dev/null
    source <(sed '$d' "$repo_root/getnf")
    check_dependencies() { return 0; }
    curl() {
        CASE_DIR="$case_dir" SCENARIO=fresh "$fixture/bin/curl" "$@"
    }
    install_font() { printf '%s %s\n' "$RELEASE" "$1" > "$case_dir/installed"; }
    main -i Hack
) > "$case_dir/install-output" 2>&1
diff -u <(printf 'v2.0.0 Hack\n') "$case_dir/installed"
test ! -e "$case_dir/unexpected"
printf 'Catalog listing tests passed\n'
