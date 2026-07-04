import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import ContactSalesPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await ContactSalesPage({ params: Promise.resolve({ locale }) }));
}

// 폼 백엔드가 없어 입력 필드 대신 실제 mailto CTA 하나로 문의를 받는다(enterprise와 동일 상수).
const SALES_MAILTO = "mailto:root@object.so?subject=Swift%20Registry%20Enterprise";

describe("ContactSalesPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale).contactSales;
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.csTitle }),
    ).toBeInTheDocument();
    // 최소 하나의 가치 제안 불릿.
    expect(screen.getByText(t.csPoints[0])).toBeInTheDocument();
    // 문의 CTA — 접근 가능한 이름(csSubmit) + 실제 mailto href(죽은 컨트롤 없음).
    const cta = screen.getByRole("link", { name: t.csSubmit });
    expect(cta).toHaveAttribute("href", SALES_MAILTO);
  });
});
