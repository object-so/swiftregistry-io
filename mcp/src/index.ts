#!/usr/bin/env node
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { createServer } from "./server.js";
import { ciSnippet, noGithubCheck } from "./tools/cli.js";
import { generateMirrors, generateRegistries, setupInstructions } from "./tools/config.js";

// stdout 은 MCP 프로토콜 전용이다. 사람에게 보이는 메시지는 stderr 로만 낸다.
await createServer({
  "setup-instructions": setupInstructions,
  "generate-registries": generateRegistries,
  "generate-mirrors": generateMirrors,
  "ci-snippet": ciSnippet(),
  "no-github-check": noGithubCheck(),
}).connect(new StdioServerTransport());
console.error("swiftregistry MCP server is running on stdio.");
