package web

import "encoding/yaml"

env: *"dev" | string @tag(env)

#Values: {
	replicas: int & >0
	image:    string
}

deployment: {
	apiVersion: "apps/v1"
	kind:       "Deployment"
	metadata: name: "web-\(env)"
	spec: replicas: 1
}

service: {
	apiVersion: "v1"
	kind:       "Service"
	metadata: name: "web-\(env)"
	spec: ports:    [{port: 80}]
}

// Not a manifest - makes sure only the requested expressions are exported.
notes: yaml.Marshal({hello: "world"})
