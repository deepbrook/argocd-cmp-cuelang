#!/usr/bin/env bash
# End-to-end tests for the plugin.
#
# Publishes ./src to a throw-away in-memory registry and invokes it exactly
# like ArgoCD does (`cue cmd <command> github.com/...@<version>:plugin`),
# once per directory in tests/cases/.
#
# Usage:
#   tests/run.sh             # run all cases
#   tests/run.sh tags        # run cases whose name contains "tags"
#   UPDATE=1 tests/run.sh    # (re-)write expected outputs from actual outputs
#
# A case directory holds:
#   params.json     ARGOCD_APP_PARAMETERS
#   expected        expected stdout, OR
#   expected-error  a string the (failing) command's stderr must contain
#   source          (optional) sub-directory of tests/fixtures to run in (default: fixtures root)
#   env             (optional) extra KEY=VALUE lines, e.g. ARGOCD_ENV_DEBUG=true
#   command         (optional) workflow command to run (default: generate)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${SRC:-$ROOT/src}" # override to test a different copy of the module
MODULE="github.com/deepbrook/argocd-cmp-cuelang"
# Publish under the module's major version (e.g. `module: "...@v1"` -> v1.0.0-test).
MAJOR="$(sed -nE 's/^module:[[:space:]]*"[^"@]+(@(v[0-9]+))?".*/\2/p' "$SRC/cue.mod/module.cue")"
VERSION="${MAJOR:-v0}.0.0-test"
PORT="${CUE_TEST_REGISTRY_PORT:-5123}"
FILTER="${1:-}"

WORK="$(mktemp -d)"
cleanup() {
	[[ -n "${REGISTRY_PID:-}" ]] && kill "$REGISTRY_PID" 2>/dev/null || true
	# cue extracts modules read-only, so make them writable before deleting.
	chmod -R u+w "$WORK" 2>/dev/null || true
	rm -rf "$WORK"
}
trap cleanup EXIT

# Isolated cache; anything under github.com comes from the local registry (cue also probes
# the parent paths of our module, which must not hit the real registry),
# everything else (e.g. the k8s schemas) from the default one.
export CUE_CACHE_DIR="$WORK/cache"
export CUE_REGISTRY="github.com=localhost:$PORT+insecure,registry.cue.works"

# --- Publish ---------------------------------------------------------------
cue mod registry "localhost:$PORT" >"$WORK/registry.log" 2>&1 &
REGISTRY_PID=$!
for _ in $(seq 50); do
	(echo >"/dev/tcp/localhost/$PORT") 2>/dev/null && break
	sleep 0.1
done

# Publish a copy with `source: kind: "self"`, so uncommitted changes are tested too.
cp -r "$SRC" "$WORK/module"
sed -i 's/kind: "git"/kind: "self"/' "$WORK/module/cue.mod/module.cue"
(cd "$WORK/module" && cue mod publish "$VERSION" >/dev/null)

# --- Run cases ---------------------------------------------------------------
pass=0
fail=0

# Importing the plugin package (as `config/` does for `cue cmd patch`) must not evaluate
# anything that depends on ArgoCD's env vars.
mkdir -p "$WORK/importer/cue.mod"
cat >"$WORK/importer/cue.mod/module.cue" <<EOF
module: "example.com/importer"
language: version: "$(cue version | sed -nE 's/^cue version (v[^ ]+).*/\1/p')"
deps: "$MODULE": v: "$VERSION"
EOF
cat >"$WORK/importer/importer_tool.cue" <<EOF
package importer

import (
	"tool/cli"
	"$MODULE:plugin"
)

command: version: cli.Print & {text: plugin.version}
EOF
if [[ -z "$FILTER" || "import" == *"$FILTER"* ]]; then
	if (cd "$WORK/importer" && cue cmd version . >/dev/null 2>"$WORK/stderr"); then
		pass=$((pass + 1)); echo "PASS  (import plugin package)"
	else
		fail=$((fail + 1)); echo "FAIL  (import plugin package)"
		sed 's/^/      stderr: /' "$WORK/stderr"
	fi
fi
for case_dir in "$ROOT"/tests/cases/*/; do
	name="$(basename "$case_dir")"
	[[ -n "$FILTER" && "$name" != *"$FILTER"* ]] && continue

	source="$(cat "$case_dir/source" 2>/dev/null || true)"
	command="$(cat "$case_dir/command" 2>/dev/null || echo generate)"
	run_dir="$ROOT/tests/fixtures${source:+/$source}"

	env_args=(
		"ARGOCD_APP_SOURCE_PATH=tests/fixtures${source:+/$source}"
		"ARGOCD_APP_PARAMETERS=$(cat "$case_dir/params.json")"
	)
	[[ -f "$case_dir/env" ]] && mapfile -t -O "${#env_args[@]}" env_args < <(grep -v '^\s*$' "$case_dir/env")

	set +e
	(cd "$run_dir" && env "${env_args[@]}" cue cmd "$command" "$MODULE@$VERSION:plugin") \
		>"$WORK/stdout" 2>"$WORK/stderr"
	rc=$?
	set -e

	ok=true
	if [[ -f "$case_dir/expected-error" ]]; then
		if [[ $rc -eq 0 ]]; then
			ok=false; reason="expected a failure, but the command succeeded"
		elif ! grep -qF -- "$(cat "$case_dir/expected-error")" "$WORK/stderr"; then
			ok=false; reason="stderr does not contain: $(cat "$case_dir/expected-error")"
		fi
	elif [[ $rc -ne 0 ]]; then
		ok=false; reason="command failed (exit code $rc)"
	elif [[ -n "${UPDATE:-}" ]]; then
		cp "$WORK/stdout" "$case_dir/expected"
	elif ! diff -u "$case_dir/expected" "$WORK/stdout" >"$WORK/diff"; then
		ok=false; reason="unexpected output"
	fi

	if $ok; then
		pass=$((pass + 1)); echo "PASS  $name"
	else
		fail=$((fail + 1)); echo "FAIL  $name: $reason"
		[[ -s "$WORK/diff" && "$reason" == "unexpected output" ]] && sed 's/^/      /' "$WORK/diff"
		sed 's/^/      stderr: /' "$WORK/stderr"
	fi
	rm -f "$WORK/diff"
done

echo
echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
