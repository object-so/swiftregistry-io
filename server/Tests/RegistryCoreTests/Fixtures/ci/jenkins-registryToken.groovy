pipeline {
    agent { label 'swift-registry' }
    options { disableConcurrentBuilds() }
    environment {
        REGISTRY_URL = 'https://registry.example.com:8443/api'
        REGISTRY_SCOPE = 'acme'
        REGISTRY_TENANT = 'my-org'
        PACKAGE_PATH = 'Packages/App'
        SIGNING_CERTIFICATE_PATH = 'certs/signer.der'
        SIGNING_KEY_PATH = 'certs/signer.key'
    }
    stages {
        stage('Swift registry') {
            when { branch 'main' }
            steps {
                withCredentials([string(credentialsId: 'SWIFTPM_REGISTRY_TOKEN', variable: 'SWIFTPM_REGISTRY_TOKEN')]) {
                    sh '''#!/bin/sh
                    set -eu
                    set +x
                    cd "$PACKAGE_PATH"
                    registry_credentials=$(mktemp -d)
                    trap 'rm -rf -- "$registry_credentials"' EXIT
                    swift package-registry set --scope "$REGISTRY_SCOPE" "$REGISTRY_URL"
                    test -n "$SWIFTPM_REGISTRY_TOKEN"
                    umask 077
                    shared_config="$HOME/.swiftpm/configuration"
                    if [ -n "${XDG_CONFIG_HOME:-}" ]; then shared_config="$XDG_CONFIG_HOME/swiftpm/configuration"; fi
                    if [ "$(uname -s)" = Darwin ] && [ -d "$HOME/Library/org.swift.swiftpm/configuration" ]; then shared_config="$HOME/Library/org.swift.swiftpm/configuration"; fi
                    for file in registries.json mirrors.json; do
                      if [ -e "$shared_config/$file" ] || [ -L "$shared_config/$file" ]; then
                        cp "$shared_config/$file" "$registry_credentials/$file"
                      fi
                    done
                    printf '%s' "$SWIFTPM_REGISTRY_TOKEN" | swiftregistry login --registry "$REGISTRY_URL" --token-stdin --netrc "$registry_credentials/netrc" --swiftpm-config "$registry_credentials/registries.json" > /dev/null
                    test -f "$SIGNING_CERTIFICATE_PATH"
                    test -r "$SIGNING_CERTIFICATE_PATH"
                    test -f "$SIGNING_KEY_PATH"
                    test -r "$SIGNING_KEY_PATH"
                    swift package --config-path "$registry_credentials" --netrc-file "$registry_credentials/netrc" --netrc --enable-signature-validation --resolver-signing-entity-checking strict resolve
                    swiftregistry doctor
                    swiftregistry mirror check --deny-public-host
                    '''
                }
            }
        }
    }
}
