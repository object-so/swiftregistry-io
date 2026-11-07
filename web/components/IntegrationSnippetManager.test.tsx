import { selectOption } from "../test/select-option";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { IntegrationSnippetManager } from "./IntegrationSnippetManager";

const { post } = vi.hoisted(() => ({ post: vi.fn() }));
vi.mock("@/lib/api/client", () => ({ createManagementClient: () => ({ POST: post }) }));
const assign = vi.fn();
Object.defineProperty(window, "location", { value: { assign }, writable: true });
const writeText = vi.fn();
const body =
  "swiftregistry mirror check --deny-public-host\n$SWIFTPM_REGISTRY_TOKEN\n$SWIFTPM_NETRC_DATA\nswift package --signing-certificate-path cert.pem\n<script>literal</script>\n";
const snippets = [
  {
    fileName: "ci.yml",
    format: "yaml",
    body,
    caveats: [
      {
        code: "gitlab.variables",
        message: "원문 SWIFTPM_REGISTRY_TOKEN",
        parameters: { secret: "SWIFTPM_REGISTRY_TOKEN" },
      },
    ],
  },
  {
    fileName: "setup.sh",
    format: "sh",
    body: "echo setup",
    caveats: [{ code: "future.unknown", message: "번역이 없는 원문", parameters: {} }],
  },
];
const t = getDictionary("en").integrationSnippets;
function mount(locale = "en") {
  const d = getDictionary(locale);
  render(<IntegrationSnippetManager locale={locale} labels={d.integrationSnippets} copyLabels={d.codeBlock} />);
}
function generate() {
  fireEvent.click(screen.getByRole("button", { name: t.generate }));
}
beforeEach(() => {
  vi.clearAllMocks();
  writeText.mockResolvedValue(undefined);
  Object.defineProperty(navigator, "clipboard", { configurable: true, value: { writeText } });
  post.mockResolvedValue({ data: { snippets }, response: { ok: true, status: 200 } });
});
afterEach(cleanup);

describe("integration snippets", () => {
  it.each(["gitHubActions", "ghes", "jenkins", "gitLabCI", "bitrise", "fastlane", "xcodeCloud"] as const)(
    "sends selected platform %s and authentication reference",
    async (platform) => {
      mount();
      selectOption(screen.getByLabelText(t.platform), t.platforms[platform]);
      selectOption(screen.getByLabelText(t.authMode), "SWIFTPM_NETRC_DATA");
      fireEvent.change(screen.getByLabelText(t.fields.registryURL), {
        target: { value: "https://registry.example.com" },
      });
      fireEvent.change(screen.getByLabelText(t.fields.scope), { target: { value: "acme" } });
      // Xcode Cloud 는 패키지 경로 대신 프로젝트 디렉터리를 받는다(비우면 저장소 루트라 보내지 않는다).
      const xcode = platform === "xcodeCloud";
      if (!xcode) {
        fireEvent.change(screen.getByLabelText(t.fields.packagePath), { target: { value: "Packages/Kit" } });
      }
      generate();
      await waitFor(() =>
        expect(post).toHaveBeenCalledWith("/api/integrations/snippets", {
          body: {
            platform,
            authMode: "netrcData",
            registryURL: "https://registry.example.com",
            scope: "acme",
            packagePath: xcode ? undefined : "Packages/Kit",
            xcodeProjectPath: undefined,
            signing: { certificatePath: undefined, keyPath: undefined, verificationEnabled: false },
          },
        }),
      );
    },
  );
  it("uses registryToken by default and passes invalid input to server validation", async () => {
    mount();
    fireEvent.change(screen.getByLabelText(t.fields.registryURL), { target: { value: "invalid URL" } });
    fireEvent.change(screen.getByLabelText(t.fields.certificatePath), { target: { value: "cert.pem" } });
    fireEvent.click(screen.getByLabelText(t.verification));
    generate();
    await waitFor(() =>
      expect(post).toHaveBeenCalledWith("/api/integrations/snippets", {
        body: expect.objectContaining({
          authMode: "registryToken",
          registryURL: "invalid URL",
          signing: { certificatePath: "cert.pem", keyPath: undefined, verificationEnabled: true },
        }),
      }),
    );
  });
  it.each(locales)("renders files, literal body, and equally prominent caveats in %s", async (locale) => {
    mount(locale);
    fireEvent.click(screen.getByRole("button", { name: getDictionary(locale).integrationSnippets.generate }));
    expect(await screen.findByRole("heading", { name: "ci.yml" })).toBeInTheDocument();
    expect(screen.getByRole("heading", { name: "setup.sh" })).toBeInTheDocument();
    const preview = screen.getByRole("region", { name: "ci.yml (yaml)" });
    expect(preview.textContent).toBe(body);
    expect(preview.querySelector("script")).toBeNull();
    // 아는 코드는 그 로케일의 문구에 서버가 준 값을 넣어 보여 주고, 모르는 코드는 서버의 원문을 그대로 보여 준다.
    const translated = getDictionary(locale).integrationSnippets.caveatMessages["gitlab.variables"];
    expect(screen.getByText(translated.replace("{secret}", "SWIFTPM_REGISTRY_TOKEN"))).toBeVisible();
    expect(screen.queryByText("원문 SWIFTPM_REGISTRY_TOKEN")).toBeNull();
    expect(screen.getByText("번역이 없는 원문")).toBeVisible();
    for (const line of body.split("\n").slice(0, 4)) {
      expect(screen.getByText(line)).toHaveClass("text-accent-ink", "font-semibold");
    }
  });
  it.each(locales)("shows the localized message for the 422 input identifier in %s", async (locale) => {
    const labels = getDictionary(locale).integrationSnippets;
    post.mockResolvedValue({
      error: { type: "urn:swiftregistry:problem:ci-snippet:signingPair", detail: "한국어 원문" },
      response: { ok: false, status: 422 },
    });
    mount(locale);
    fireEvent.click(screen.getByRole("button", { name: labels.generate }));
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.invalid.signingPair);
    cleanup();
    // 모르는 식별자는 서버의 원문 대신 그 로케일의 일반 문구로 보여 준다.
    post.mockResolvedValue({
      error: { type: "about:blank", detail: "한국어 원문" },
      response: { ok: false, status: 422 },
    });
    mount(locale);
    fireEvent.click(screen.getByRole("button", { name: labels.generate }));
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.error);
  });
  it("disables and clears subject check for Xcode Cloud and shows only its project field", async () => {
    mount();
    expect(screen.queryByLabelText(t.fields.xcodeProjectPath)).not.toBeInTheDocument();
    fireEvent.click(screen.getByLabelText(t.verification));
    selectOption(screen.getByLabelText(t.platform), t.platforms.xcodeCloud);
    expect(screen.getByLabelText(t.verification)).toBeDisabled();
    expect(screen.getByLabelText(t.verification)).not.toBeChecked();
    expect(screen.getByText(t.xcodeReason)).toBeVisible();
    // Xcode Cloud 는 패키지 경로를 쓰지 않으므로 그 입력란을 보여 주지도, 보내지도 않는다.
    expect(screen.queryByLabelText(t.fields.packagePath)).not.toBeInTheDocument();
    fireEvent.change(screen.getByLabelText(t.fields.xcodeProjectPath), { target: { value: "App" } });
    generate();
    await waitFor(() =>
      expect(post).toHaveBeenCalledWith("/api/integrations/snippets", {
        body: expect.objectContaining({
          xcodeProjectPath: "App",
          packagePath: undefined,
          signing: expect.objectContaining({ verificationEnabled: false }),
        }),
      }),
    );
    // A recorded request does not mean the async form has finished.
    await waitFor(() => expect(screen.getByLabelText(t.platform)).toBeEnabled());
    selectOption(screen.getByLabelText(t.platform), t.platforms.jenkins);
    expect(screen.getByLabelText(t.verification)).not.toBeDisabled();
    expect(screen.queryByLabelText(t.fields.xcodeProjectPath)).not.toBeInTheDocument();
    expect(screen.getByLabelText(t.fields.packagePath)).toBeInTheDocument();
    expect(screen.queryByRole("heading", { name: "ci.yml" })).not.toBeInTheDocument();
  });
  it("copies exact server body and reports clipboard failure", async () => {
    mount();
    generate();
    await screen.findByRole("heading", { name: "ci.yml" });
    fireEvent.click(screen.getAllByRole("button", { name: getDictionary("en").codeBlock.copy })[0]);
    expect(await screen.findByRole("button", { name: getDictionary("en").codeBlock.copied })).toBeInTheDocument();
    expect(writeText).toHaveBeenCalledWith(body);
    writeText.mockRejectedValueOnce(new Error("denied"));
    fireEvent.click(screen.getByRole("button", { name: getDictionary("en").codeBlock.copy }));
    expect(await screen.findByRole("button", { name: getDictionary("en").codeBlock.failed })).toBeInTheDocument();
  });
  it("shows pending and network error states", async () => {
    let reject!: (reason: Error) => void;
    post.mockReturnValue(
      new Promise((_resolve, rejectRequest) => {
        reject = rejectRequest;
      }),
    );
    mount();
    generate();
    expect(screen.getByRole("status")).toHaveTextContent(t.loading);
    expect(screen.getByLabelText(t.platform)).toBeDisabled();
    reject(new Error("network"));
    expect(await screen.findByRole("alert")).toHaveTextContent(t.error);
    expect(screen.getByLabelText(t.platform)).not.toBeDisabled();
  });
  it("redirects expired sessions to locale login", async () => {
    post.mockResolvedValue({ response: { ok: false, status: 401 } });
    mount();
    generate();
    await waitFor(() => expect(assign).toHaveBeenCalledWith("/en/login"));
  });
});
