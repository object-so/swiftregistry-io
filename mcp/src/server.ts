import { Server } from "@modelcontextprotocol/sdk/server/index.js";
import { CallToolRequestSchema, ListToolsRequestSchema, type CallToolResult } from "@modelcontextprotocol/sdk/types.js";
import { Ajv2020, type ValidateFunction } from "ajv/dist/2020.js";
import { loadContracts, type ToolContract, type ToolName } from "./contracts.js";

/** 도구의 구현. 계약의 입력 스키마를 통과한 인자를 받고, 출력 스키마에 맞는 값을 돌려준다. */
export type ToolHandler = (input: Record<string, unknown>) => Promise<Record<string, unknown>>;

const failure = (text: string): CallToolResult => ({ isError: true, content: [{ type: "text", text }] });

/**
 * 스키마만으로는 적을 수 없는 «입력에 따른 출력의 형태». 도구가 요청과 다른 형태를 돌려주면 계약 위반이다.
 * package-info: 버전을 물었으면 그 릴리스를, 묻지 않았으면 버전 목록을 돌려준다.
 */
const matchesRequest: Partial<Record<ToolName, (input: Record<string, unknown>, output: Record<string, unknown>) => boolean>> = {
  "package-info": (input, output) =>
    input.version === undefined
      ? "versions" in output
      : (output.release as { version?: unknown } | undefined)?.version === input.version,
};

/**
 * 도구 9종을 계약대로 등록한 MCP 서버를 만든다. 입력은 부르기 전에, 출력은 돌려주기 전에 계약의 스키마로 검증한다.
 * 구현이 없는 도구는 목록에는 나오고, 부르면 «아직 구현되지 않았다»는 오류를 돌려준다.
 */
export function createServer(
  handlers: Partial<Record<ToolName, ToolHandler>> = {},
  contracts: ToolContract[] = loadContracts(),
): Server {
  // `format`(uri·uuid)은 설명으로만 둔다 — 실제 검증은 각 도구가 Core 와 같은 규칙으로 한다.
  const ajv = new Ajv2020({ allErrors: true, strict: true, validateFormats: false });
  const tools = new Map<string, { contract: ToolContract; input: ValidateFunction; output: ValidateFunction }>();
  for (const contract of contracts) {
    tools.set(contract.name, {
      contract,
      input: ajv.compile(contract.inputSchema),
      output: ajv.compile(contract.outputSchema),
    });
  }

  const server = new Server({ name: "swiftregistry", version: "0.12.0" }, { capabilities: { tools: {} } });

  server.setRequestHandler(ListToolsRequestSchema, async () => ({
    tools: contracts.map((contract) => ({
      name: contract.name,
      title: contract.title,
      description: contract.description,
      inputSchema: contract.inputSchema as { type: "object" },
      outputSchema: contract.outputSchema as { type: "object" },
      _meta: { "swiftregistry/mode": contract.mode, "swiftregistry/requiresToken": contract.requiresToken },
    })),
  }));

  server.setRequestHandler(CallToolRequestSchema, async (request): Promise<CallToolResult> => {
    const tool = tools.get(request.params.name);
    if (!tool) return failure(`Unknown tool: ${request.params.name}`);
    const input = request.params.arguments ?? {};
    if (!tool.input(input)) return failure(`Invalid input: ${ajv.errorsText(tool.input.errors)}`);
    const handler = handlers[tool.contract.name];
    if (!handler) return failure(`The tool ${tool.contract.name} is not implemented yet.`);
    const output = await handler(input);
    // 계약에 맞지 않는 출력은 구현의 결함이다 — 그대로 내보내지 않는다.
    if (!tool.output(output) || matchesRequest[tool.contract.name]?.(input, output) === false) {
      return failure(`The tool ${tool.contract.name} produced output that violates its contract.`);
    }
    return { content: [{ type: "text", text: JSON.stringify(output) }], structuredContent: output };
  });

  return server;
}
