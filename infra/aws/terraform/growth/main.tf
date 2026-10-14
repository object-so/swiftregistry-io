# 설계 목록만 표현한다. provider/resource/backend는 구현·승인 후 별도 PR로 추가한다.
locals {
  components = {
    database      = "Amazon RDS for PostgreSQL"
    compute       = "Amazon ECS on AWS Fargate"
    cache         = "Amazon ElastiCache"
    queue         = "Amazon SQS"
    ingress       = "Application Load Balancer"
    firewall      = "AWS WAF"
    observability = "Amazon CloudWatch"
  }
}
