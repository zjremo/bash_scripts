#!/usr/bin/env bash

set -Eeuo pipefail

info() {
    printf "[info] %s\n" "$*"
}

error() {
    printf "[error] %s\n" "$*">&2
}

usage() {
    cat <<'EOF'
Usage:
    get_api_key.sh [OPTIONS] <directory>

Options:
    -h, --help       Display this help message
    -u, --user       go to the user home to search api key
    -o               output file path

Examples:
    ./get_api_key -u jrz /home/jrz/dir1
    ./get_api_key -u jrz /home/jrz/dir1 -o /home/jrz/output.txt
    ./get_api_key -h
EOF
}

# ========= global variables =========
search_user=""
workspace=""
output_file_path="/home/jrz/data/record.txt"
temp_output_file_path=""

# Known API key formats
KEY_PATTERN='(sk-[[:alnum:]_-]{16,}|sk-ant-[[:alnum:]_-]{16,}|AIza[[:alnum:]_-]{30,}|sk-or-v1-[[:alnum:]_-]{16,}|gsk_[[:alnum:]_-]{16,}|ghp_[[:alnum:]]{30,}|github_pat_[[:alnum:]_]{30,}|hf_[[:alnum:]_-]{16,})'

# Generic sensitive variable assignments
API_KEY_PATTERN='((^|[^[:alnum:]_])([[:alnum:]_.-]+[_-])?(api[_-]?key|secret[_-]?key|access[_-]?key|auth[_-]?key|client[_-]?key|key|token|secret|password|credential|api[_-]?token|access[_-]?token|refresh[_-]?token|auth[_-]?token|client[_-]?secret)[[:alnum:]_.-]*["[:space:]]*[:=][[:space:]]*["\047]?[^[:space:],;]{8,})'

# HTTP Authorization
AUTH_PATTERN='([Aa]uthorization[[:space:]]*:[[:space:]]*["\047]?[Bb]earer[[:space:]]+[^[:space:],;"]{8,}|[Bb]earer[[:space:]]+[[:alnum:]_.~+/-]{8,})'

declare -a exclude_dirs=(
    # Version control
    ".git"
    ".svn"
    ".hg"

    # IDE
    ".vscode"
    ".idea"
    ".zed"

    # ssh
    ".vscode-server"
    ".cursor-server"
    ".zed-server"

    # Dependencies
    "node_modules"
    "vendor"
    ".venv"
    "venv"
    "__pypackages__"

    # Build artifacts
    "target"
    "build"
    "dist"
    "out"
    "bin"
    "obj"

    # Cache
    "__pycache__"
    ".pytest_cache"
    ".mypy_cache"
    ".ruff_cache"
    ".gradle"
    ".next"
    ".nuxt"
    ".turbo"
    ".cache"

    # Coverage and test artifacts
    "coverage"
    "htmlcov"

    # Temporary
    "tmp"
    "temp"

    # models
    "llm_models"

    ".local/share"
    # anaconda3
    "anaconda3"

    # npm and nvm
    ".npm"
    ".nvm"
)

declare -a exclude_file_suffix=(
    "csv"
    "pdf"
    "doc"
    "docx"
    "tar.gz"
    "zip"
    # 模型文件
    "Safetensors"
)

parse_arguments() {
    while (($# > 0)); do
        case "$1" in
            -h|--help)
                usage
                exit 0
                ;;
            -u|--user)
                if (($# < 2)) || [[ -z "$2" || "$2" == -* ]]; then
                    error "Option $1 requires a user variable"
                    return 1
                fi
                search_user="$2"
                shift 2
                ;;
            --user=*)
                # 不能二次赋值
                if [[ -n "$search_user" ]]; then
                    error "user specified multiple times"
                    return 1
                fi
                search_user=${1#*=}
                shift
                ;;
            -o)
                if (($# < 2)) || [[ -z "$2" || "$2" == -* ]]; then
                    error "Option $1 requires a output file path"
                    return 1
                fi
                temp_output_file_path="$2"
                shift 2
                ;;
            *)
                if [[ -n "$workspace" ]]; then
                    error "Multiple workspace provided"
                    return 1
                fi
                workspace="$1"
                shift
                ;;
        esac 
    done

    if [[ -z "$search_user" ]]; then
        error 'user must not be empty'
        return 1
    fi

    if [[ -z "$workspace" ]]; then
        error "workspace must not be empty"
        return 1
    fi
    return 0
}

verify_user() {
    local check_user="$1"
    while IFS= read -r user || [[ -n "$user" ]]; do
        [[ -z $user ]] && continue
        if [[ "$user" ==  "$check_user" ]]; then
            info "user is legal"
            return 0
        fi
    done< <(cut -d: -f1 "/etc/passwd")
    error "user is not legal"
    return 1
}

verify_directory() {
    local dir_path="$1"
    if [[ ! -e "$dir_path" ]]; then
        error "$dir_path not exist"
        return 1
    fi

    if [[ ! -d "$dir_path" || -L "$dir_path" ]]; then
        error "$dir_path is not a directory"
        return 1
    fi

    if ! REPLY=$(realpath -e "$dir_path"); then
        error "$dir_path can't be resolved correctly"
        return 1
    fi
    info "verify $dir_path correctly"
    return 0
}

verify_workspace_own() {
    # 参数绑定
    local check_user="$1"
    local dir_path="$2"

    # 使用ls -hld来校验 只查看本目录相关信息
    if ! own_user=$(ls -hld "$dir_path" | awk '{print $3}'); then
        error "check workspace own failed"
        return 1
    fi

    if [[ "$own_user" == "$check_user" ]]; then
        info "check workspace own successfully, $check_user owns $dir_path"
        return 0
    fi
    error "$check_user doesn't own $dir_path"
    return 1
}

verify_temp_output_path() {
    local check_path="$1"
    if [[ -z "$check_path" ]]; then # 此时使用默认目录 
        local parent=$(dirname "$output_file_path")
        if ! mkdir -p "$parent"; then
            error "$parent not exists"
            return 1
        fi
        return 0
    fi

    local parent=$(dirname "$check_path")

    if [[ ! -e "$parent" ]]; then
        error "$parent not exists"
        return 1
    fi

    if [[ ! -d "$parent" || -L "$parent" ]]; then
        error "$parent is not a directory"
        return 1
    fi

    output_file_path=$(realpath -m "$check_path")
    return 0
}

search_single_file() {
    local single_file="$1"
    local output_path="$2"
    local result=""

    info "search $single_file begin..."
    if result=$(grep -Ein "$KEY_PATTERN|$API_KEY_PATTERN|$AUTH_PATTERN" "$single_file"); then
        { 
            printf "========%s========\n" "$single_file"
            printf "%s\n" "$result"
            printf "==================\n\n\n"
        } >> "$output_path"
        info "search $single_file over successfully"
    else
        status=$?

        if ((status == 1)); then
            info "no matched content in $single_file"
            return 0
        fi

        error "search $single_file failed"
        return "$status"
    fi
}

verify_traverse_directory() {
    local dir_path="$1"
    if [[ ! -e "$dir_path" ]]; then
        return 1
    fi

    if [[ ! -d "$dir_path" || -L "$dir_path" ]]; then
        return 1
    fi

    if ! REPLY=$(realpath -e "$dir_path"); then
        return 1
    fi

    # check exclude dir
	for exclude_dir in "${exclude_dirs[@]}"; do
		if [[ "$exclude_dir" == "${dir_path##*/}" ]]; then
			return 1
		fi
	done

	# 排除go语言下载的包
	if [[ "$dir_path" == */pkg/mod || "$dir_path" == */pkg/sumdb ]]; then
        return 1
    fi

    info "verify $dir_path correctly"
    return 0

}

verify_exclude_file() {
    local file="$1"
    # 取小写方便后面比较
    file="${file,,}"
    for exclude_file in "${exclude_file_suffix[@]}"; do
        exclude_file="${exclude_file,,}"
        if [[ "$file" == *."$exclude_file" ]]; then
            return 1
        fi
    done
    return 0
}

traverse_workspace() {
    local dir_path="$1"
    local opt_file_path="$2"

    shopt -s nullglob dotglob

    for f in "$dir_path"/*; do
        if verify_traverse_directory "$f"; then # 满足要求的目录就继续深搜
            traverse_workspace "$REPLY" "$opt_file_path"
            continue
        fi

        if [[ -f "$f" ]] && verify_exclude_file "$f"; then
            search_single_file "$f" "$opt_file_path"
        fi
    done
}

main() {
    parse_arguments "$@"

    verify_user "$search_user"

    verify_directory "$workspace"
    workspace="$REPLY"

    verify_workspace_own "$search_user" "$workspace"

    verify_temp_output_path "$temp_output_file_path"
    info "output_file_path: $output_file_path"

    traverse_workspace "$workspace" "$output_file_path"
}

main "$@"
