import { Server } from "@modelcontextprotocol/sdk/server/index.js";
import { CallToolRequestSchema, ListToolsRequestSchema, type CallToolResult } from "@modelcontextprotocol/sdk/types.js";
import { Ajv2020, type ValidateFunction } from "ajv/dist/2020.js";
import { loadContracts, type ToolContract, type ToolName } from "./contracts.js";

/** 도구의 구현. 계약의 입력 스키마를 통과한 인자를 받고, 출력 스키마에 맞는 값을 돌려준다. */
export type ToolHandler = (input: Record<string, unknown>) => Promise<Record<string, unknown>>;

const failure = (text: string): CallToolResult => ({ isError: true, content: [{ type: "text", text }] });

/**
 * 도구 9종을 계약대로 등록한 MCP 서버를 만든다. 입력은 부르기 전에, 출력은 돌려주기 전에 계약의 스키마로 검증한다.
 * 구현이 없는 도구는 목록에는 나오고, 부르면 «아직 구현되지 않았다»는 오류를 돌려준다.
 *
 * 여기서 보는 것은 **형태**(스키마)뿐이다. 출력이 요청과 맞는지(물은 패키지·버전·조직인지), 값들이 서로 맞는지
 * (통과 여부와 위반 수)는 스키마로 적을 수 없고 도구마다 다르므로, 각 도구의 구현이 보장하고 그 도구의 테스트가
 * 확인한다(#100, #101).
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

  const server = new Server({ name: "swiftregistry", version: "0.14.1" }, { capabilities: { tools: {} } });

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
    // 도구의 실패(닿지 않는 레지스트리, 거절된 요청 등)는 프로토콜 오류가 아니라 도구 오류로 돌려준다 —
    // 그래야 클라이언트가 내용을 읽고 고칠 수 있다. 메시지에 시크릿을 넣지 않는 것은 도구 구현의 책임이다.
    let output: Record<string, unknown>;
    try {
      output = await handler(input);
    } catch (error) {
      return failure(`The tool ${tool.contract.name} failed: ${error instanceof Error ? error.message : String(error)}`);
    }
    // 계약에 맞지 않는 출력은 구현의 결함이다 — 그대로 내보내지 않는다.
    if (!tool.output(output)) return failure(`The tool ${tool.contract.name} produced output that violates its contract.`);
    return { content: [{ type: "text", text: JSON.stringify(output) }], structuredContent: output };
  });

  return server;
}
