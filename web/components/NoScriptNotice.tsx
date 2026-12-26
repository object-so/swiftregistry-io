// Never move invitation or recovery credentials out of the URL fragment for SSR.
export function NoScriptNotice({ locale }: { locale: string }) {
  const text = locale === "ko" ? "계속하려면 JavaScript를 켜고 원래 링크를 다시 여세요."
    : locale === "ja" ? "続行するには JavaScript を有効にし、元のリンクを開き直してください。"
    : "Enable JavaScript and reopen the original link to continue.";
  return <noscript><p className="mt-6 text-sm text-ink">{text}</p></noscript>;
}
