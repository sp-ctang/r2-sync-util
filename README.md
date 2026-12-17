# r2-sync-util

A small command-line wrapper around `aws s3` for [Cloudflare R2](https://developers.cloudflare.com/r2/) buckets. It adds convenience commands for listing, uploading, and downloading objects — with confirmation prompts before anything destructive.

Use it either as an installed command (`r2-sync`, works from any directory) or straight from a checkout (`bash run.sh <command>`). Both run the same script.

## Requirements

`bash`, [`uv`](https://docs.astral.sh/uv/), and Python 3.12+ (uv fetches one if the system has none). The AWS CLI ships as a dependency of this package — no `aws` on your `PATH` is used or modified.

## Install

**For one user:**

```bash
uv tool install git+https://github.com/<you>/r2-sync-util
```

Use `uv tool install .` from a local checkout instead. This puts `r2-sync` in `~/.local/bin`; run `uv tool update-shell` if that is not on your `PATH` yet. Later, `uv tool upgrade r2-sync-util` or `uv tool uninstall r2-sync-util`.

**For all users:** install into a shared location and put the launcher in `/usr/local/bin`. `uv` usually lives in your own `~/.local/bin`, which `sudo` does not search, so call it by absolute path:

```bash
sudo env UV_TOOL_DIR=/opt/uv/tools UV_TOOL_BIN_DIR=/usr/local/bin "$(command -v uv)" tool install .
```

The environment lands in `/opt/uv/tools/r2-sync-util`, writable only by root. Repeat with `--force` to upgrade, or swap `install .` for `uninstall r2-sync-util` to remove. If `uv` itself is not installed system-wide:

```bash
curl -LsSf https://astral.sh/uv/install.sh | sudo env UV_INSTALL_DIR=/usr/local/bin sh
```

Verify with `r2-sync config`, which prints the resolved settings and the exact `aws` binary in use. It never prints secrets.

## Configuration

Four settings are required:

| Variable | Description |
| --- | --- |
| `R2_BUCKET` | Name of the R2 bucket to operate on |
| `R2_END_POINT_URL` | R2 S3 API endpoint, e.g. `https://<account-id>.r2.cloudflarestorage.com` |
| `AWS_ACCESS_KEY_ID` | R2 access key id (from an R2 API token) |
| `AWS_SECRET_ACCESS_KEY` | R2 secret access key |

Each is read from the first source that defines it:

1. variables already exported in your environment
2. `--env-file <path>` on the command line
3. `$R2_SYNC_ENV_FILE`, if set
4. `./.env` in the current directory
5. `${XDG_CONFIG_HOME:-~/.config}/r2-sync/env` — per-user
6. `/etc/r2-sync/env` — system-wide

Because the lookup is per-variable, the layers compose: a system-wide file can supply the endpoint for everyone while each user keeps their own credentials in `~/.config/r2-sync/env`, and a one-off override needs no file edit at all:

```bash
R2_BUCKET=other-bucket r2-sync ls
```

Config files use plain `KEY=value` lines; `#` comments, a leading `export `, and quoted values are all accepted.

```bash
mkdir -p ~/.config/r2-sync
cat > ~/.config/r2-sync/env <<'EOF'
R2_BUCKET=my-bucket
R2_END_POINT_URL=https://<account-id>.r2.cloudflarestorage.com
AWS_ACCESS_KEY_ID=...
AWS_SECRET_ACCESS_KEY=...
EOF
chmod 600 ~/.config/r2-sync/env
```

Only put credentials in `/etc/r2-sync/env` if every user of the machine is meant to have them — that file must be readable by anyone who runs the tool.

### Choosing a config file per run

`--env-file <path>` (short: `-e`) reads settings from a specific file ahead of all the default locations. It can go anywhere on the command line, and the file must exist:

```bash
r2-sync --env-file ~/.config/r2-sync/staging.env ls
```

Keeping one file per account makes switching between them a single flag. `--env-file=<path>` and the `R2_SYNC_ENV_FILE` environment variable do the same thing; the flag wins if both are given.

## Usage

```bash
r2-sync [--env-file <path>] <command> [args...]
```

`r2-sync help` prints the full command reference. From a checkout, use `bash run.sh` in place of `r2-sync` everywhere below.

### `ls [prefix]` — list objects

```bash
r2-sync ls
r2-sync ls data/
```

### `sync-up <local_dir> <remote_prefix> [--delete]` — local → remote

Uploads a local directory to the bucket, comparing by size only (`--size-only`) so unchanged files are skipped. Prompts for confirmation before running.

```bash
r2-sync sync-up /path/to/local/data/ data/
```

Adding `--delete` also removes remote files that no longer exist locally (a true mirror). This requires a second explicit confirmation:

```bash
r2-sync sync-up /path/to/local/data/ data/ --delete
```

### `sync-down <remote_prefix> <local_dir>` — remote → local

Downloads a bucket prefix to a local directory. Size-only comparison, with a confirmation prompt.

```bash
r2-sync sync-down data/subset/ /path/to/local/data/subset/
```

### `dry-rm [prefix]` — preview a delete

Prints the recursive remove command for a prefix **without executing it**, so you can review it before running it yourself.

```bash
r2-sync dry-rm data/old/
```

### `config` — show resolved settings

Prints the config files that were read, the search order, the resolved bucket and endpoint, and the `aws` binary in use. Secrets show only as "set".

### `setup` — source checkouts only

Installs `uv` if missing, then runs `uv sync` for the checkout. Not needed when installed with `uv tool install`.

## Running from a checkout

```bash
git clone https://github.com/<you>/r2-sync-util
cd r2-sync-util
bash run.sh setup
# create .env in the repo root — see Configuration
bash run.sh ls
```

`run.sh` at the repo root is a thin shim over `src/r2_sync_util/run.sh`, the same script that ships inside the installed package, so a checkout and an install behave identically. The only difference: a checkout invokes the AWS CLI via `uv run --project <repo>`, while an install uses the `aws` from the tool's own environment.

```
pyproject.toml              packaging + the `r2-sync` entry point
run.sh                      shim so `bash run.sh ...` works from a checkout
src/r2_sync_util/cli.py     entry point: finds the bundled script and execs bash
src/r2_sync_util/run.sh     the implementation
```

## Notes

- Remote paths are relative to the bucket root; use `r2-sync ls` to discover the top-level prefixes in your bucket.
- All operations use `--region auto`, the correct value for Cloudflare R2.
- Nothing deletes by default. Only `sync-up --delete` can remove remote files, and only after two confirmations.
- **`backups/` is append-only.** `sync-up --delete` refuses any target under `backups/` (and the bucket root), because some files there exist only in R2: david_raw's `*_preprocessed.wav` tracks were removed from the NFS on 2026-12-17 after being backed up. Never point `rclone sync` or `aws s3 sync --delete` at it either; use `rclone copy` / `sync-up` without `--delete`.
- Confirmation prompts refuse to proceed when stdin is not a terminal, so destructive paths cannot run unattended by accident.
- **Architecture:** one `uv.lock` covers both `x86_64` and `aarch64`. This package is pure Python and its dependencies ship wheels for both, and `uv lock` resolves universally — so do not generate per-architecture lockfiles or add `platform_machine` markers.
