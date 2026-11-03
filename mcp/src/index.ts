#!/usr/bin/env node
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { createServer } from "./server.js";
import { importRequest, packageInfo } from "./tools/api.js";
import { analyzeGraph, ciSnippet, noGithubCheck, signingDoctor } from "./tools/cli.js";
import { generateMirrors, generateRegistries, setupInstructions } from "./tools/config.js";

// stdout 은 MCP 프로토콜 전용이다. 사람에게 보이는 메시지는 stderr 로만 낸다.
await createServer({
  "setup-instructions": setupInstructions,
  "generate-registries": generateRegistries,
  "generate-mirrors": generateMirrors,
  "ci-snippet": ciSnippet(),
  "no-github-check": noGithubCheck(),
  "analyze-graph": analyzeGraph(),
  "signing-doctor": signingDoctor(),
  "package-info": packageInfo(),
  "import-request": importRequest(),
}).connect(new StdioServerTransport());
console.error("swiftregistry MCP server is running on stdio.");
