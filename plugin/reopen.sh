#!/bin/zsh
# The app runs this in a Terminal window to reopen a project:
#   reopen.sh <the project's script> <result file> <tty file>
# The app opens it as a file (.state/reopen.command), so macOS counts it as Terminal's, with Terminal's permissions.
# The tty tells the app which window this is. The script's exit code goes in the result file: the app closes
# the window on 0; otherwise it waits here, so the reason can be read whatever Terminal does when a shell ends.
HERE="${0:A:h}"; LOG="$HERE/../logs/reopen.log"
# Nothing is saved unless config.json has "log": true.
[[ "$(/usr/bin/plutil -extract log raw "$HERE/../config.json" 2>/dev/null)" == true ]] || LOG=/dev/null
mkdir -p "${LOG:h}" "${2:h}"
[[ -n "${3:-}" ]] && tty > "$3"
echo "$(date '+%Y-%m-%d %H:%M:%S') [REOPEN] script=$1" >> "$LOG"
"$1" 2>&1 | tee -a "$LOG"
code=${pipestatus[1]}
echo "$(date '+%Y-%m-%d %H:%M:%S') [REOPEN] exit=$code" >> "$LOG"
echo "$code" > "$2"
if (( code )); then
  echo "That didn't finish (exit code $code). Press Return when you've read why."
  read -r
else
  sleep 2
fi
