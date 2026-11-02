variable "region" {
  description = "성장 스택의 고정 AWS 리전."
  type        = string
  default     = "ap-northeast-2"

  validation {
    condition     = var.region == "ap-northeast-2"
    error_message = "성장 스택은 ap-northeast-2만 사용합니다."
  }
}
