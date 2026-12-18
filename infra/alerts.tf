resource "aws_cloudwatch_metric_alarm" "unhealthy_api" {
  alarm_name          = "${local.name}-api-no-healthy-targets"
  alarm_description   = "The internal API target group has no healthy targets."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HealthyHostCount"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = var.services_enabled ? "breaching" : "notBreaching"
  dimensions = {
    LoadBalancer = aws_lb.main.arn_suffix
    TargetGroup  = aws_lb_target_group.service["backend"].arn_suffix
  }
  alarm_actions = var.alert_topic_arn == null ? [] : [var.alert_topic_arn]
}
