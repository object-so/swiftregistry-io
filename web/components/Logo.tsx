import Image from "next/image";

/// 승인된 Swift·Registry 심볼. iconOnly도 브랜드 이름을 전달한다.
export function Logo({ iconOnly = false }: { iconOnly?: boolean } = {}) {
  return (
    <span className="inline-flex shrink-0 items-center gap-2 whitespace-nowrap">
      <Image
        src="/brand/swift-registry-symbol.png"
        alt={iconOnly ? "Swift Registry" : ""}
        width={28}
        height={28}
        unoptimized
        className="size-7 shrink-0 object-contain"
      />
      {iconOnly ? null : (
        <span className="text-base font-extrabold tracking-tight text-ink sm:text-md">
          Swift Registry<span className="text-accent">.</span>
        </span>
      )}
    </span>
  );
}
