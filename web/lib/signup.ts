/** 운영은 `SIGNUP_ENABLED=true`일 때만 가입 화면을 연다(#544). 그 밖에는 `false`가 아니면 연다. 서버 판정과 같은 규칙이다. */
export function signupEnabled(env: { SIGNUP_ENABLED?: string; NODE_ENV?: string }): boolean {
  return env.NODE_ENV === "production" ? env.SIGNUP_ENABLED === "true" : env.SIGNUP_ENABLED !== "false";
}
