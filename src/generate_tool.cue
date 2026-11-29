package plugin

import (
	"tool/exec"
	"tool/os"
	"tool/cli"
	"encoding/json"
	"list"
	"strings"
	"path"
	"github.com/deepbrook/argocd-cmp-cuelang/params"
)

env_vars: os.Getenv & {
	ARGOCD_APP_SOURCE_PATH: string
	ARGOCD_APP_PARAMETERS:  string | *"[]"
	ARGOCD_ENV_DEBUG:       string | *"false"
}

DEBUG: json.Unmarshal(env_vars.ARGOCD_ENV_DEBUG) & bool

// Validate the parameters ArgoCD has given us via ARGOCD_APP_PARAMETERS, populating default values where necessary
_given: json.Unmarshal(env_vars.ARGOCD_APP_PARAMETERS) & params.#UNMARSHALLED_ARGOCD_APP_PARAMS
given:  params.Definitions & {for p in _given {(p.name): p & params.Definitions["\(p.name)"]}}

// Workflow to post 'dynamic' parameters - the output is used by ArgoCD to populate fields in the WebView of an Application.
command: "dynamic-params": {
	parameter_announcement: [for _, p in given {p}]
	out:                    cli.Print & {text: json.Marshal(parameter_announcement)}
}

// Run `cue export` inside the directory given by `package-path`.
//
// The resulting command looks like this:
//
//   cue export .:<package-name> [files...] [-d <schema>] [-e <expression>...] [-t <tag>...] --out=yaml
//
// - `package-path` (required): directory, relative to the Application's source path.
// - `package-name`: defaults to the base name of `package-path`.
// - `expressions`: each one is passed via `-e`; every expression becomes its own YAML document.
// - `schema`: passed via `-d`, if non-empty.
// - `tags`: each one is passed via `-t`.
// - `files`: extra files (e.g. YAML/JSON data) passed as positional arguments.
command: generate: {
	// Resolve the package directory and name from the given parameters.
	// These live inside the command on purpose: at the top level they would be evaluated
	// whenever this package is imported (e.g. by `cue cmd patch ./config`), where the
	// env vars are never read.
	package_path: given["package-path"].string

	// Only depends on parameters, never on env vars: the runner plans the command before
	// any env var has been read, and an unresolved one makes this fail.
	_dir_name:    path.Base(package_path, path.Unix)
	package_name: *given["package-name"].string | string
	if len(given["package-name"].string) == 0 {
		package_name: _dir_name
	}

	// Only qualify the package when we have a usable name (e.g. not for `package-path: "."`);
	// otherwise let `cue` pick the directory's only package.
	package_arg: *".:\(package_name)" | string
	if package_name == "." || package_name == "/" || package_name == ".." {
		package_arg: "."
	}

	cmd_list: list.Concat([
		["cue", "export", package_arg],
		given.files.array,
		[if len(given.schema.string) > 0 {"-d=\(given.schema.string)"}],
		[for e in given.expressions.array {"-e=\(e)"}],
		[for t in given.tags.array {"-t=\(t)"}],
		["--out=yaml"],
	])

	// Only print the command when debugging - ArgoCD reads stdout as the manifest stream,
	// so outside of debug mode this prints an (harmless) empty YAML comment.
	debug: cli.Print & {
		text: *"#" | string
		if DEBUG {
			text: "# DEBUG: (in \(package_path)) \(strings.Join(cmd_list, " "))"
		}
	}

	proc: exec.Run & {
		// Fail with a readable message instead of a "non-concrete value" error.
		// The runner evaluates this before the env vars are read, when every parameter still
		// has its default; ARGOCD_APP_SOURCE_PATH has no default, so the check waits for it.
		if env_vars.ARGOCD_APP_SOURCE_PATH != _|_ && package_path == "" {
			dir: error("The 'package-path' parameter is required")
		}
		$after: [debug]
		dir:    package_path
		cmd:    cmd_list
	}
}
