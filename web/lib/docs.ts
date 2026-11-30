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

type SearchSection = { title: string; body: string; code?: string };
type SearchDocument = { title: string; sub: string; note: string } &
  ({ steps: readonly SearchSection[] } | { sections: readonly SearchSection[] });

export function searchDocs(documents: Record<DocTopic, SearchDocument>, query: string) {
  const normalize = (text: string) => text.normalize("NFKC").toLowerCase();
  const terms = normalize(query.trim()).split(/\s+/);
  if (!terms[0]) return [];
  const matches = (text: string) => {
    const normalized = normalize(text);
    return terms.every(term => normalized.includes(term));
  };

  return DOC_TOPICS.flatMap(topic => {
    const doc = documents[topic];
    const sections = "steps" in doc ? doc.steps : doc.sections;
    const results = sections.flatMap(({ title, body, code }, index) =>
      matches([doc.title, title, body, code].join(" "))
        ? [{ topic, document: doc.title, title, fragment: DOC_SECTION_IDS[topic][index] as string | undefined }]
        : [],
    );
    if (!results.length && matches([doc.title, doc.sub, doc.note].join(" "))) {
      results.push({ topic, document: doc.title, title: doc.title, fragment: undefined });
    }
    return results;
  });
}
