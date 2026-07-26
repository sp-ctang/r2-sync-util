#!/bin/bash
set -e
if [ -z "$BASH_VERSION" ]; then
    echo "Error: This script must be run with bash, not sh." >&2
    exit 1
fi

# --- Configuration ---
MODE=${1:-"help"} # Default to 'help' if no argument is provided

# Load .env variables
if [ -f .env ]; then
    export $(grep -v '^#' .env | xargs)
else
    echo "Warning: .env file not found!"
fi

# Required settings (typically provided via .env):
#   R2_BUCKET          - name of the R2 bucket to operate on
#   R2_END_POINT_URL   - R2 S3 API endpoint, e.g. https://<account>.r2.cloudflarestorage.com
#   AWS_ACCESS_KEY_ID  - R2 access key id
#   AWS_SECRET_ACCESS_KEY - R2 secret access key
require_bucket() {
    if [ -z "$R2_BUCKET" ]; then
        echo "Error: R2_BUCKET is not set. Add it to your .env file." >&2
        exit 1
    fi
}

# --- Stages ---
setup() {
    echo "--- Stage: Setup ---"
    # Install uv if missing
    if ! command -v uv &> /dev/null; then
        curl -LsSf https://astral.sh/uv/install.sh | sh
    fi
    uv sync
}

# List objects under an optional prefix.
list_objects() {
    require_bucket
    local path=""
    if [ -n "$1" ]; then
        path="${1%/}/"
    fi
    uv run aws s3 ls "s3://$R2_BUCKET/$path" \
        --endpoint-url "$R2_END_POINT_URL" \
        --region auto \
        --human-readable
}

# Print (but do not run) the recursive remove command for a prefix.
dry_rm() {
    require_bucket
    local target_path=""
    # Clean up slashes: remove trailing, then add one to ensure it's treated as a prefix
    if [ -n "$1" ]; then
        target_path="${1%/}/"
    fi
    echo "[dry-run] would execute:"
    echo "uv run aws s3 rm \"s3://$R2_BUCKET/$target_path\" --recursive --endpoint-url \"$R2_END_POINT_URL\" --region auto"
}

# Upload a local directory to the bucket.
sync_up() {
    require_bucket
    # 1. Handle arguments
    local local_path="${1%/}/"
    local target_path="${2%/}/"
    local delete_flag=""

    # 2. Check if the 3rd argument is exactly --delete
    if [[ "$3" == "--delete" ]]; then
        delete_flag="--delete"
    fi

    local src="$local_path"
    local dest="s3://$R2_BUCKET/$target_path"

    # 3. Display the plan
    echo "--- PLAN: Syncing ⬆️  $src TO $dest ---"
    if [ -n "$delete_flag" ]; then
        echo "!!! WARNING: --delete is ACTIVE. This WILL remove files from $dest if they are missing locally. !!!"
    fi
    echo "Command: uv run aws s3 sync $src $dest $delete_flag --size-only"
    echo "----------------------------------------------------"

    # 4. First Confirmation
    read -p "Proceed with sync? (y/N): " confirm1
    if [[ ! "$confirm1" =~ ^[Yy]$ ]]; then
        echo "Aborted."
        return 1
    fi

    # 5. Double Confirmation (Only if --delete is present)
    if [ -n "$delete_flag" ]; then
        echo -e "\n[SAFETY CHECK] You enabled --delete."
        read -p "ARE YOU ABSOLUTELY SURE you want to delete files on the remote? (y/N): " confirm2
        if [[ ! "$confirm2" =~ ^[Yy]$ ]]; then
            echo "Deletion aborted. No changes made."
            return 1
        fi
    fi

    # 6. Execution
    uv run aws s3 sync \
        "$src" \
        "$dest" \
        --endpoint-url "$R2_END_POINT_URL" \
        --region auto \
        --size-only \
        $delete_flag
}

# Download a bucket prefix to a local directory.
sync_down() {
    require_bucket
    # 1. Handle arguments
    local remote_path="${1%/}/"
    local local_path="${2%/}/"

    local src="s3://$R2_BUCKET/$remote_path"
    local dest="$local_path"

    # 3. Display the plan
    echo "--- PLAN: Syncing ⬇️  $src TO $dest ---"
    echo "Command: uv run aws s3 sync $src $dest --size-only"
    echo "----------------------------------------------------"

    # 4. First Confirmation
    read -p "Proceed with sync? (y/N): " confirm1
    if [[ ! "$confirm1" =~ ^[Yy]$ ]]; then
        echo "Aborted."
        return 1
    fi

    # 6. Execution
    uv run aws s3 sync \
        "$src" \
        "$dest" \
        --endpoint-url "$R2_END_POINT_URL" \
        --region auto \
        --size-only
}

usage() {
    cat <<'EOF'
cloud-sync — a small wrapper around `aws s3` for Cloudflare R2 buckets.

Usage: bash run.sh <command> [args...]

Commands:
  setup
      Install uv (if missing) and sync project dependencies.

  ls [prefix]
      List objects in the bucket, optionally under a prefix.
      e.g. bash run.sh ls
           bash run.sh ls data/

  dry-rm [prefix]
      Print the recursive remove command for a prefix without running it.
      e.g. bash run.sh dry-rm data/old/

  sync-up <local_dir> <remote_prefix> [--delete]
      Upload a local directory to the bucket (size-only comparison).
      Pass --delete to also remove remote files missing locally (double-confirmed).
      e.g. bash run.sh sync-up /path/to/local/data/ data/
           bash run.sh sync-up /path/to/local/data/ data/ --delete

  sync-down <remote_prefix> <local_dir>
      Download a bucket prefix to a local directory (size-only comparison).
      e.g. bash run.sh sync-down data/subset/ /path/to/local/data/subset/

  help
      Show this message.

Configuration (via .env in the current directory):
  R2_BUCKET               name of the R2 bucket
  R2_END_POINT_URL        R2 S3 API endpoint URL
  AWS_ACCESS_KEY_ID       R2 access key id
  AWS_SECRET_ACCESS_KEY   R2 secret access key
EOF
}

# --- Execution Logic ---
case $MODE in
    "setup")
        setup
        ;;
    "ls")
        list_objects "$2"
        ;;
    "dry-rm")
        dry_rm "$2"
        ;;
    "sync-up")
        sync_up "$2" "$3" "$4"
        ;;
    "sync-down")
        sync_down "$2" "$3"
        ;;
    "help"|"-h"|"--help")
        usage
        ;;
    *)
        echo "Unknown command: $MODE" >&2
        echo
        usage
        exit 1
        ;;
esac

echo "Done: $MODE"
