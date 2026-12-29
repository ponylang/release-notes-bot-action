ARG BUILDER=ghcr.io/ponylang/shared-docker-ci-standard-builder-with-libressl-4.3.3:nightly
FROM ${BUILDER} AS source

RUN apk list -I musl | grep -q '^musl-1\.2\.6-' \
    && apk list -I gcc | grep -q '^gcc-15\.2\.0-' \
    && /usr/local/bin/openssl version | grep -qx 'LibreSSL 4.3.3'

WORKDIR /src
COPY corral.json lock.json Makefile ./
RUN corral fetch
COPY release-notes-bot ./release-notes-bot

FROM source AS test
RUN make test

FROM source AS build
RUN make binary

FROM alpine:3.24

RUN apk add --no-cache ca-certificates
COPY LICENSE LICENSES/ /usr/share/licenses/release-notes-bot-action/
COPY --from=build /src/build/release-notes-bot /usr/local/bin/release-notes-bot

RUN /usr/local/bin/release-notes-bot --ponyhelp > /dev/null

ENTRYPOINT ["/usr/local/bin/release-notes-bot"]
