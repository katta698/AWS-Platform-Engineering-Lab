output "stream_name" {
  description = "Kinesis stream the producer writes to."
  value       = aws_kinesis_stream.events.name
}

output "delivery_stream_name" {
  description = "Firehose stream, and the CloudWatch DeliveryStreamName dimension."
  value       = aws_kinesis_firehose_delivery_stream.events.name
}

output "bucket" {
  description = "Holds delivered/ and processing-failed/ side by side."
  value       = aws_s3_bucket.lake.id
}

output "transform_function" {
  description = "Function whose TRANSFORM_MODE is flipped between measurements."
  value       = aws_lambda_function.transform.function_name
}

output "alarm_name" {
  description = "The gap alarm. AWS publishes no metric for diverted records."
  value       = aws_cloudwatch_metric_alarm.records_diverted.alarm_name
}

output "athena_workgroup" {
  description = "Workgroup for querying delivered/."
  value       = aws_athena_workgroup.lab.name
}
