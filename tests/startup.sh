#!/usr/bin/env bash
# Offline startup and request failures; privileged paths and sudo stay inside fixtures.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'command rm -rf -- "$fixture"' EXIT

for global in false true; do
    for keep in false true; do
        for scenario in download font state sudo; do
            if [[ "$scenario" == sudo && "$global" == false ]]; then continue; fi
            case_dir="$fixture/$global-$keep-$scenario"
            command mkdir -p "$case_dir/home" "$case_dir/sentinel"
            # Mocks are called indirectly by the sourced startup functions.
            # shellcheck disable=SC2329,SC2030,SC2031,SC2034
            (
                export HOME="$case_dir/home" XDG_DATA_HOME="$case_dir/data"
                # shellcheck source=/dev/null
                source <(sed '$d' "$repo_root/getnf")
                set +e
                get_font_dir() { FONT_DIR="$case_dir/fonts"; }
                xdg-user-dir() { printf '%s\n' "$case_dir/downloads"; }
                mktemp() {
                    if [[ "$scenario" == download ]]; then
                        # Failed output must never become a cleanup target.
                        printf '%s\n' "$case_dir/sentinel"
                        return 1
                    fi
                    command mkdir -p "$case_dir/temporary"
                    printf '%s\n' "$case_dir/temporary"
                }
                mkdir() {
                    printf '%s\n' "$*" >> "$case_dir/mkdir-log"
                    case "$scenario:$2" in
                        "download:$case_dir/downloads/getnf" | "font:$case_dir/fonts" | "state:$FONT_RELEASES_DIR") return 1 ;;
                    esac
                    command mkdir "$@"
                }
                sudo() {
                    touch "$case_dir/sudo-called"
                    [[ "$scenario" != sudo ]] || return 1
                    [[ "$*" == "mkdir -p $case_dir/fonts" ]] || return 99
                    "$@"
                }
                curl() {
                    touch "$case_dir/unexpected"
                    return 99
                }
                fetch_release_catalog() { touch "$case_dir/unexpected"; }
                save_and_load_catalog() { touch "$case_dir/unexpected"; }
                install_font() { touch "$case_dir/unexpected"; }
                args=(-i Hack)
                [[ "$global" == false ]] || args+=(-g)
                [[ "$keep" == false ]] || args+=(-k)
                main "${args[@]}" > "$case_dir/output" 2>&1
                status=$?
                exit "$status"
            ) && {
                echo "Unexpected startup success: $case_dir" >&2
                exit 1
            }
            test ! -e "$case_dir/unexpected"
            test ! -e "$case_dir/data/getnf/release.txt"
            test ! -e "$case_dir/data/getnf/all_fonts.txt"
            test -d "$case_dir/sentinel"
            grep -q 'Could not create' "$case_dir/output"
            if [[ "$keep" == false ]]; then
                test ! -e "$case_dir/temporary"
            elif [[ "$scenario" != download ]]; then
                test -d "$case_dir/downloads/getnf"
            fi
            if [[ "$scenario" == download ]]; then
                test ! -e "$case_dir/fonts"
                test ! -e "$case_dir/sudo-called"
            fi
            test ! -e "$case_dir/data/getnf/releases"
        done
    done
done
printf 'Startup failure tests passed\n'

for failure in metadata archive; do
    case_dir="$fixture/$failure"
    mkdir -p "$case_dir/home" "$case_dir/tmp"
    args=(-i Hack)
    if [[ "$failure" == archive ]]; then
        args=(-U)
        mkdir -p "$case_dir/fonts/Hack"
    fi

    status=0
    # Mocks are called indirectly by main.
    # shellcheck disable=SC2329,SC2030,SC2031,SC2034
    (
        export HOME="$case_dir/home" XDG_DATA_HOME="$case_dir/data" TMPDIR="$case_dir/tmp"
        # shellcheck source=/dev/null
        source <(sed '$d' "$repo_root/getnf")
        get_font_dir() { FONT_DIR="$case_dir/fonts"; }
        sudo() {
            touch "$case_dir/unexpected-sudo"
            return 99
        }
        curl() {
            local url="${!#}"
            printf '%s\n' "$url" >> "$case_dir/requests"
            case "$url" in
                https://api.github.com/repos/ryanoasis/nerd-fonts/releases/latest)
                    if [[ "$failure" == metadata ]]; then
                        echo 'curl: (6) Could not resolve host: api.github.com' >&2
                        return 6
                    fi
                    printf '{"tag_name":"v2.0.0","assets":[{"name":"Hack.tar.xz","browser_download_url":"%s/releases/download/v2.0.0/Hack.tar.xz"}]}\n' "$NERDFONTSREPO"
                    ;;
                https://github.com/ryanoasis/nerd-fonts/releases/download/v2.0.0/Hack.tar.xz)
                    echo 'curl: (22) The requested URL returned error: 503' >&2
                    return 22
                    ;;
                *) return 99 ;;
            esac
        }
        main "${args[@]}"
    ) > "$case_dir/stdout" 2> "$case_dir/stderr" || status=$?

    printf '%s\n' 'https://api.github.com/repos/ryanoasis/nerd-fonts/releases/latest' > "$case_dir/expected"
    if [[ "$failure" == archive ]]; then
        printf '%s\n' 'https://github.com/ryanoasis/nerd-fonts/releases/download/v2.0.0/Hack.tar.xz' >> "$case_dir/expected"
    fi
    diff -u "$case_dir/expected" "$case_dir/requests"
    test "$status" = 1
    test ! -e "$case_dir/unexpected-sudo"
    if [[ "$failure" == archive ]]; then
        grep -Fq 'curl: (22) The requested URL returned error: 503' "$case_dir/stderr"
        grep -Fq 'Failed to install: Hack.' "$case_dir/stderr"
    else
        grep -Fq 'curl: (6) Could not resolve host: api.github.com' "$case_dir/stderr"
        grep -Fq 'Could not fetch latest release metadata.' "$case_dir/stderr"
    fi
done
printf 'Install and update request failure tests passed\n'
