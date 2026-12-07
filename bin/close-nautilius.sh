#!/usr/bin/env bash
#
# close-nautilus-windows
#
# Close all Nautilus file-manager windows without touching GNOME Shell.
#
# Default behavior:
#   X11:
#       Request normal closure of each Nautilus window through the
#       window manager.
#
#   Wayland:
#       Gracefully quit Nautilus, since native Wayland windows cannot
#       be enumerated and closed using wmctrl.
#
# This script intentionally never uses kill, pkill, or killall.

set -Eeuo pipefail

program=${0##*/}

mode="auto"
timeout_seconds=5
dry_run=0
quiet=0


usage() {
    cat <<EOF
Usage: $program [OPTIONS]

Close all Nautilus file-manager windows in the current desktop session.

Options:
  --auto
      On X11, close each window individually.
      On Wayland, gracefully quit Nautilus.
      This is the default.

  --keep-process
      Close each Nautilus window individually.
      Requires an X11 session and wmctrl.

  --app-quit
      Gracefully quit the Nautilus application.
      Works on both X11 and Wayland.

  --timeout SECONDS
      Time to wait for closure before reporting failure.
      Default: $timeout_seconds

  --dry-run
      Show what would be done without closing anything.

  --quiet
      Suppress normal status messages.

  -h, --help
      Show this help.

Run this as your logged-in desktop user, not with sudo.
EOF
}


log() {
    if (( ! quiet )); then
        printf '%s\n' "$*"
    fi
}


warn() {
    printf '%s: warning: %s\n' "$program" "$*" >&2
}


die() {
    printf '%s: error: %s\n' "$program" "$*" >&2
    exit 1
}


have() {
    command -v "$1" >/dev/null 2>&1
}


while (( $# )); do
    case "$1" in
        --auto)
            mode="auto"
            ;;

        --keep-process)
            mode="keep-process"
            ;;

        --app-quit)
            mode="app-quit"
            ;;

        --timeout)
            (( $# >= 2 )) || die "--timeout requires an argument"
            timeout_seconds=$2
            shift
            ;;

        --dry-run)
            dry_run=1
            ;;

        --quiet)
            quiet=1
            ;;

        -h|--help)
            usage
            exit 0
            ;;

        --)
            shift
            (( $# == 0 )) ||
                die "unexpected positional arguments: $*"
            break
            ;;

        -*)
            die "unknown option: $1"
            ;;

        *)
            die "unexpected positional argument: $1"
            ;;
    esac

    shift
done


[[ "$timeout_seconds" =~ ^[0-9]+$ ]] ||
    die "timeout must be a non-negative integer"


if (( EUID == 0 )); then
    die "do not run this with sudo; run it as the desktop user"
fi


detect_session_type() {
    local session_type=${XDG_SESSION_TYPE:-}

    session_type=${session_type,,}

    if [[ "$session_type" == "x11" ||
          "$session_type" == "wayland" ]]; then
        printf '%s\n' "$session_type"
        return
    fi

    if [[ -n ${XDG_SESSION_ID:-} ]] && have loginctl; then
        session_type=$(
            loginctl show-session "$XDG_SESSION_ID" \
                --property=Type \
                --value 2>/dev/null ||
                true
        )

        session_type=${session_type,,}

        if [[ "$session_type" == "x11" ||
              "$session_type" == "wayland" ]]; then
            printf '%s\n' "$session_type"
            return
        fi
    fi

    # Test Wayland first. A GNOME Wayland session commonly also has
    # DISPLAY set because XWayland is available.
    if [[ -n ${WAYLAND_DISPLAY:-} ]]; then
        printf 'wayland\n'
    elif [[ -n ${DISPLAY:-} ]]; then
        printf 'x11\n'
    else
        printf 'unknown\n'
    fi
}


nautilus_is_running() {
    # Prefer checking whether the Nautilus application owns its
    # session-bus name.
    if have gdbus && [[ -n ${DBUS_SESSION_BUS_ADDRESS:-} ]]; then
        local answer

        answer=$(
            gdbus call \
                --session \
                --dest org.freedesktop.DBus \
                --object-path /org/freedesktop/DBus \
                --method org.freedesktop.DBus.NameHasOwner \
                org.gnome.Nautilus \
                2>/dev/null ||
                true
        )

        if [[ "$answer" == *true* ]]; then
            return 0
        fi
    fi

    # Fall back to checking this user's processes.
    if have pgrep; then
        pgrep \
            --uid "$UID" \
            --exact nautilus \
            >/dev/null 2>&1
    else
        return 1
    fi
}


query_x11_nautilus_window_ids() {
    local listing

    if ! listing=$(wmctrl -lx 2>/dev/null); then
        return 1
    fi

    # With `wmctrl -x`, field 3 is WM_CLASS. Match that field rather
    # than the title so a non-Nautilus window containing "Nautilus"
    # in its title is not closed.
    awk '
        tolower($3) ~ /nautilus/ {
            print $1
        }
    ' <<<"$listing"
}


load_x11_nautilus_window_ids() {
    local -n output_array=$1
    local result

    output_array=()

    if ! result=$(query_x11_nautilus_window_ids); then
        return 1
    fi

    if [[ -n "$result" ]]; then
        mapfile -t output_array <<<"$result"
    fi
}


close_x11_windows() {
    [[ -n ${DISPLAY:-} ]] ||
        die "DISPLAY is unset; cannot access the X11 session"

    have wmctrl ||
        die "wmctrl is required for individual X11 window closure"

    local -a ids=()
    local -a remaining=()
    local id
    local failures=0
    local poll
    local polls=$((timeout_seconds * 10))

    if ! load_x11_nautilus_window_ids ids; then
        die "wmctrl could not query the X11 window manager"
    fi

    if (( ${#ids[@]} == 0 )); then
        log "No Nautilus X11 windows are open."
        return 0
    fi

    if (( dry_run )); then
        printf 'Would request normal closure of %d Nautilus window(s):\n' \
            "${#ids[@]}"
        printf '  %s\n' "${ids[@]}"
        return 0
    fi

    for id in "${ids[@]}"; do
        if ! wmctrl -i -c "$id"; then
            warn "could not request closure of X11 window $id"
            failures=$((failures + 1))
        fi
    done

    for ((poll = 0; poll < polls; poll++)); do
        if ! load_x11_nautilus_window_ids remaining; then
            die "lost access to the X11 window manager"
        fi

        if (( ${#remaining[@]} == 0 )); then
            break
        fi

        sleep 0.1
    done

    if ! load_x11_nautilus_window_ids remaining; then
        die "could not verify X11 window closure"
    fi

    if (( ${#remaining[@]} != 0 )); then
        warn "${#remaining[@]} Nautilus window(s) remained open after ${timeout_seconds}s"
        return 1
    fi

    if (( failures != 0 )); then
        warn "$failures close request(s) initially failed, but no Nautilus windows remain"
    fi

    log "Closed ${#ids[@]} Nautilus window(s) normally."
}


quit_nautilus() {
    have nautilus ||
        die "the 'nautilus' command was not found"

    if ! nautilus_is_running; then
        log "Nautilus is not running."
        return 0
    fi

    if (( dry_run )); then
        log "Would run: nautilus --quit"
        return 0
    fi

    if ! nautilus --quit; then
        die "Nautilus rejected the graceful quit request"
    fi

    local poll
    local polls=$((timeout_seconds * 10))

    for ((poll = 0; poll < polls; poll++)); do
        if ! nautilus_is_running; then
            log "Nautilus closed gracefully."
            return 0
        fi

        sleep 0.1
    done

    if nautilus_is_running; then
        warn "Nautilus still appears to be running after ${timeout_seconds}s"
        warn "no termination signal was sent"
        return 1
    fi

    log "Nautilus closed gracefully."
}


session_type=$(detect_session_type)
log "Session type: $session_type"


case "$mode" in
    auto)
        case "$session_type" in
            x11)
                if have wmctrl; then
                    close_x11_windows
                else
                    warn "wmctrl is not installed"
                    warn "falling back to Nautilus's graceful quit command"
                    quit_nautilus
                fi
                ;;

            wayland)
                quit_nautilus
                ;;

            unknown)
                warn "could not determine whether this is X11 or Wayland"
                warn "using Nautilus's graceful quit command"
                quit_nautilus
                ;;
        esac
        ;;

    keep-process)
        [[ "$session_type" == "x11" ]] ||
            die "--keep-process requires an X11 session"

        have wmctrl ||
            die "--keep-process requires wmctrl; install it with: sudo apt install wmctrl"

        close_x11_windows
        ;;

    app-quit)
        quit_nautilus
        ;;
esac
