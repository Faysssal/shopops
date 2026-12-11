# Step 6: CloudWatch Alarm (>75% EKS Node CPU) -> SNS -> Python Lambda (LabRole) -> DynamoDB + S3
# Note: S3 bucket 'shopops-incidents-fay13' is managed via AWS CLI to avoid Learner Lab SCP block on GetObjectLockConfiguration.

locals {
  incidents_bucket_name = "shopops-incidents-fay13"
}

resource "aws_sns_topic" "alerts" {
  name = "shopops-alerts"
}

data "archive_file" "remediation_zip" {
  type        = "zip"
  source_file = "${path.module}/../lambda/remediation.py"
  output_path = "${path.module}/remediation.zip"
}

resource "aws_lambda_function" "remediation" {
  function_name    = "shopops-incident-remediation"
  role             = data.aws_iam_role.lab_role.arn
  handler          = "remediation.lambda_handler"
  runtime          = "python3.12"
  filename         = data.archive_file.remediation_zip.output_path
  source_code_hash = data.archive_file.remediation_zip.output_base64sha256
  timeout          = 30

  environment {
    variables = {
      DYNAMODB_TABLE = aws_dynamodb_table.incidents.name
      S3_BUCKET      = local.incidents_bucket_name
    }
  }
}

resource "aws_lambda_permission" "allow_sns" {
  statement_id  = "AllowExecutionFromSNS"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.remediation.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.alerts.arn
}

resource "aws_sns_topic_subscription" "lambda" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.remediation.arn
}

resource "aws_cloudwatch_metric_alarm" "eks_node_cpu_high" {
  alarm_name          = "shopops-eks-node-high-cpu"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 300
  statistic           = "Average"
  threshold           = 75
  alarm_description   = "Triggers when ShopOps EKS worker node average CPU exceeds 75%"
  treat_missing_data  = "notBreaching"

  dimensions = {
    AutoScalingGroupName = aws_eks_node_group.workers.resources[0].autoscaling_groups[0].name
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_dashboard" "shopops" {
  dashboard_name = "ShopOps-Observability"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "EKS Worker Nodes CPU Utilization (%)"
          region = "us-east-1"
          stat   = "Average"
          period = 300
          metrics = [
            ["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", aws_eks_node_group.workers.resources[0].autoscaling_groups[0].name]
          ]
          yAxis = {
            left = {
              min = 0
              max = 100
            }
          }
          annotations = {
            horizontal = [
              {
                label = "Alarm Threshold (75%)"
                value = 75
                color = "#d62728"
              }
            ]
          }
        }
      },
      {
        type   = "alarm"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "CloudWatch Alarm Status"
          alarms = [aws_cloudwatch_metric_alarm.eks_node_cpu_high.arn]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 6
        width  = 12
        height = 6
        properties = {
          title  = "SNS Alert Topic (shopops-alerts)"
          region = "us-east-1"
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/SNS", "NumberOfMessagesPublished", "TopicName", aws_sns_topic.alerts.name],
            [".", "NumberOfNotificationsDelivered", ".", "."],
            [".", "NumberOfNotificationsFailed", ".", "."]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 6
        width  = 12
        height = 6
        properties = {
          title  = "Lambda Remediation (shopops-incident-remediation)"
          region = "us-east-1"
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", aws_lambda_function.remediation.function_name],
            [".", "Errors", ".", "."],
            [".", "Duration", ".", ".", { stat = "Average", yAxis = "right" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 12
        width  = 12
        height = 6
        properties = {
          title  = "DynamoDB Incident Writes (shopops-incidents)"
          region = "us-east-1"
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/DynamoDB", "ConsumedWriteCapacityUnits", "TableName", aws_dynamodb_table.incidents.name],
            [".", "SuccessfulRequestLatency", ".", ".", "Operation", "PutItem", { stat = "Average", yAxis = "right" }]
          ]
        }
      },
      {
        type   = "text"
        x      = 12
        y      = 12
        width  = 12
        height = 6
        properties = {
          markdown = "## ShopOps Step 6 — Serverless Remediation\n\n| Stage | AWS Resource |\n| :--- | :--- |\n| **Trigger** | CloudWatch Alarm `shopops-eks-node-high-cpu` (CPU > 75%) |\n| **Notification** | SNS Topic `shopops-alerts` |\n| **Remediation** | Python 3.12 Lambda `shopops-incident-remediation` (`LabRole`) |\n| **Incident Log** | DynamoDB Table `shopops-incidents` (On-Demand) |\n| **JSON Archive** | S3 Bucket `s3://shopops-incidents-fay13/incidents/` |"
        }
      }
    ]
  })
}

output "incidents_s3_bucket" {
  value = local.incidents_bucket_name
}

output "sns_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "remediation_lambda_name" {
  value = aws_lambda_function.remediation.function_name
}

output "cloudwatch_alarm_name" {
  value = aws_cloudwatch_metric_alarm.eks_node_cpu_high.alarm_name
}

output "cloudwatch_dashboard_url" {
  value = "https://us-east-1.console.aws.amazon.com/cloudwatch/home?region=us-east-1#dashboards:name=${aws_cloudwatch_dashboard.shopops.dashboard_name}"
}
