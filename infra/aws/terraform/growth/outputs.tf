output "architecture" {
  description = "미배포 설계 목록. 실제 리소스 ID나 엔드포인트가 아닙니다."
  value = {
    region     = var.region
    components = local.components
  }
}
