#!/usr/bin/env bash
set -euo pipefail
if [ -z "${BASH_VERSION:-}" ]; then
    echo "Error: This script must be run with bash, not sh." >&2
    exit 1
fi

PROG="${R2_SYNC_PROG:-r2-sync}"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# When running from a checkout (src/r2_sync_util/run.sh) this is the repo root.
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"

# --- Global options --------------------------------------------------------
# `--env-file <path>` (or `--env-file=<path>`, `-e <path>`) may appear anywhere
# on the command line; it is pulled out here so the per-command argument
# positions below stay unchanged.
CLI_ENV_FILE=""

parse_global_opts() {
    local args=() arg
    while [ $# -gt 0 ]; do
        arg="$1"
        case "$arg" in
            --env-file | -e)
                if [ $# -lt 2 ]; then
                    echo "Error: $arg requires a path argument." >&2
                    exit 1
                fi
                CLI_ENV_FILE="$2"
                shift 2
                ;;
            --env-file=*)
                CLI_ENV_FILE="${arg#--env-file=}"
                if [ -z "$CLI_ENV_FILE" ]; then
                    echo "Error: --env-file requires a path argument." >&2
                    exit 1
                fi
                shift
                ;;
            *)
                args+=("$arg")
                shift
                ;;
        esac
    done
    ARGS=(${args[@]+"${args[@]}"})
}

ARGS=()
parse_global_opts "$@"
set -- ${ARGS[@]+"${ARGS[@]}"}

MODE="${1:-help}"

# --- Configuration ---------------------------------------------------------
# Settings are read from the first file that defines them, in this order:
#   1. --env-file <path>           (command-line override)
#   2. $R2_SYNC_ENV_FILE           (environment override)
#   3. ./.env                      (project-local, as before)
#   4. ${XDG_CONFIG_HOME:-~/.config}/r2-sync/env   (per-user)
#   5. /etc/r2-sync/env            (system-wide, for shared installs)
# Variables already exported in the environment always win, so a one-off
# `R2_BUCKET=other r2-sync ls` works without editing any file.
#
#   R2_BUCKET             - name of the R2 bucket to operate on
#   R2_END_POINT_URL      - R2 S3 API endpoint, e.g. https://<account>.r2.cloudflarestorage.com
#   AWS_ACCESS_KEY_ID     - R2 access key id
#   AWS_SECRET_ACCESS_KEY - R2 secret access key
ENV_FILES_LOADED=()

load_env_file() {
    local file="$1" line key val
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"                        # tolerate CRLF files
        line="${line#"${line%%[![:space:]]*}"}"     # trim leading space
        case "$line" in '' | '#'*) continue ;; esac
        line="${line#export }"
        key="${line%%=*}"
        if [ "$key" = "$line" ]; then continue; fi  # no '=' on the line
        val="${line#*=}"
        key="${key%"${key##*[![:space:]]}"}"        # trim trailing space in key
        case "$key" in [A-Za-z_][A-Za-z0-9_]*) ;; *) continue ;; esac
        case "$val" in                              # strip one layer of quotes
            \"*\") val="${val#\"}"; val="${val%\"}" ;;
            \'*\') val="${val#\'}"; val="${val%\'}" ;;
            *) val="${val%"${val##*[![:space:]]}"}" ;;
        esac
        if [ -z "${!key+x}" ]; then export "$key=$val"; fi
    done < "$file"
    ENV_FILES_LOADED+=("$file")
}

load_config() {
    # An explicitly requested file must exist; the implicit locations may not.
    if [ -n "$CLI_ENV_FILE" ] && [ ! -f "$CLI_ENV_FILE" ]; then
        echo "Error: --env-file points at a missing file: $CLI_ENV_FILE" >&2
        exit 1
    fi
    if [ -n "${R2_SYNC_ENV_FILE:-}" ] && [ ! -f "$R2_SYNC_ENV_FILE" ]; then
        echo "Error: R2_SYNC_ENV_FILE points at a missing file: $R2_SYNC_ENV_FILE" >&2
        exit 1
    fi

    local candidates=()
    [ -n "$CLI_ENV_FILE" ] && candidates+=("$CLI_ENV_FILE")
    [ -n "${R2_SYNC_ENV_FILE:-}" ] && candidates+=("$R2_SYNC_ENV_FILE")
    candidates+=("$PWD/.env")
    candidates+=("${XDG_CONFIG_HOME:-$HOME/.config}/r2-sync/env")
    candidates+=("/etc/r2-sync/env")

    local f
    for f in "${candidates[@]}"; do
        if [ -f "$f" ]; then load_env_file "$f"; fi
    done
}

# --- aws resolution --------------------------------------------------------
# Installed via `uv tool install`, the entry point hands us R2_SYNC_AWS. From a
# checkout we fall back to `uv run` against the project, then to a plain `aws`.
AWS=()

resolve_aws() {
    if [ -n "${R2_SYNC_AWS:-}" ] && [ -x "$R2_SYNC_AWS" ]; then
        AWS=("$R2_SYNC_AWS")
    elif [ -f "$PROJECT_ROOT/pyproject.toml" ] && command -v uv >/dev/null 2>&1; then
        AWS=(uv run --project "$PROJECT_ROOT" aws)
    elif command -v aws >/dev/null 2>&1; then
        AWS=(aws)
    else
        echo "Error: could not find the aws CLI." >&2
        echo "Install this tool with 'uv tool install .', or run '$PROG setup' in a checkout." >&2
        exit 1
    fi
}

require_config() {
    local missing=()
    [ -z "${R2_BUCKET:-}" ] && missing+=("R2_BUCKET")
    [ -z "${R2_END_POINT_URL:-}" ] && missing+=("R2_END_POINT_URL")
    [ -z "${AWS_ACCESS_KEY_ID:-}" ] && missing+=("AWS_ACCESS_KEY_ID")
    [ -z "${AWS_SECRET_ACCESS_KEY:-}" ] && missing+=("AWS_SECRET_ACCESS_KEY")
    if [ ${#missing[@]} -gt 0 ]; then
        echo "Error: missing required settings: ${missing[*]}" >&2
        if [ ${#ENV_FILES_LOADED[@]} -gt 0 ]; then
            echo "Config files read: ${ENV_FILES_LOADED[*]}" >&2
        else
            echo "No config file was found. Run '$PROG config' to see where one can live." >&2
        fi
        exit 1
    fi
    resolve_aws
}

confirm() {
    local prompt="$1" reply
    if [ ! -t 0 ]; then
        echo "Error: refusing to run without confirmation on a non-interactive stdin." >&2
        exit 1
    fi
    read -r -p "$prompt" reply || reply=""
    [[ "$reply" =~ ^[Yy]$ ]]
}

# --- Stages ----------------------------------------------------------------
setup() {
    echo "--- Stage: Setup ---"
    if [ ! -f "$PROJECT_ROOT/pyproject.toml" ]; then
        echo "Nothing to do: '$PROG' is already installed as a tool."
        echo "'setup' only applies when running from a source checkout."
        return 0
    fi
    # Install uv if missing
    if ! command -v uv &> /dev/null; then
        curl -LsSf https://astral.sh/uv/install.sh | sh
    fi
    uv sync --project "$PROJECT_ROOT"
}

# Show where configuration was read from and what it resolved to.
show_config() {
    resolve_aws
    echo "aws command:      ${AWS[*]}"
    if [ ${#ENV_FILES_LOADED[@]} -gt 0 ]; then
        echo "config files:     ${ENV_FILES_LOADED[*]}"
    else
        echo "config files:     (none found)"
    fi
    echo "search order:     --env-file, \$R2_SYNC_ENV_FILE, ./.env, ${XDG_CONFIG_HOME:-$HOME/.config}/r2-sync/env, /etc/r2-sync/env"
    echo "R2_BUCKET:        ${R2_BUCKET:-(unset)}"
    echo "R2_END_POINT_URL: ${R2_END_POINT_URL:-(unset)}"
    if [ -n "${AWS_ACCESS_KEY_ID:-}" ]; then
        echo "AWS_ACCESS_KEY_ID: ${AWS_ACCESS_KEY_ID:0:4}… (set)"
    else
        echo "AWS_ACCESS_KEY_ID: (unset)"
    fi
    if [ -n "${AWS_SECRET_ACCESS_KEY:-}" ]; then
        echo "AWS_SECRET_ACCESS_KEY: (set)"
    else
        echo "AWS_SECRET_ACCESS_KEY: (unset)"
    fi
}

# List objects under an optional prefix.
list_objects() {
    require_config
    local path=""
    if [ -n "${1:-}" ]; then
        path="${1%/}/"
    fi
    "${AWS[@]}" s3 ls "s3://$R2_BUCKET/$path" \
        --endpoint-url "$R2_END_POINT_URL" \
        --region auto \
        --human-readable
}

# Print (but do not run) the recursive remove command for a prefix.
dry_rm() {
    require_config
    local target_path=""
    # Clean up slashes: remove trailing, then add one to ensure it's treated as a prefix
    if [ -n "${1:-}" ]; then
        target_path="${1%/}/"
    fi
    echo "[dry-run] would execute:"
    echo "${AWS[*]} s3 rm \"s3://$R2_BUCKET/$target_path\" --recursive --endpoint-url \"$R2_END_POINT_URL\" --region auto"
}

# Upload a local directory to the bucket.
sync_up() {
    require_config
    # 1. Handle arguments
    local local_path="${1%/}/"
    local target_path="${2%/}/"
    local delete_flag=""

    # 2. Check if the 3rd argument is exactly --delete
    if [[ "${3:-}" == "--delete" ]]; then
        delete_flag="--delete"
    fi

    # backups/ is append-only: some files there (e.g. david_raw's
    # *_preprocessed.wav) exist only in R2 and were deleted locally, so a
    # mirroring --delete would destroy the only copy.
    local norm="${target_path#./}"
    norm="${norm#"${norm%%[!/]*}"}"
    if [ -n "$delete_flag" ] && [[ "$norm" == backups/* || "$norm" == "/" || -z "$norm" ]]; then
        echo "Error: --delete is not allowed for '$target_path': it covers backups/, which is append-only" >&2
        echo "(it holds files whose local copies were removed). Rerun without --delete." >&2
        return 1
    fi

    local src="$local_path"
    local dest="s3://$R2_BUCKET/$target_path"

    # 3. Display the plan
    echo "--- PLAN: Syncing ⬆️  $src TO $dest ---"
    if [ -n "$delete_flag" ]; then
        echo "!!! WARNING: --delete is ACTIVE. This WILL remove files from $dest if they are missing locally. !!!"
    fi
    echo "Command: ${AWS[*]} s3 sync $src $dest $delete_flag --size-only"
    echo "----------------------------------------------------"

    # 4. First Confirmation
    if ! confirm "Proceed with sync? (y/N): "; then
        echo "Aborted."
        return 1
    fi

    # 5. Double Confirmation (Only if --delete is present)
    if [ -n "$delete_flag" ]; then
        echo -e "\n[SAFETY CHECK] You enabled --delete."
        if ! confirm "ARE YOU ABSOLUTELY SURE you want to delete files on the remote? (y/N): "; then
            echo "Deletion aborted. No changes made."
            return 1
        fi
    fi

    # 6. Execution
    "${AWS[@]}" s3 sync \
        "$src" \
        "$dest" \
        --endpoint-url "$R2_END_POINT_URL" \
        --region auto \
        --size-only \
        $delete_flag
}

# Download a bucket prefix to a local directory.
sync_down() {
    require_config
    # 1. Handle arguments
    local remote_path="${1%/}/"
    local local_path="${2%/}/"

    local src="s3://$R2_BUCKET/$remote_path"
    local dest="$local_path"

    # 3. Display the plan
    echo "--- PLAN: Syncing ⬇️  $src TO $dest ---"
    echo "Command: ${AWS[*]} s3 sync $src $dest --size-only"
    echo "----------------------------------------------------"

    # 4. First Confirmation
    if ! confirm "Proceed with sync? (y/N): "; then
        echo "Aborted."
        return 1
    fi

    # 6. Execution
    "${AWS[@]}" s3 sync \
        "$src" \
        "$dest" \
        --endpoint-url "$R2_END_POINT_URL" \
        --region auto \
        --size-only
}

usage() {
    cat <<EOF
$PROG — a small wrapper around \`aws s3\` for Cloudflare R2 buckets.

Usage: $PROG [--env-file <path>] <command> [args...]

Options:
  --env-file <path>, -e <path>
      Read settings from <path> before any of the default locations. May be
      placed anywhere on the command line; the file must exist.
      e.g. $PROG --env-file ~/.config/r2-sync/staging.env ls

Commands:
  ls [prefix]
      List objects in the bucket, optionally under a prefix.
      e.g. $PROG ls
           $PROG ls data/

  dry-rm [prefix]
      Print the recursive remove command for a prefix without running it.
      e.g. $PROG dry-rm data/old/

  sync-up <local_dir> <remote_prefix> [--delete]
      Upload a local directory to the bucket (size-only comparison).
      Pass --delete to also remove remote files missing locally (double-confirmed).
      --delete is refused for anything under backups/ (append-only) and the bucket root.
      e.g. $PROG sync-up /path/to/local/data/ data/
           $PROG sync-up /path/to/local/data/ data/ --delete

  sync-down <remote_prefix> <local_dir>
      Download a bucket prefix to a local directory (size-only comparison).
      e.g. $PROG sync-down data/subset/ /path/to/local/data/subset/

  config
      Show which config files were read and what the settings resolved to.

  setup
      Source checkouts only: install uv (if missing) and sync dependencies.

  help
      Show this message.

Configuration is read from the first of these that defines each variable
(variables already set in your environment always win):
  --env-file <path>
  \$R2_SYNC_ENV_FILE
  ./.env
  ${XDG_CONFIG_HOME:-\$HOME/.config}/r2-sync/env
  /etc/r2-sync/env

Settings:
  R2_BUCKET               name of the R2 bucket
  R2_END_POINT_URL        R2 S3 API endpoint URL
  AWS_ACCESS_KEY_ID       R2 access key id
  AWS_SECRET_ACCESS_KEY   R2 secret access key
EOF
}

# --- Execution Logic -------------------------------------------------------
load_config

case "$MODE" in
    "setup")
        setup
        ;;
    "config")
        show_config
        ;;
    "ls")
        list_objects "${2:-}"
        ;;
    "dry-rm")
        dry_rm "${2:-}"
        ;;
    "sync-up")
        if [ $# -lt 3 ]; then
            echo "Usage: $PROG sync-up <local_dir> <remote_prefix> [--delete]" >&2
            exit 1
        fi
        sync_up "$2" "$3" "${4:-}"
        ;;
    "sync-down")
        if [ $# -lt 3 ]; then
            echo "Usage: $PROG sync-down <remote_prefix> <local_dir>" >&2
            exit 1
        fi
        sync_down "$2" "$3"
        ;;
    "help" | "-h" | "--help")
        usage
        exit 0
        ;;
    *)
        echo "Unknown command: $MODE" >&2
        echo
        usage
        exit 1
        ;;
esac

echo "Done: $MODE"
