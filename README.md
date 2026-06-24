# check_gopro_backups

Detect timestamp mismatches in local [gopro](https://github.com/dustin/gopro) backup folders.

GoPro media backups created by Dustin's `gopro` tool live in directories named by media ID (24-character lowercase hex in current backups, or 13-character alphanumeric in older backups). When a local source file is mistakenly copied instead of downloaded, its modification time is often years older than the cloud-downloaded derivatives in the same folder. This script finds those mismatches and can delete bad folders so `gopro backuplocalall` will re-download them.

## Requirements

- macOS (uses `stat` and `date -r`)
- zsh

## Install

```sh
git clone https://github.com/czyz/check_gopro_backups.git
chmod +x check_gopro_backups/check_gopro_backups.zsh
```

## Usage

```
Usage: check_gopro_backups.zsh [options] <command> [paths...]

Commands:
  check <dir>           Check one or more media-ID directories
  scan <root>           Find and report mismatched media dirs under root
  delete <root>         Delete mismatched media-ID directories under root

Options:
  -n, --dry-run         Print delete actions without removing anything
  -q, --quiet           Only print mismatches and actions
  -h, --help            Show this help

Exit codes (check/describe):
  0  OK or nothing to compare
  1  Timestamp mismatch found
  2  Skipped (not a media dir, missing, or empty)
```

### Examples

Check a single media folder:

```sh
./check_gopro_backups.zsh check "/Volumes/.../gopro/2026/06/6a39f990a152461e687d0234"
```

Scan an entire backup tree (year, month, or root):

```sh
./check_gopro_backups.zsh scan "/Volumes/.../gopro"
./check_gopro_backups.zsh scan "/Volumes/.../gopro/2024"
```

Preview deletion of mismatched folders:

```sh
./check_gopro_backups.zsh -n delete "/Volumes/.../gopro"
```

Delete mismatched folders, then re-run `gopro backuplocalall` to re-download:

```sh
./check_gopro_backups.zsh delete "/Volumes/.../gopro"
```

## How it works

For each media-ID directory, the script compares file modification times at calendar-day granularity. Most files in a folder should share the same day (they were downloaded together). Files on a different day—often `*-var-source.mp4` and the linked `GX*.MP4` name—are reported as outliers.

Use `check` for one or more known media-ID paths. Use `scan` to walk a directory hierarchy (`YYYY/MM/<media-id>/`, skipping `tmp` and `Proxy`). Use `delete` with `-n` first to preview what would be removed.

## Sourcing functions

The script defines reusable functions (`is_gopro_media_dir`, `gopro_dir_has_timestamp_mismatch`, `describe_gopro_dir_mismatch`, `find_gopro_media_dirs`) that can be sourced from other zsh scripts without running the CLI.
