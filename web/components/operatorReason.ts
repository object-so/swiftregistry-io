export function validOperatorReason(value: string) {
  const reason = value.trim();
  return reason.length > 0 && new TextEncoder().encode(reason).length <= 500 && !/\p{Cc}/u.test(value);
}
