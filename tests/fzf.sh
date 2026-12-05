#!/usr/bin/env bash
# Offline selector behavior with isolated font paths and mocked installation.
set -euo pipefail
repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT

oversized=18446744073709551617
for scenario in success cancelled interrupt empty-fzf empty-menu no-match error error-with-output blank \
    menu-rejected-token menu-rejected-range menu-descending-range menu-eof menu-eof-partial \
    menu-rejected-arithmetic menu-rejected-oversized menu-decimal menu-directory-check \
    menu-wide menu-medium menu-narrow menu-no-width; do
    case_dir="$fixture/$scenario"
    mkdir -p "$case_dir/home"
    case "$scenario" in
        menu-rejected-token) printf '%s\n' '1,9' '2' 'q' ;;
        menu-rejected-range) printf '%s\n' '1,1-3' '2' 'q' ;;
        menu-descending-range) printf '%s\n' '1,2-1' '2' 'q' ;;
        menu-eof-partial) printf '%s' '1' ;;
        menu-rejected-arithmetic) printf '%s\n' '1,1+1' '1,1-1+1' '2' 'q' ;;
        menu-rejected-oversized)
            printf '%s\n' "1,$oversized" "1,$oversized-2" "1,1-$oversized" '2' 'q'
            ;;
        menu-decimal) printf '%s\n' '08,00008 08-09' ;;
        menu-directory-check | menu-wide | menu-medium | menu-narrow | menu-no-width) printf '%s\n' q ;;
    esac > "$case_dir/input"
    status=0
    # Mocks are called indirectly by main.
    # shellcheck disable=SC2329,SC2034
    (
        export HOME="$case_dir/home" XDG_DATA_HOME="$case_dir/data"
        cd -- "$case_dir"
        # shellcheck source=/dev/null
        source <(sed '$d' "$repo_root/getnf")
        check_dependencies() {
            FONT_DIR="$case_dir/fonts"
            DOWNLOAD_DIR="$case_dir/downloads"
            mkdir -p "$FONT_DIR" "$DOWNLOAD_DIR" "$FONT_RELEASES_DIR"
        }
        fetch_release_catalog() { RELEASE=v2.0.0; }
        save_and_load_catalog() {
            ALL_FONTS=('Family With Spaces' 'Other\Family')
            if [[ "$scenario" == success ]]; then
                ALL_FONTS+=(Hack)
                mkdir "$FONT_DIR/Hack"
                printf '%s\n' "$RELEASE" > "$(get_font_release_file Hack)"
            fi
            if [[ "$scenario" == menu-wide ]]; then
                ALL_FONTS+=(Hack Hasklig Iosevka Meslo)
            fi
            if [[ "$scenario" == menu-decimal ]]; then
                ALL_FONTS=(One Two Three Four Five Six Seven Eight Nine)
            fi
            if [[ "$scenario" == empty-* ]]; then
                ALL_FONTS=(Hack)
                mkdir "$FONT_DIR/Hack"
                printf '%s\n' "$RELEASE" > "$(get_font_release_file Hack)"
            fi
            if [[ "$scenario" == menu-directory-check ]]; then
                ALL_FONTS=(Hack)
                touch "$FONT_DIR/Hack"
                mkdir "$FONT_DIR/Retired"
                printf '%s\n' "$RELEASE" > "$(get_font_release_file Hack)"
                printf '%s\n' "$RELEASE" > "$(get_font_release_file Retired)"
            fi
        }
        sudo() {
            touch "$case_dir/unexpected-sudo"
            return 99
        }
        install_font() { printf '%s\n' "$1" >> "$case_dir/installations"; }
        stty() {
            case "$scenario" in
                menu-medium) printf '24 44\n' ;;
                menu-narrow) printf '24 30\n' ;;
                menu-no-width)
                    printf '%s\n' 'stty: terminal width unavailable' >&2
                    return 1
                    ;;
                *) printf '24 80\n' ;;
            esac
        }

        selector_parent=$BASHPID
        fzf() {
            cat > "$case_dir/selector-input"
            case "$scenario" in
                success) printf '%s\n' 'Family With Spaces' 'Other\Family' ;;
                cancelled)
                    printf '%s\n' 'Family With Spaces'
                    return 130
                    ;;
                interrupt)
                    printf '%s\n' 'Family With Spaces'
                    kill -s INT "$selector_parent"
                    return 130
                    ;;
                no-match) return 1 ;;
                error) return 2 ;;
                error-with-output)
                    printf '%s\n' 'Family With Spaces'
                    return 2
                    ;;
                blank) return 0 ;;
                *) return 99 ;;
            esac
        }
        if [[ "$scenario" == empty-menu || "$scenario" == menu-* ]]; then
            main
        elif [[ "$scenario" == success ]]; then
            main -agf
        else
            main -f
        fi
    ) < "$case_dir/input" > "$case_dir/stdout" 2> "$case_dir/stderr" || status=$?

    test ! -e "$case_dir/unexpected-sudo"
    test ! -e "$case_dir/downloads"
    if [[ "$scenario" == empty-* || "$scenario" == menu-* ]]; then
        test ! -e "$case_dir/selector-input"
    elif [[ "$scenario" == success ]]; then
        diff -u <(printf '%s\n' 'Family With Spaces' 'Other\Family' Hack) "$case_dir/selector-input"
    else
        diff -u <(printf '%s\n' 'Family With Spaces' 'Other\Family') "$case_dir/selector-input"
    fi
    if [[ "$scenario" == success ]]; then
        diff -u <(printf '%s\n' 'Family With Spaces' 'Other\Family') "$case_dir/installations"
    elif [[ "$scenario" == menu-rejected-* || "$scenario" == menu-descending-range ]]; then
        diff -u <(printf '%s\n' 'Other\Family') "$case_dir/installations"
    elif [[ "$scenario" == menu-decimal ]]; then
        diff -u <(printf '%s\n' Eight Nine) "$case_dir/installations"
    else
        test ! -e "$case_dir/installations"
    fi

    case "$scenario" in
        menu-rejected-* | menu-descending-range)
            test "$status" -eq 0
            ;;
        success | cancelled | interrupt | empty-* | menu-*)
            test "$status" -eq 0
            test ! -s "$case_dir/stderr"
            ;;
        *)
            test "$status" -eq 1
            case "$scenario" in
                no-match) diagnostic='No Nerd Fonts matched the fzf search.' ;;
                error*) diagnostic='fzf failed (exit status 2).' ;;
                blank) diagnostic='fzf returned no font selections.' ;;
            esac
            grep -Fxq "$diagnostic" "$case_dir/stderr"
            ;;
    esac
    if [[ "$scenario" == empty-* ]]; then
        diff -u <(printf '%s\n' 'No Nerd Fonts are available to select.') "$case_dir/stdout"
    fi
    case "$scenario" in
        menu-rejected-token) grep -Fxq 'Invalid option: 9. Enter a number from 1 to 2.' "$case_dir/stderr" ;;
        menu-rejected-range) grep -Fxq 'Invalid option: 3. Enter a number from 1 to 2.' "$case_dir/stderr" ;;
        menu-descending-range) grep -Fxq 'Invalid range: 2-1. Enter the lower number first.' "$case_dir/stderr" ;;
        menu-eof*) grep -Fxq 'Goodbye!' "$case_dir/stdout" ;;
        menu-directory-check)
            grep -Fq '1) Hack' "$case_dir/stdout"
            if grep -Fq 'Installed Nerd Fonts:' "$case_dir/stdout"; then
                exit 1
            fi
            ;;
        menu-wide | menu-medium | menu-narrow | menu-no-width)
            diff -u <(
                printf '\nNerd Fonts v2.0.0:\n'
                case "$scenario" in
                    menu-wide)
                        printf '%-23s%-23s%s\n' '1) Family With Spaces' '4) Hasklig' '6) Meslo' \
                            '2) Other\Family' '5) Iosevka' 'q) Quit'
                        printf '%s\n' '3) Hack'
                        ;;
                    menu-medium) printf '%-23s%s\n%s\n' '1) Family With Spaces' 'q) Quit' '2) Other\Family' ;;
                    *) printf '%s\n' '1) Family With Spaces' '2) Other\Family' 'q) Quit' ;;
                esac
                printf '%s\n' 'Goodbye!'
            ) "$case_dir/stdout"
            ;;
        menu-rejected-arithmetic)
            grep -Fxq 'Invalid option: 1+1. Enter a number from 1 to 2.' "$case_dir/stderr"
            grep -Fxq 'Invalid input format: 1-1+1. Expected format: X-Y.' "$case_dir/stderr"
            ;;
        menu-rejected-oversized)
            test "$(grep -Fxc "Invalid option: $oversized. Enter a number from 1 to 2." "$case_dir/stderr")" -eq 3
            ;;
    esac
done
printf 'fzf exit-status and numbered-menu tests passed\n'
