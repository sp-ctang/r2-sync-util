# cloud-sync

A small command-line utility for interacting with [Cloudflare R2](https://developers.cloudflare.com/r2/) buckets through the S3-compatible API. It wraps the AWS CLI (`aws s3`) with a few convenience commands for listing, uploading, downloading, and removing objects — with safety confirmations before anything destructive.

## Requirements

- `bash`
- [`uv`](https://docs.astral.sh/uv/) — installed automatically by `bash run.sh setup` if missing. The AWS CLI is invoked via `uv run aws`.

## Setup

1. Create a `.env` file in the repo root with your R2 credentials and bucket:

   ```
   echo -e "
   R2_BUCKET=
   R2_END_POINT_URL=
   AWS_ACCESS_KEY_ID=
   AWS_SECRET_ACCESS_KEY=
   " > .env
   ```

   | Variable | Description |
   | --- | --- |
   | `R2_BUCKET` | Name of the R2 bucket to operate on |
   | `R2_END_POINT_URL` | R2 S3 API endpoint, e.g. `https://<account-id>.r2.cloudflarestorage.com` |
   | `AWS_ACCESS_KEY_ID` | R2 access key id (from an R2 API token) |
   | `AWS_SECRET_ACCESS_KEY` | R2 secret access key |

2. Install dependencies:

   ```
   bash run.sh setup
   ```

## Usage

```
bash run.sh <command> [args...]
```

Run `bash run.sh help` at any time to print the command reference.

### `ls [prefix]` (to list objects)

List objects in the bucket, optionally scoped to a prefix.

```
bash run.sh ls
bash run.sh ls data/
```

### `sync-up <local_dir> <remote_prefix> [--delete]` (to upload a local dir to a remote dir)

Upload a local directory to the bucket. Files are compared by size only (`--size-only`), so unchanged files are skipped. You are prompted to confirm before the upload runs.

```
bash run.sh sync-up /path/to/local/data/ data/
```

**note** that add the flag `--delete` to also remove remote files that no longer exist locally (mirror). This requires a second explicit confirmation:

```
bash run.sh sync-up /path/to/local/data/ data/ --delete
```

### `sync-down <remote_prefix> <local_dir>` (remote -> local)

Download a bucket prefix to a local directory (size-only comparison, with a confirmation prompt).

```
bash run.sh sync-down data/subset/ /path/to/local/data/subset/
```

### `dry-rm [prefix]` (preview a delete, dry-run)

Print the recursive remove command for a prefix **without executing it**, so you can review it before running it manually.

```
bash run.sh dry-rm data/old/
```

### `setup` (install dependencies)

Installs `uv` if it is not already present, then runs `uv sync`.

```
bash run.sh setup
```

## Notes

- Remote paths are relative to the bucket root. Use `bash run.sh ls` to discover the top-level prefixes available in your bucket.
- All operations use `--region auto`, which is the correct value for Cloudflare R2.
- `sync-up` and `sync-down` never delete by default; only `sync-up --delete` can remove remote files, and only after two confirmations.
