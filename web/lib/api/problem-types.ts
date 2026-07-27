/// 서버가 RFC 9457 `type` 으로 내려주는 문제 유형 URI.
///
/// 🔴 **서버의 `ReservedScope.problemType` 과 문자 단위로 같아야 한다.** 상태 코드만 보고
/// 분기하면 "일시적 서버 오류"로 뭉개져, 사용자가 **절대 통과할 수 없는 입력을 계속 재시도**하게
/// 된다(#322 리뷰 지적). 그래서 문자열이 아니라 `type` 으로 사유를 구별한다.
export const PROBLEM_TYPE_RESERVED_SCOPE =
  "https://swiftregistry.io/problems/reserved-scope";

/// `ApiError.body` 가 주어진 problem type 인지 판정한다(본문 형태를 가정하지 않는다).
export function isProblemType(body: unknown, type: string): boolean {
  return (
    typeof body === "object" &&
    body !== null &&
    "type" in body &&
    (body as { type?: unknown }).type === type
  );
}
