"use client";

import { ConfirmationDialog } from "./ConfirmationDialog";
import { Button } from "./Button";

const copy = {
  ko: { title: (name: string) => `${name} 조직으로 변경할까요?`, body: "저장하지 않은 변경사항이 사라집니다. 진행 중인 요청은 원래 조직에서 완료될 수 있습니다.", cancel: "계속 편집", discard: "변경사항을 버리고 이동" },
  en: { title: (name: string) => `Switch to ${name}?`, body: "Unsaved changes will be lost. Pending requests may still complete in the original organization.", cancel: "Keep editing", discard: "Discard changes and switch" },
  ja: { title: (name: string) => `${name} に切り替えますか？`, body: "未保存の変更は失われます。処理中のリクエストは元の組織で完了する場合があります。", cancel: "編集を続ける", discard: "変更を破棄して移動" },
};

export function OrganizationSwitchDialog({ locale, organizationName, onCancel, onConfirm }: {
  locale: string; organizationName: string; onCancel: () => void; onConfirm: () => void;
}) {
  const t = copy[locale as keyof typeof copy] ?? copy.ko;
  const title = t.title(organizationName);
  return <ConfirmationDialog label={title} onCancel={onCancel}>
    <h2 className="text-lg font-bold">{title}</h2>
    <p className="mt-3 text-sm leading-relaxed text-ink-2">{t.body}</p>
    <div className="mt-6 flex flex-wrap items-center gap-3">
      <button autoFocus type="button" onClick={onCancel} className="sr-control min-h-11 rounded-lg border border-line px-4 text-sm font-semibold">{t.cancel}</button>
      <Button type="button" onClick={onConfirm}>{t.discard}</Button>
    </div>
  </ConfirmationDialog>;
}
