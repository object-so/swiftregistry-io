pipeline {
    agent { label 'swift-registry' }
    options { disableConcurrentBuilds() }
    environment {
        REGISTRY_URL = 'https://registry.example.com'
        REGISTRY_AUTH_HOST = 'registry.example.com'
    }
    stages {
        stage('Swift registry') {
            when { branch 'main' }
            steps {
                withCredentials([string(credentialsId: 'SWIFTPM_NETRC_DATA', variable: 'SWIFTPM_NETRC_DATA')]) {
                    sh '''#!/bin/sh
                    set -eu
                    set +x
                    registry_credentials=$(mktemp -d)
                    trap 'rm -rf -- "$registry_credentials"' EXIT
                    swift package-registry set "$REGISTRY_URL"
                    test -n "$SWIFTPM_NETRC_DATA"
                    umask 077
                    shared_config="$HOME/.swiftpm/configuration"
                    if [ -n "${XDG_CONFIG_HOME:-}" ]; then shared_config="$XDG_CONFIG_HOME/swiftpm/configuration"; fi
                    if [ "$(uname -s)" = Darwin ] && [ -d "$HOME/Library/org.swift.swiftpm/configuration" ]; then shared_config="$HOME/Library/org.swift.swiftpm/configuration"; fi
                    for file in registries.json mirrors.json; do
                      if [ -e "$shared_config/$file" ] || [ -L "$shared_config/$file" ]; then
                        cp "$shared_config/$file" "$registry_credentials/$file"
                      fi
                    done
                    netrc_file="$registry_credentials/netrc.tmp"
                    printf '%s\\n' "$SWIFTPM_NETRC_DATA" > "$netrc_file"
                    chmod 600 "$netrc_file"
                    mv -f "$netrc_file" "$registry_credentials/netrc"
                    config="$registry_credentials/registries.json"
                    mkdir -p "$(dirname "$config")"
                    test -f "$config" || printf '%s\\n' '{"authentication":{},"registries":{},"version":1}' > "$config"
                    jq --arg host "$REGISTRY_AUTH_HOST" '.authentication[$host] = {"type": "token"}' "$config" > "$config.tmp"
                    mv -f "$config.tmp" "$config"
                    swift package --config-path "$registry_credentials" --netrc-file "$registry_credentials/netrc" --netrc resolve
                    swiftregistry doctor
                    swiftregistry mirror check --deny-public-host
                    '''
                }
            }
        }
    }
}
