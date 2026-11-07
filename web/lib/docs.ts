export const DOC_TOPICS = ["basics", "quickstart", "migration", "xcode", "ci", "troubleshooting", "api", "setup"] as const;
export type DocTopic = (typeof DOC_TOPICS)[number];

// Fragment IDs stay the same across translations and copy revisions.
export const DOC_SECTION_IDS = {
  basics: ["standard", "immutable-releases", "package-identity", "resolution"],
  quickstart: ["configure-registry", "declare-dependency", "resolve"],
  migration: ["configure-registry", "map-identities", "verify"],
  xcode: ["configure-workspace", "reference-dependency"],
  ci: ["configure-registry", "credentials", "resolve"],
  troubleshooting: ["macos-credentials", "tools-version", "transport-security", "resolved-file"],
  api: ["list-releases", "release-metadata", "manifest", "source-archive", "identifiers", "publish"],
  setup: ["automatic-setup", "xcode-setup"],
} as const;
