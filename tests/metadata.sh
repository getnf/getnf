#!/usr/bin/env bash
# Offline metadata failures and recovery, with no installed-font access.
set -euo pipefail
repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'command rm -rf -- "$fixture"' EXIT

for scenario in http404 http429 http500 transport empty error malformed bad-tag no-assets bad-name stage write rename; do
    case_dir="$fixture/$scenario"
    mkdir -p "$case_dir/home"
    # Functions below are invoked indirectly by main.
    # shellcheck disable=SC2329,SC2034
    (
        export HOME="$case_dir/home" XDG_DATA_HOME="$case_dir/data"
        # shellcheck source=/dev/null
        source <(sed '$d' "$repo_root/getnf")
        mkdir -p "$GETNF_DIR"
        printf 'v1.0.0\nOldFont\n' > "$RELEASE_CATALOG_FILE"
        failing=true
        check_dependencies() { return 0; }
        sudo() {
            touch "$case_dir/unexpected"
            return 99
        }
        install_font() { touch "$case_dir/unexpected"; }
        get_installed_catalog_fonts() { touch "$case_dir/unexpected"; }
        curl() {
            [[ "$*" == *--fail* ]] || return 99
            [[ "${*: -1}" == "$NERDFONTSAPI/releases/latest" ]] || return 99
            local asset_url="$NERDFONTSREPO/releases/download/v2.0.0"
            if [[ "$failing" == true ]]; then
                case "$scenario" in
                    http*) return 22 ;;
                    transport)
                        printf '{"tag_name":"v2.0.0","assets":[{"browser_download_url":"%s/Hack.tar.xz"}]}' "$asset_url"
                        return 28
                        ;;
                    empty) return 0 ;;
                    malformed)
                        printf 'not JSON'
                        return 0
                        ;;
                    error)
                        printf '{"message":"API error"}'
                        return 0
                        ;;
                    bad-tag)
                        printf '{"tag_name":"../bad"}'
                        return 0
                        ;;
                    no-assets)
                        printf '{"tag_name":"v2.0.0","assets":[]}'
                        return 0
                        ;;
                    bad-name)
                        printf '{"tag_name":"v2.0.0","assets":[{"browser_download_url":"%s/../bad.tar.xz"}]}' "$asset_url"
                        return 0
                        ;;
                esac
            fi
            printf '{"tag_name":"v2.0.0","assets":[{"name":"Hack.tar.xz","browser_download_url":"%s/Hack.tar.xz"},{"name":"FiraCode.tar.xz","browser_download_url":"%s/FiraCode.tar.xz"}]}' "$asset_url" "$asset_url"
        }
        mktemp() {
            if [[ "$failing" == true && "$1" == "$RELEASE_CATALOG_FILE".tmp.* ]]; then
                case "$scenario" in
                    stage) return 1 ;;
                    write)
                        command mkdir -p "$case_dir/write-target"
                        printf '%s\n' "$case_dir/write-target"
                        return 0
                        ;;
                esac
            fi
            command mktemp "$@"
        }
        mv() {
            if [[ "$failing" == true && "$scenario" == rename && "${*: -1}" == "$RELEASE_CATALOG_FILE" ]]; then return 1; fi
            command mv "$@"
        }
        if main -i Hack > "$case_dir/output" 2>&1; then
            echo "Unexpected metadata success: $scenario" >&2
            exit 1
        fi
        test ! -e "$case_dir/unexpected"
        diff -u <(printf 'v1.0.0\nOldFont\n') "$RELEASE_CATALOG_FILE"
        failing=false
        fetch_release_catalog
        save_and_load_catalog
        diff -u <(printf 'v2.0.0\nFiraCode\nHack\n') "$RELEASE_CATALOG_FILE"
        test "${ALL_FONTS[*]}" = 'FiraCode Hack'
        RELEASE=''
        RELEASE_CATALOG=''
        read_release_catalog
        test "$RELEASE" = v2.0.0
        test "$RELEASE_CATALOG" = $'FiraCode\nHack'
        test -z "$(find "$GETNF_DIR" -name '*.tmp.*' -print)"
    )
done
printf 'Metadata failure and recovery tests passed\n'
