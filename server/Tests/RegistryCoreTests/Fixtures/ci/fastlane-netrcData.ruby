lane :swift_registry do
  ENV["REGISTRY_URL"] = 'https://registry.example.com'
  ENV["REGISTRY_AUTH_HOST"] = 'registry.example.com'
  sh(<<~'SCRIPT', log: false)
    set -eu
    set +x
    cd ..
    trap 'rm -f "$HOME/.netrc" "${netrc_file:-}"' EXIT
    swift package-registry set "$REGISTRY_URL"
    test -n "$SWIFTPM_NETRC_DATA"
    umask 077
    netrc_file=$(mktemp)
    printf '%s\n' "$SWIFTPM_NETRC_DATA" > "$netrc_file"
    chmod 600 "$netrc_file"
    mv -f "$netrc_file" "$HOME/.netrc"
    config="$HOME/.swiftpm/configuration/registries.json"
    mkdir -p "$(dirname "$config")"
    test -f "$config" || printf '%s\n' '{"authentication":{},"registries":{},"version":1}' > "$config"
    jq --arg host "$REGISTRY_AUTH_HOST" '.authentication[$host] = {"type": "token"}' "$config" > "$config.tmp"
    mv -f "$config.tmp" "$config"
    swift package --netrc resolve
    swiftregistry doctor
    swiftregistry mirror check --deny-public-host
  SCRIPT
end
