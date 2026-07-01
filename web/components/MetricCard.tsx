import { Card } from "./Card";

const DELTA_CLASS = {
  up: "text-success",
  down: "text-error",
  flat: "text-ink-3",
} as const;

export type MetricDelta = {
  /** 부호 포함 표시값(예: "+8.4%", "-3") — 부호가 방향의 의미론을 함께 전달한다. */
  value: string;
  direction: keyof typeof DELTA_CLASS;
};

/// 메트릭 카드 — 라벨·값(+단위)·증감. 수치는 tabular figures로 정렬(Object DS --feature-tnum).
export function MetricCard({
  label,
  value,
  unit,
  delta,
  className = "",
}: {
  label: string;
  value: string;
  unit?: string;
  delta?: MetricDelta;
  className?: string;
}) {
  return (
    <Card className={className}>
      <p className="text-xs font-medium text-ink-2">{label}</p>
      <p className="mt-2 flex items-baseline gap-2">
        <span className="text-2xl font-bold tracking-snug text-ink tabular-nums">
          {value}
        </span>
        {unit ? <span className="text-sm text-ink-3">{unit}</span> : null}
        {delta ? (
          <span
            className={`text-xs font-semibold tabular-nums ${DELTA_CLASS[delta.direction]}`}
          >
            {delta.value}
          </span>
        ) : null}
      </p>
    </Card>
  );
}
