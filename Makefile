IMAGE := ghcr.io/ponylang/release-notes-bot-action
NIGHTLY_IMAGE := ghcr.io/ponylang/nightly/release-notes-bot-action
tag ?= $(shell cat VERSION)
DOCKER_BUILD_ARGS ?=
PONYC_FLAGS := -Dlibressl --static
RELEASE_DIR := build/release
LINUX_ARCHIVE := $(RELEASE_DIR)/release-notes-bot-action-x86-64-unknown-linux.tar.gz

ifeq ($(shell uname -m),x86_64)
PONYC_FLAGS += --cpu x86-64
endif

all: build

build:
	docker build --pull $(DOCKER_BUILD_ARGS) -t "$(IMAGE):$(tag)" .

test-image:
	docker build --pull $(DOCKER_BUILD_ARGS) --target test .

package-linux: build
	test "$$(docker image inspect --format '{{ .Os }}/{{ .Architecture }}' "$(IMAGE):$(tag)")" = linux/amd64
	mkdir -p "$(RELEASE_DIR)/$(tag)/LICENSES"
	container=$$(docker create "$(IMAGE):$(tag)") && \
	  trap 'docker rm "$$container" >/dev/null' EXIT && \
	  docker cp "$$container:/usr/local/bin/release-notes-bot" "$(RELEASE_DIR)/$(tag)/release-notes-bot"
	headers=$$(readelf -l "$(RELEASE_DIR)/$(tag)/release-notes-bot") && \
	  ! printf '%s\n' "$$headers" | grep -q 'INTERP'
	"$(RELEASE_DIR)/$(tag)/release-notes-bot" --ponyhelp >/dev/null
	cp LICENSE "$(RELEASE_DIR)/$(tag)/LICENSE"
	cp -R LICENSES/. "$(RELEASE_DIR)/$(tag)/LICENSES/"
	tar -C "$(RELEASE_DIR)" -czf "$(LINUX_ARCHIVE)" "$(tag)/release-notes-bot" "$(tag)/LICENSE" "$(tag)/LICENSES"
	digest=$$(sha512sum "$(LINUX_ARCHIVE)") && \
	  printf '%s\n' "$${digest%% *}" > "$(LINUX_ARCHIVE).sha512"

push: build
	docker tag "$(IMAGE):$(tag)" "$(IMAGE):latest"
	docker push "$(IMAGE):$(tag)"
	docker push "$(IMAGE):latest"

push-nightly: nightly_tag := $(shell date -u +%Y%m%d)
push-nightly:
	$(MAKE) build IMAGE="$(NIGHTLY_IMAGE)" tag="$(nightly_tag)"
	docker push "$(NIGHTLY_IMAGE):$(nightly_tag)"

deps:
	corral fetch

binary: deps
	corral run -- ponyc $(PONYC_FLAGS) -o build release-notes-bot

test: deps
	corral run -- ponyc --debug $(PONYC_FLAGS) -Dnotes_tests -o build/test release-notes-bot
	build/test/release-notes-bot --sequential

lint: deps
	corral run -- pony-lint release-notes-bot

.PHONY: all build push push-nightly deps binary test lint test-image package-linux

.PHONY: integration
integration: package-linux
	docker build -f tests/Dockerfile -t release-notes-bot-integration .
	docker run --rm --network none \
	  --add-host api.github.com:127.0.0.1 --add-host github.com:127.0.0.1 \
	  -v "$(CURDIR)/$(RELEASE_DIR)/$(tag)/release-notes-bot:/usr/local/bin/release-notes-bot:ro" \
	  release-notes-bot-integration
