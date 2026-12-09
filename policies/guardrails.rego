package main

import rego.v1

# Every workload resource must carry ownership + environment labels.
# This is the minimum metadata contract enforced on the golden path.
deny contains msg if {
	input.kind == "Deployment"
	not input.metadata.labels.env
	msg := "Deployment must have an 'env' label (set via overlay commonLabels)"
}

deny contains msg if {
	input.kind == "Deployment"
	not input.metadata.labels.owner
	msg := "Deployment must have an 'owner' label"
}

# No 'latest' tags — immutable image references only.
deny contains msg if {
	some container in input.spec.template.spec.containers
	endswith(container.image, ":latest")
	msg := sprintf("container %q uses the 'latest' tag", [container.name])
}

# Resource requests and limits are mandatory.
deny contains msg if {
	some container in input.spec.template.spec.containers
	not container.resources.requests.cpu
	msg := sprintf("container %q missing resources.requests.cpu", [container.name])
}

deny contains msg if {
	some container in input.spec.template.spec.containers
	not container.resources.requests.memory
	msg := sprintf("container %q missing resources.requests.memory", [container.name])
}

deny contains msg if {
	some container in input.spec.template.spec.containers
	not container.resources.limits.cpu
	msg := sprintf("container %q missing resources.limits.cpu", [container.name])
}

deny contains msg if {
	some container in input.spec.template.spec.containers
	not container.resources.limits.memory
	msg := sprintf("container %q missing resources.limits.memory", [container.name])
}

# No privileged containers, ever.
deny contains msg if {
	some container in input.spec.template.spec.containers
	container.securityContext.privileged == true
	msg := sprintf("container %q is privileged", [container.name])
}

# Images must come from an approved registry allowlist.
allowed_registries := {"docker.io", "registry.k8s.io", "ghcr.io", "public.ecr.aws"}

deny contains msg if {
	some container in input.spec.template.spec.containers
	not registry_allowed(container.image)
	msg := sprintf("container %q image registry not in allowlist", [container.name])
}

registry_allowed(image) if {
	parts := split(image, "/")
	registry := parts[0]
	contains(registry, ".")
	registry in allowed_registries
}

registry_allowed(image) if {
	not contains(image, "/")
}
