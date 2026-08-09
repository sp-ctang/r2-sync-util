# r2-sync-util

A small command-line utility for interacting with [Cloudflare R2](https://developers.cloudflare.com/r2/) buckets through the S3-compatible API. It wraps the AWS CLI (`aws s3`) with a few convenience commands for listing, uploading, downloading, and removing objects — with safety confirmations before anything destructive.

It can be used two ways:

- **installed as a command** (`r2-sync`) that works from any directory, for one user or for everyone on the machine;
- **straight from a checkout** with `bash run.sh <command>`, exactly as before.

## Requirements

- `bash`
- [`uv`](https://docs.astral.sh/uv/)
- Python 3.12+ (uv will fetch one if the system has none)

The AWS CLI is a dependency of this package — you do not need to install it separately, and no `aws` on your `PATH` is used or modified.

## Platform support (x86_64 and aarch64)

`pyproject.toml` does **not** need to differ per architecture, and neither does `uv.lock`. This package is pure Python (`py3-none-any`), and its dependency tree is either pure Python or ships prebuilt wheels for both `manylinux`/`musllinux` `x86_64` and `aarch64` (plus macOS arm64). `uv lock` resolves *universally* by default, so the single committed `uv.lock` already contains the wheels for every supported platform and `uv sync` / `uv tool install` picks the right ones at install time.

Practical consequences:

- Commit one `uv.lock`; do not generate per-architecture lockfiles.
- Do not add `platform_machine` markers to `dependencies` — there is nothing arch-specific to gate.
- If you ever add a dependency that only ships an sdist, that machine will need a compiler; that is a property of the dependency, not of this project's configuration.

## Install as a command

### For a single user

```bash
uv tool install git+https://github.com/<you>/r2-sync-util
```

Or from a local checkout:

```bash
uv tool install .
```

This creates an isolated environment and puts `r2-sync` in `~/.local/bin`. If that directory is not on your `PATH` yet:

```bash
uv tool update-shell
```

Upgrade or remove later with `uv tool upgrade r2-sync-util` / `uv tool uninstall r2-sync-util`.

### For all users on the machine

Install into a shared location and drop the launcher in `/usr/local/bin`. `uv` is usually in your own `~/.local/bin`, which `sudo` does not search, so call it by absolute path:

```bash
sudo env UV_TOOL_DIR=/opt/uv/tools UV_TOOL_BIN_DIR=/usr/local/bin "$(command -v uv)" tool install .
```

Every user on the box then gets `r2-sync` on their `PATH`. The environment lives in `/opt/uv/tools/r2-sync-util` and is writable only by root, so unprivileged users cannot tamper with it. To upgrade or remove, repeat the same command with `--force`, or:

```bash
sudo env UV_TOOL_DIR=/opt/uv/tools UV_TOOL_BIN_DIR=/usr/local/bin "$(command -v uv)" tool uninstall r2-sync-util
```

If `uv` itself is not installed system-wide, install it once for everyone first:

```bash
curl -LsSf https://astral.sh/uv/install.sh | sudo env UV_INSTALL_DIR=/usr/local/bin sh
```

### Verify

```bash
r2-sync config
```

This prints which config files were found, the resolved bucket and endpoint, and the exact `aws` binary that will be used. It never prints secrets.

## Configuration

The tool reads four settings:

| Variable | Description |
| --- | --- |
| `R2_BUCKET` | Name of the R2 bucket to operate on |
| `R2_END_POINT_URL` | R2 S3 API endpoint, e.g. `https://<account-id>.r2.cloudflarestorage.com` |
| `AWS_ACCESS_KEY_ID` | R2 access key id (from an R2 API token) |
| `AWS_SECRET_ACCESS_KEY` | R2 secret access key |

They are read from the first source that defines each one, in this order:

1. variables already exported in your environment
2. `$R2_SYNC_ENV_FILE`, if set
3. `./.env` in the current directory
4. `${XDG_CONFIG_HOME:-~/.config}/r2-sync/env` — per-user
5. `/etc/r2-sync/env` — system-wide

Because the lookup is per-variable and the environment wins, the layers compose. A system-wide file can supply the endpoint for everyone while each user keeps their own credentials, and a one-off override needs no file edit at all:

```bash
R2_BUCKET=other-bucket r2-sync ls
```

Files use plain `KEY=value` lines; `#` comments, a leading `export `, and quoted values are all accepted.

### Per-user config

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

### System-wide config

Put shared, non-secret settings in `/etc/r2-sync/env` and let each user supply their own credentials in `~/.config/r2-sync/env`:

```bash
sudo mkdir -p /etc/r2-sync
sudo tee /etc/r2-sync/env >/dev/null <<'EOF'
R2_END_POINT_URL=https://<account-id>.r2.cloudflarestorage.com
R2_BUCKET=shared-bucket
EOF
```

Only put credentials in `/etc/r2-sync/env` if every user of the machine is meant to have them — the file must be readable by anyone who runs the tool.

### Switching between accounts

Keep one file per account and point at it explicitly:

```bash
R2_SYNC_ENV_FILE=~/.config/r2-sync/staging.env r2-sync ls
```

## Usage

```bash
r2-sync <command> [args...]
```

Run `r2-sync help` at any time to print the command reference. From a checkout, every example below works with `bash run.sh` in place of `r2-sync`.

### `ls [prefix]` (to list objects)

List objects in the bucket, optionally scoped to a prefix.

```bash
r2-sync ls
```

```bash
r2-sync ls data/
```

### `sync-up <local_dir> <remote_prefix> [--delete]` (to upload a local dir to a remote dir)

Upload a local directory to the bucket. Files are compared by size only (`--size-only`), so unchanged files are skipped. You are prompted to confirm before the upload runs.

```bash
r2-sync sync-up /path/to/local/data/ data/
```

**note** that add the flag `--delete` to also remove remote files that no longer exist locally (mirror). This requires a second explicit confirmation:

```bash
r2-sync sync-up /path/to/local/data/ data/ --delete
```

### `sync-down <remote_prefix> <local_dir>` (remote -> local)

Download a bucket prefix to a local directory (size-only comparison, with a confirmation prompt).

```bash
r2-sync sync-down data/subset/ /path/to/local/data/subset/
```

### `dry-rm [prefix]` (preview a delete, dry-run)

Print the recursive remove command for a prefix **without executing it**, so you can review it before running it manually.

```bash
r2-sync dry-rm data/old/
```

### `config` (show resolved settings)

Print the config files that were read, the search order, the resolved bucket and endpoint, and the `aws` binary in use. Secrets are shown only as "set".

```bash
r2-sync config
```

### `setup` (source checkouts only)

Installs `uv` if it is not already present, then runs `uv sync` for the checkout. Not needed when the tool is installed with `uv tool install`.

```bash
bash run.sh setup
```

## Running from a checkout

```bash
git clone https://github.com/<you>/r2-sync-util
cd r2-sync-util
bash run.sh setup
# create .env in the repo root — see Configuration
bash run.sh ls
```

`run.sh` at the repo root is a thin shim over `src/r2_sync_util/run.sh`, which is the same script that ships inside the installed package — so a checkout and an install behave identically. In a checkout the AWS CLI is invoked via `uv run --project <repo>`; when installed, the `aws` from the tool's own environment is used directly.

## Layout

```
pyproject.toml              packaging + the `r2-sync` entry point
run.sh                      shim so `bash run.sh ...` still works from a checkout
src/r2_sync_util/cli.py     entry point: finds the bundled script and execs bash
src/r2_sync_util/run.sh     the implementation
```

## Notes

- Remote paths are relative to the bucket root. Use `r2-sync ls` to discover the top-level prefixes available in your bucket.
- All operations use `--region auto`, which is the correct value for Cloudflare R2.
- `sync-up` and `sync-down` never delete by default; only `sync-up --delete` can remove remote files, and only after two confirmations.
- Confirmation prompts refuse to proceed when stdin is not a terminal, so the destructive paths cannot be run unattended by accident.
