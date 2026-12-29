#!/bin/sh
# Check the assertions written as comments in a smoke fixture.
#   # want: <text>    the render contains <text>
#   # not: <text>     the render does not contain <text>
#   # error: <text>   the failure message contains <text>
#   # k8s: <version>  not checked here: `make validate` skips older Kubernetes versions
# Every run of whitespace counts as one space, so one line can assert nested YAML.
# Usage: assert.sh <fixture> <render or error output>
rc=0
squeeze() { tr -s '[:space:]' ' '; }
render=$(squeeze < "$2") && [ -n "$render" ] || { echo "FAIL: $1: no render in $2" >&2; exit 1; }
has() { case "$render" in *"$1"*) ;; *) return 1 ;; esac }
fail() { echo "FAIL: $1: $2" >&2; rc=1; }
while IFS= read -r line || [ -n "$line" ]; do
  line=$(printf '%s' "$line" | squeeze); line=${line# }; line=${line% }
  case "$line" in
    "# want: "*) has "${line#\# want: }" || fail "$1" "missing: ${line#\# want: }" ;;
    "# not: "*) has "${line#\# not: }" && fail "$1" "unexpected: ${line#\# not: }" ;;
    "# error: "*) has "${line#\# error: }" || fail "$1" "wrong failure, expected: ${line#\# error: }" ;;
    "#want:"*|"#not:"*|"#error:"*|"# want:"*|"# not:"*|"# error:"*) fail "$1" "not an assertion, write '# want: <text>': $line" ;;
  esac
done < "$1"
exit $rc
