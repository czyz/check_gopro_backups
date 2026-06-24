#!/usr/bin/env zsh
#
# check_gopro_backups.zsh — detect timestamp mismatches in GoPro backup folders
#
# GoPro media backups (created by Dustin's gopro script from here: https://github.com/dustin/gopro)
# live in directories named by media ID (24-char hex, or 13-char alphanumeric in older backups).
# When a local source file is mistakenly copied instead of downloaded, its mtime
# (often years older) won't match the cloud-downloaded derivatives in the same
# folder. This script finds those mismatches and can delete bad folders so
# `gopro backuplocalall` will re-download them.
#
# Usage:
#   ./check_gopro_backups.zsh check <dir>              # check one media folder
#   ./check_gopro_backups.zsh scan <root>              # scan hierarchy
#   ./check_gopro_backups.zsh -n delete <root>         # dry-run delete
#   ./check_gopro_backups.zsh delete <root>            # delete mismatched dirs
#
# Examples:
#   ./check_gopro_backups.zsh check "/Volumes/.../gopro/2026/06/6a39f990a152461e687d0234"
#   ./check_gopro_backups.zsh scan "/Volumes/.../gopro"
#   ./check_gopro_backups.zsh -n delete "/Volumes/.../gopro"

setopt pipefail

typeset -gi GOPRO_QUIET=0
typeset -gi GOPRO_DRY_RUN=0
typeset -a gopro_outlier_lines

# GoPro media IDs: 24-char hex (current) or 13-char alphanumeric (older backups).
readonly GOPRO_MEDIA_ID_PATTERN='^([0-9a-zA-Z]{13}|[0-9a-f]{24})$'

usage() {
  print -r -- "Usage: check_gopro_backups.zsh [options] <command> [paths...]"
  print -r -- ""
  print -r -- "Commands:"
  print -r -- "  check <dir>           Check one or more media-ID directories"
  print -r -- "  scan <root>           Find and report mismatched media dirs under root"
  print -r -- "  delete <root>         Delete mismatched media-ID directories under root"
  print -r -- ""
  print -r -- "Options:"
  print -r -- "  -n, --dry-run         Print delete actions without removing anything"
  print -r -- "  -q, --quiet           Only print mismatches and actions"
  print -r -- "  -h, --help            Show this help"
  print -r -- ""
  print -r -- "Exit codes (check/describe):"
  print -r -- "  0  OK or nothing to compare"
  print -r -- "  1  Timestamp mismatch found"
  print -r -- "  2  Skipped (not a media dir, missing, or empty)"
}

log() {
  (( GOPRO_QUIET )) && return 0
  print -r -- "$@"
}

# True if path is a directory named like a GoPro media ID with at least one file.
is_gopro_media_dir() {
  local dir=$1 name

  [[ -d $dir ]] || return 1
  name=${dir:t}
  [[ $name =~ $GOPRO_MEDIA_ID_PATTERN ]] || return 1

  local f
  for f in $dir/*(N); do
    [[ -f $f ]] && return 0
  done
  return 1
}

# Return mtime day (YYYY-MM-DD) for a file, following symlinks.
_gopro_file_mtime_day() {
  local epoch
  epoch=$(command stat -f %m -L -- "$1" 2>/dev/null) || return 1
  date -r "$epoch" '+%Y-%m-%d'
}

# Analyze a media directory; sets gopro_outlier_lines with "DAY<TAB>basename" entries.
# Sets GOPRO_ANALYSIS_MAJORITY_DAY, GOPRO_ANALYSIS_MAJORITY_COUNT, GOPRO_ANALYSIS_FILE_COUNT.
# Returns analysis status: 0 ok, 1 mismatch, 2 skip.
_gopro_analyze_dir() {
  local target_dir=$1
  typeset -A day_counts
  typeset -a outliers
  local f day max_count majority_day day_count

  GOPRO_ANALYSIS_MAJORITY_DAY=
  GOPRO_ANALYSIS_MAJORITY_COUNT=0
  GOPRO_ANALYSIS_FILE_COUNT=0
  outliers=()
  gopro_outlier_lines=()

  is_gopro_media_dir "$target_dir" || return 2

  for f in "$target_dir"/*(N); do
    [[ -f $f ]] || continue
    GOPRO_ANALYSIS_FILE_COUNT=$(( GOPRO_ANALYSIS_FILE_COUNT + 1 ))
    day=$(_gopro_file_mtime_day "$f") || continue
    (( day_counts[$day]++ ))
  done

  (( GOPRO_ANALYSIS_FILE_COUNT < 2 )) && return 0

  max_count=0
  majority_day=
  for day day_count in ${(kv)day_counts}; do
    if (( day_count > max_count )); then
      max_count=$day_count
      majority_day=$day
    elif (( day_count == max_count )) && [[ -n $majority_day ]] && [[ $day != $majority_day ]]; then
      majority_day=
      max_count=0
      break
    fi
  done

  if [[ -z $majority_day ]]; then
    local best_day best_n d n
    best_n=0
    for d n in ${(kv)day_counts}; do
      if (( n > best_n )); then
        best_n=$n
        best_day=$d
      fi
    done
    for f in "$target_dir"/*(N); do
      [[ -f $f ]] || continue
      day=$(_gopro_file_mtime_day "$f") || continue
      [[ $day == $best_day ]] && continue
      outliers+=("${day}"$'\t'"${f:t}")
    done
    GOPRO_ANALYSIS_MAJORITY_DAY=$best_day
    GOPRO_ANALYSIS_MAJORITY_COUNT=$best_n
    gopro_outlier_lines=("${outliers[@]}")
    (( ${#outliers} > 0 )) && return 1
    return 0
  fi

  GOPRO_ANALYSIS_MAJORITY_DAY=$majority_day
  GOPRO_ANALYSIS_MAJORITY_COUNT=$max_count

  for f in "$target_dir"/*(N); do
    [[ -f $f ]] || continue
    day=$(_gopro_file_mtime_day "$f") || continue
    [[ $day == $majority_day ]] && continue
    outliers+=("${day}"$'\t'"${f:t}")
  done

  gopro_outlier_lines=("${outliers[@]}")
  (( ${#outliers} > 0 )) && return 1
  return 0
}

# Silent check. Exit 0 = OK, 1 = mismatch, 2 = skip.
gopro_dir_has_timestamp_mismatch() {
  local dir=$1
  _gopro_analyze_dir "$dir" >/dev/null
  return $?
}

# Print mismatch details. Exit 0 = OK, 1 = mismatch, 2 = skip.
describe_gopro_dir_mismatch() {
  local dir=$1
  local describe_rc outliers line day name

  _gopro_analyze_dir "$dir"
  describe_rc=$?
  outliers=("${gopro_outlier_lines[@]}")

  if (( describe_rc == 2 )); then
    log "SKIP: $dir (not a GoPro media directory or no files)"
    return 2
  fi

  if (( describe_rc == 0 )); then
    log "OK: $dir (${GOPRO_ANALYSIS_FILE_COUNT} files, all on ${GOPRO_ANALYSIS_MAJORITY_DAY:-one day})"
    return 0
  fi

  print -r -- "MISMATCH: $dir"
  print -r -- "  majority: ${GOPRO_ANALYSIS_MAJORITY_DAY} (${GOPRO_ANALYSIS_MAJORITY_COUNT} files)"
  print -r -- "  outliers:"
  for line in $outliers; do
    day=${line%%$'\t'*}
    name=${line#*$'\t'}
    print -r -- "    ${day}  ${name}"
  done
  return 1
}

# Print media-ID directories under root, one per line. Skips tmp and Proxy trees.
find_gopro_media_dirs() {
  local root=$1

  [[ -d $root ]] || return 1

  local d name
  while IFS= read -r -d '' d; do
    name=${d:t}
    [[ $name =~ $GOPRO_MEDIA_ID_PATTERN ]] || continue
    case $d in
      */tmp/*|*/tmp|*/Proxy/*|*/Proxy) continue ;;
    esac
    is_gopro_media_dir "$d" && print -r -- "$d"
  done < <(find "$root" -type d -print0 2>/dev/null)
}

cmd_check() {
  local check_rc=0 media_dir local_rc

  if (( $# == 0 )); then
    print -u2 -r -- "check: missing directory argument"
    usage
    return 2
  fi

  for media_dir in "$@"; do
    describe_gopro_dir_mismatch "$media_dir"
    local_rc=$?
    if (( local_rc == 1 )); then
      check_rc=1
    elif (( local_rc == 2 && check_rc == 0 )); then
      check_rc=2
    fi
  done
  return $check_rc
}

cmd_scan() {
  local root=$1
  local dir checked=0 mismatched=0 skipped=0 local_rc

  if [[ -z $root ]]; then
    print -u2 -r -- "scan: missing root path"
    usage
    return 2
  fi

  [[ -d $root ]] || { print -u2 -r -- "scan: not a directory: $root"; return 2; }

  while IFS= read -r dir; do
    (( checked++ ))
    describe_gopro_dir_mismatch "$dir"
    local_rc=$?
    if (( local_rc == 1 )); then
      (( mismatched++ ))
    elif (( local_rc == 2 )); then
      (( skipped++ ))
    fi
  done < <(find_gopro_media_dirs "$root")

  log ""
  log "Summary: ${checked} checked, ${mismatched} mismatched, ${skipped} skipped"
  (( mismatched > 0 )) && return 1
  return 0
}

cmd_delete() {
  local root=$1
  local dir checked=0 mismatched=0 deleted=0 local_rc

  if [[ -z $root ]]; then
    print -u2 -r -- "delete: missing root path"
    usage
    return 2
  fi

  [[ -d $root ]] || { print -u2 -r -- "delete: not a directory: $root"; return 2; }

  while IFS= read -r dir; do
    (( checked++ ))
    gopro_dir_has_timestamp_mismatch "$dir"
    local_rc=$?
    if (( local_rc == 1 )); then
      (( mismatched++ ))
      if (( GOPRO_DRY_RUN )); then
        print -r -- "would delete: $dir"
      else
        print -r -- "deleting: $dir"
        rm -rf -- "$dir"
        (( deleted++ ))
      fi
    fi
  done < <(find_gopro_media_dirs "$root")

  log ""
  if (( GOPRO_DRY_RUN )); then
    log "Summary: ${checked} checked, ${mismatched} would delete"
  else
    log "Summary: ${checked} checked, ${mismatched} mismatched, ${deleted} deleted"
  fi
  (( mismatched > 0 )) && return 1
  return 0
}

main() {
  local cmd

  while (( $# > 0 )); do
    case $1 in
      -n|--dry-run) GOPRO_DRY_RUN=1; shift ;;
      -q|--quiet)   GOPRO_QUIET=1; shift ;;
      -h|--help)    usage; return 0 ;;
      --)           shift; break ;;
      -*)           print -u2 -r -- "Unknown option: $1"; usage; return 2 ;;
      *)            break ;;
    esac
  done

  (( $# == 0 )) && { usage; return 2; }

  cmd=$1
  shift

  case $cmd in
    check)  cmd_check "$@" ;;
    scan)   cmd_scan "$@" ;;
    delete) cmd_delete "$@" ;;
    *)
      print -u2 -r -- "Unknown command: $cmd"
      usage
      return 2
      ;;
  esac
}

# Run main when executed directly (not when sourced).
if [[ ${ZSH_EVAL_CONTEXT} == *:file:* ]]; then
  :
else
  main "$@"
fi
