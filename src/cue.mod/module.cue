module: "github.com/deepbrook/argocd-cmp-cuelang@v1"
language: {
	version: "v0.18.0"
}
source: {
	kind: "git"
}

deps: {
	"cue.dev/x/k8s.io@v0": {
		v:       "v0.6.0"
		default: true
	}
}
