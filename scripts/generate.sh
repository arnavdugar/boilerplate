#!/bin/sh

set -eu

go generate ./...
pnpm --filter app-web generate:api
