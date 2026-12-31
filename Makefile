# One build path for every image: `make <target> IMAGE=<name> [VERSION=x.y.z]`.
# Per-image facts come from images/<name>/image.yaml; nothing here is image-specific.
# CI (.github/workflows/_build.yml) calls these same targets.

REGISTRY  := ghcr.io/duynhlab/images
SOURCE    := https://github.com/duynhlab/images
# BuildKit is pinned by digest and time is stripped, so the same input gives the
# same digest on any machine and in CI.
BUILDKIT  := moby/buildkit:v0.33.0@sha256:6c2fa84a6b61ccd72899dde4239f8d5717f05f9a8ca6f3cad185fb1a95a94de3
BUILDER   := images-reproducible
# apko images (builder: apko in image.yaml) are built by exactly this apko
# release; a different release may lay the same packages out differently. CI
# installs it, and Grype for `make scan`, from these checksum-pinned tarballs.
APKO_VERSION               := 1.5.28
APKO_SHA256_LINUX_AMD64    := 6756b38f8082f679011868c95cd93247a481b648b1dc633c0b9cb2ddaea1f363
GRYPE_VERSION              := 0.122.1
GRYPE_SHA256_LINUX_AMD64   := f1ba7e2917ee1395618de20a98da0aa7c0fb1788927797651047c50502a37538

IMAGE   ?=
VERSION ?= 0.0.0-dev
DIR      = images/$(IMAGE)
OUT      = .out/$(IMAGE).oci.tar
REF      = $(REGISTRY)/$(IMAGE):$(VERSION)
PLATFORMS = $(shell yq -r '.platforms | join(",")' $(DIR)/image.yaml)
# dockerfile (default) or apko. apko reads the same platforms without "linux/".
KIND      = $(shell yq -r '.builder // "dockerfile"' $(DIR)/image.yaml)
ARCHS     = $(shell yq -r '.platforms | map(sub("linux/", "")) | join(",")' $(DIR)/image.yaml)
LAYOUT    = .out/$(IMAGE).layout

.DEFAULT_GOAL := help

.PHONY: help
help: ## List targets and images
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-10s %s\n", $$1, $$2}'
	@echo "images: $$(ls images | tr '\n' ' ')"

.PHONY: check
check:
	@[ -n "$(IMAGE)" ] || { echo "IMAGE is required (one of: $$(ls images | tr '\n' ' '))" >&2; exit 2; }
	@[ -f "$(DIR)/image.yaml" ] || { echo "$(DIR)/image.yaml not found" >&2; exit 2; }
	@[ "$$(yq -r .name $(DIR)/image.yaml)" = "$(IMAGE)" ] || { echo "$(DIR)/image.yaml: name must be $(IMAGE)" >&2; exit 2; }

.PHONY: build
build: check ## Build IMAGE reproducibly into .out/<image>.oci.tar
	@$(MAKE) --no-print-directory build-$(KIND)

.PHONY: build-dockerfile
build-dockerfile:
	@docker buildx inspect $(BUILDER) >/dev/null 2>&1 || \
	  docker buildx create --name $(BUILDER) --driver docker-container \
	    --driver-opt image=$(BUILDKIT) >/dev/null
	@mkdir -p .out
	@SOURCE_DATE_EPOCH=0 docker buildx build --builder $(BUILDER) \
	  --platform $(PLATFORMS) --provenance=false --sbom=false \
	  --annotation "index:org.opencontainers.image.source=$(SOURCE)" \
	  --annotation "index:org.opencontainers.image.version=$(VERSION)" \
	  --output type=oci,dest=$(OUT),rewrite-timestamp=true,name=$(REF) \
	  --quiet $(DIR) >/dev/null

# apko writes an OCI layout whose index.json *is* the image index. skopeo, ctr
# and `make digest` want what buildx writes: an index.json with one entry that
# points at the image index. So the index is stored as a blob, byte for byte,
# and index.json is rewritten to reference it. The lock file pins every
# package by URL and checksum, and time is zero, so the digest is stable.
.PHONY: build-apko
build-apko:
	@v=$$(apko version 2>/dev/null | awk '/^GitVersion:/ {print $$2}'); \
	  [ "$${v#v}" = "$(APKO_VERSION)" ] || { echo "apko $(APKO_VERSION) is required, found: $${v:-none}" >&2; exit 2; }
	@rm -rf $(LAYOUT) && mkdir -p $(LAYOUT) .out/$(IMAGE).sbom
	@SOURCE_DATE_EPOCH=0 apko build $(DIR)/apko.yaml $(REF) $(LAYOUT)/ \
	  --lockfile $(DIR)/apko.lock.json --arch $(ARCHS) --vcs=false \
	  --annotations "org.opencontainers.image.source:$(SOURCE)" \
	  --annotations "org.opencontainers.image.version:$(VERSION)" \
	  --sbom-path .out/$(IMAGE).sbom --log-level warn
	@cd $(LAYOUT) && d=$$(shasum -a 256 index.json | cut -d' ' -f1) && \
	  s=$$(wc -c < index.json | tr -d ' ') && cp index.json blobs/sha256/$$d && \
	  jq -n --arg d "sha256:$$d" --argjson s "$$s" --arg ref "$(REF)" --arg tag "$(VERSION)" \
	    '{schemaVersion: 2, mediaType: "application/vnd.oci.image.index.v1+json", manifests: [{mediaType: "application/vnd.oci.image.index.v1+json", digest: $$d, size: $$s, annotations: {"io.containerd.image.name": $$ref, "org.opencontainers.image.ref.name": $$tag}}]}' \
	    > index.json
	@tar -cf $(OUT) -C $(LAYOUT) index.json oci-layout blobs

.PHONY: lock
lock: check ## Re-resolve an apko IMAGE's packages into its apko.lock.json
	@[ "$(KIND)" = apko ] || { echo "$(IMAGE) is not an apko image" >&2; exit 2; }
	@apko lock $(DIR)/apko.yaml --arch $(ARCHS) --output $(DIR)/apko.lock.json --log-level warn
	@jq -r '.contents.packages[] | "  \(.architecture)\t\(.name) \(.version)"' $(DIR)/apko.lock.json

.PHONY: scan
scan: check ## Fail if the built IMAGE has a vulnerability at its image.yaml `scan` severity
	@level=$$(yq -r '.scan // ""' $(DIR)/image.yaml); \
	  [ -n "$$level" ] || { echo "$(IMAGE): no scan severity in image.yaml, skipped"; exit 0; }; \
	  [ -f $(OUT) ] || { echo "$(OUT) not found: run make build IMAGE=$(IMAGE) first" >&2; exit 2; }; \
	  grype oci-archive:$(OUT) --fail-on "$$level"

.PHONY: tool-pins
tool-pins: ## Print the pinned tool versions and checksums (CI evals this)
	@echo "APKO_VERSION=$(APKO_VERSION) APKO_SHA256=$(APKO_SHA256_LINUX_AMD64)"
	@echo "GRYPE_VERSION=$(GRYPE_VERSION) GRYPE_SHA256=$(GRYPE_SHA256_LINUX_AMD64)"

.PHONY: digest
digest: build ## Print the reference to pin: <registry>/<image>:<version>@sha256:...
	@echo "$(REF)@$$(tar -xOf $(OUT) index.json | jq -r '.manifests[0].digest')"

.PHONY: load
load: build ## Import IMAGE into every Kind node (test before a release)
	@# Streamed over stdin: /tmp in a Kind node is a tmpfs ctr cannot see. The
	@# kubelet resolves tag@digest by its repo@digest name, so tag that name too.
	@digest=$$(tar -xOf $(OUT) index.json | jq -r '.manifests[0].digest'); \
	for n in $$(kind get nodes --name $${CLUSTER_NAME:-homelab}); do \
	  docker exec -i $$n ctr -n k8s.io images import --all-platforms - < $(OUT) >/dev/null && \
	  docker exec $$n ctr -n k8s.io images tag --force $(REF) $(REGISTRY)/$(IMAGE)@$$digest >/dev/null && \
	  echo "  loaded into $$n ($(REF)@$$digest)"; \
	done

.PHONY: lint
lint: ## Check every image.yaml carries the contract fields
	@for d in images/*/; do n=$$(basename $$d); \
	  yq -e '.name and .description and (.platforms | length > 0) and (.reproducible != null)' $$d/image.yaml >/dev/null \
	    || { echo "images/$$n/image.yaml: missing name/description/platforms/reproducible" >&2; exit 1; }; \
	  [ "$$(yq -r .name $$d/image.yaml)" = "$$n" ] || { echo "images/$$n/image.yaml: name != directory" >&2; exit 1; }; \
	  case "$$(yq -r '.builder // "dockerfile"' $$d/image.yaml)" in \
	    dockerfile) [ -f $$d/Dockerfile ] || { echo "images/$$n: no Dockerfile" >&2; exit 1; };; \
	    apko) [ -f $$d/apko.yaml ] && [ -f $$d/apko.lock.json ] || { echo "images/$$n: builder apko needs apko.yaml and apko.lock.json" >&2; exit 1; };; \
	    *) echo "images/$$n/image.yaml: builder must be dockerfile or apko" >&2; exit 1;; \
	  esac; \
	done; echo "lint OK: $$(ls images | wc -l) image(s)"
