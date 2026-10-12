#!/bin/sh
set -eu
cd "$CI_PRIMARY_REPOSITORY_PATH"
swiftregistry doctor
swiftregistry mirror check --deny-public-host
