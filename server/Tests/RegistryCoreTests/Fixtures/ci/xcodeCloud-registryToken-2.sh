#!/bin/sh
PACKAGE_PATH='Packages/App'
export PACKAGE_PATH
set -eu
cd "$CI_PRIMARY_REPOSITORY_PATH"
cd "$PACKAGE_PATH"
swiftregistry doctor
swiftregistry mirror check --deny-public-host
