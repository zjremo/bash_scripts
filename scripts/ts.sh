#!/usr/bin/env bash

set -Eeuo pipefail

info() {
    printf "[info]:%s\n" "$*"
}

error() {
    printf "[error]:%s\n" "$*">&2
}

#===========global variables===========
VERSION="1.0.0"
DEFAULT_projects_DIR="${HOME}/codes"
projects_root=""
declare -i already_has_session=0
#======================================

usage() {
    cat <<EOF
 - Tmux projects Session Manager

Usage:
    ts [OPTIONS] [PATH]

Options:
    -h, --help      Show this help message
    -v, --version   Show version

Examples:
    ts
    ts ~/Code
    ts ~/Workspace

Default directory:
    ${DEFAULT_projects_DIR}
EOF
}

parse_arguments() {
    case $# in
        0)
            projects_root="$DEFAULT_projects_DIR"
            ;;
        1)
            case "$1" in
                -h|--help)
                    usage
                    exit 0
                    ;;
                -v|--version)
                    info "ts version:$VERSION"
                    exit 0
                    ;;
                *)
                    projects_root="$1"
                    ;;
            esac
            ;;
        *)
            error "Too many arguments"
            usage>&2
            return 1
            ;;
    esac

    if [[ -z "$projects_root" ]]; then
        error "projects_root path is empty"
        return 1
    fi
    return 0
}

validate_projects_root_path() {
    local path="$1"

    # 1. must exists
    if [[ ! -e "$path" ]]; then
        error "$path not exists"
        return 1
    fi

    # 2. must be dir and not link
    if [[ ! -d "$path" || -L "$path" ]]; then
        error "$path is not a directory"
        return 1
    fi

    # 3. realpath can resolve
    if ! REPLY=$(realpath -e "$path"); then
        error "$path can't be resolved"
        return 1
    fi
    return 0
}

check_inputId() {
    local workspace_id="$1"
    local maxIdExclude="$2"
    if [[ "$workspace_id" =~ ^[0-9]+$ ]]; then
        if (( workspace_id >= 0 && workspace_id < maxIdExclude )); then
            info "input workspace_id: $workspace_id, valid"
            return 0
        fi
        error "input workspace_id not in correct scope"
    else
        error "input workspace_id is not number"
    fi
    return 1
}

display_all_projects_and_select() {
    info "show all projects in $projects_root"
    local -a projects_list=()
    local -i cnt=0
    for project in "$projects_root"/*; do
        [[ -d "$project" && ! -L "$project" ]] || continue
        printf "[$cnt]:$project\n"
        cnt=$((cnt+1))
        projects_list+=("$project")
    done

    if ((cnt==0)); then
        error "Your projects_root is an empty directory!"
        return 1
    fi

    info "please choose your workspace: begin from 0 to $cnt(exclude)"
    local workspace=""
    while true; do
        if ! IFS= read -r -p 'You choose:' workspace_id; then
            error 'Interrupt read!'
            return 1
        fi

        if check_inputId "$workspace_id" "$cnt"; then
            workspace="${projects_list[workspace_id]}"
            break
        fi
        info "Please retry input correct workspace_id"
    done

    info "Your workspace: $workspace"
    REPLY="$workspace"
    return 0
}

check_tmux() {
    if ! command -v tmux &>/dev/null; then
        error "tmux is not installed"
        return 1
    fi
    return 0
}

create_tmux_session() {
    local project="$1"
    local session_name="${project##*/}"

    # Check whether session exists
    if tmux has-session -t "$session_name"; then
        info "$session_name has been existed, reuse it"
        REPLY="$session_name"
        already_has_session=1
        return 0
    fi

    info "creating tmux session: $session_name ..."
    # create session with editor window
    tmux new-session \
        -d \
        -s "$session_name" \
        -n "editor" \
        -c "$project"

    # create shell window
    tmux new-window \
        -t "$session_name" \
        -n "shell" \
        -c "$project"
    info "$session_name has been created successfully!"

    REPLY="$session_name"
    return 0
}

attach_tmux_session() {
    local session_name="$1"
    info "connecting to session: $session_name"

    if [[ -n "${TMUX:-}" ]]; then # 当前在tmux session里面
        tmux switch-client -t "$session_name"
    else
        tmux attach-session -t "$session_name"
    fi
}

main() {
    parse_arguments "$@"
    validate_projects_root_path "$projects_root"

    projects_root="$REPLY"
    info "get absolute projectss root path: $projects_root"

    display_all_projects_and_select
    local selected_project="$REPLY"
    # tmux must exists
    check_tmux
    
    # create tmux session
    create_tmux_session "$selected_project"
    local session_name="$REPLY"

    # attach the tmux session
    attach_tmux_session "$session_name"
}

main "$@"
