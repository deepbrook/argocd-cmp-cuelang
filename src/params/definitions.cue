package params

Definitions: {
	"package-path": #StringParameterDefinition & {
		title:    "Package Path"
		name:     "package-path"
		tooltip:  "Directory containing the CUE package to export, relative to the Application's source path. `cue export` is run inside this directory."
		required: true
		// Validated as non-empty by the `generate` workflow, so that
		// `dynamic-params` still works when the parameter isn't set yet.
		"string": string | *""
	}

	"package-name": #StringParameterDefinition & {
		title:    "Package Name"
		name:     "package-name"
		tooltip:  "Name of the CUE package to export (default: the base name of `package-path`)."
		"string": string | *""
	}

	expressions: #ArrayParameterDefinition & {
		title:   "Expressions"
		name:    "expressions"
		tooltip: "Expressions to export, passed via `-e/--expression`. Each expression becomes a separate YAML document (default: none, i.e. the whole package)."
		"array": [...string] | *[]
	}

	schemas: #StringParameterDefinition & {
		title:    "Schema"
		name:     "schemas"
		tooltip:  "Schema to apply to non-CUE files, passed via `-d/--schema` (default: none)."
		"string": string | *""
	}

	tags: #ArrayParameterDefinition & {
		title:   "Injections"
		name:    "tags"
		tooltip: "List of key=value items to inject via `-t/--inject` (default: none)."
		"array": [...string] | *[]
	}

	files: #ArrayParameterDefinition & {
		title:   "Files"
		name:    "files"
		tooltip: "Additional files (relative to `package-path`) to pass to `cue export`, e.g. YAML/JSON data files (default: none)."
		"array": [...string] | *[]
	}
}

#UNMARSHALLED_ARGOCD_APP_PARAMS: [...matchN(1, [for field, schema in Definitions {schema}])]
