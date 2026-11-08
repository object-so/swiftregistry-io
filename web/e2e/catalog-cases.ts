// Stable UI fixture IDs for #578; #600 can reuse the input contracts against its real source.
const all = ["mona.LinkedList", "acme.NetworkKit", "swiftlang.Collections"];
export const catalogCases = [
  { id: "CAT-001-default", query: "", input: "", expected: all },
  { id: "CAT-002-empty", query: "q=", input: "", expected: all },
  { id: "CAT-003-spaces", query: "q=++%20", input: "   ", expected: all },
  { id: "CAT-004-case-trim", query: "q=++NETWORKKIT++", input: "  NETWORKKIT  ", expected: ["acme.NetworkKit"] },
  { id: "CAT-005-description", query: "q=%EC%97%B0%EA%B2%B0", input: "연결", expected: ["mona.LinkedList"] },
  { id: "CAT-006-repeated-q", query: "q=LinkedList&q=NetworkKit", input: "LinkedList", expected: ["mona.LinkedList"] },
  { id: "CAT-007-empty-first-q", query: "q=&q=LinkedList", input: "", expected: all },
  { id: "CAT-008-scope-private-filter", query: "q=acme", input: "acme", expected: ["acme.NetworkKit"] },
  { id: "CAT-009-private-absent", query: "q=DesignTokens", input: "DesignTokens", expected: [] },
  { id: "CAT-010-no-result", query: "q=no-such-fixture-578", input: "no-such-fixture-578", expected: [] },
  { id: "CAT-011-zero-page", query: "page=0", input: "", expected: all },
  { id: "CAT-012-negative-page", query: "page=-9", input: "", expected: all },
  { id: "CAT-013-large-page", query: "page=99999999999999999999999999", input: "", expected: all },
  { id: "CAT-014-repeated-page", query: "page=2&page=1&q=LinkedList", input: "LinkedList", expected: ["mona.LinkedList"] },
  { id: "CAT-015-invalid-page", query: "page=not-a-page", input: "", expected: all },
  { id: "CAT-016-literal-markup", query: "q=%3Csvg%20onload%3Dalert(1)%3E", input: "<svg onload=alert(1)>", expected: [] },
] as const;
