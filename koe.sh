#!/bin/zsh
# Starts a test or a small trial program so that a crash shows no window of macOS. The stacks go to the folder.
#   ./koe.sh <folder> <app> [NAME=value ...]     Starts the app in the background and returns at once.
#   ./koe.sh <folder> <program> [argument ...]   Runs the program and waits. The exit code is 1 after a crash.
#   ./koe.sh --check <folder>                    Shows the crash. The exit code is 1 when there is one, or when the watch was not on.
set -uo pipefail
HERE="${0:A:h}"

check() {
  local file="$1/crash"
  [[ -e "$file.watch" ]] || { echo "The crash watch was not on: $1"; return 1; }
  [[ -e "$file" ]] || return 0
  xcrun swift-demangle -compact < "$file"
  echo "All threads: $file.threads"
  return 1
}

[[ $# -ge 2 ]] || { sed -n '2,5p' "$0"; exit 2; }
[[ "$1" == --check ]] && { check "$2"; exit; }

OUT="${1:A}" PROGRAM="${2:A}"
shift 2
mkdir -p "$OUT" "$HERE/build"
rm -f "$OUT"/crash{,.watch,.threads}
WATCH="$HERE/build/vahti.dylib"
if [[ ! -e "$WATCH" || "$HERE/vahti.c" -nt "$WATCH" ]]; then
  clang -O1 -g0 -fno-omit-frame-pointer -dynamiclib "$HERE/vahti.c" -o "$WATCH.$$" && mv "$WATCH.$$" "$WATCH" || exit 1
fi
if [[ "$PROGRAM" == *.app ]]; then
  # Without its program, macOS starts another copy of the app with the same identifier.
  [[ -x "$PROGRAM/Contents/MacOS/${PROGRAM:t:r}" ]] || { echo "The build is missing: $PROGRAM"; exit 1; }
  env=()
  for e in "$@"; do env+=(--env "$e"); done
  open -g -n --env DYLD_INSERT_LIBRARIES="$WATCH" --env KL_CRASH="$OUT/crash" "${env[@]}" "$PROGRAM"
else
  DYLD_INSERT_LIBRARIES="$WATCH" KL_CRASH="$OUT/crash" "$PROGRAM" "$@"
  code=$?
  check "$OUT" || exit 1
  exit $code
fi
