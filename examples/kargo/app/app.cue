package app

// Per-stage values. They come from stages/<stage>.yaml, which the
// Argo CD Application passes in via the plugin's `files` parameter.
//
// Kargo only ever bumps `stage.image.tag` - everything else is yours.
stage: {
	name: string
	image: {
		repository: string
		tag:        string
	}
	replicas: *1 | int & >0
}

_labels: app: "web"

deployment: {
	apiVersion: "apps/v1"
	kind:       "Deployment"
	metadata: name: "web"
	spec: {
		replicas: stage.replicas
		selector: matchLabels: _labels
		template: {
			metadata: labels: _labels
			spec: containers: [{
				name:  "web"
				image: "\(stage.image.repository):\(stage.image.tag)"
				ports: [{containerPort: 80}]
			}]
		}
	}
}

service: {
	apiVersion: "v1"
	kind:       "Service"
	metadata: name: "web"
	spec: {
		selector: _labels
		ports:    [{port: 80}]
	}
}
