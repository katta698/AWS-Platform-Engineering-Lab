output "source_volume_id" {
  description = "The volume the clone and the snapshot are both taken from"
  value       = aws_ebs_volume.source.id
}

output "instance_id" {
  description = "Reader, reachable through Session Manager"
  value       = aws_instance.reader.id
}

output "availability_zone" {
  description = "A clone can only ever land here; a snapshot restore can choose"
  value       = aws_ebs_volume.source.availability_zone
}

output "payload_gib" {
  description = "Size of the payload to write, for the measurement commands"
  value       = var.payload_gib
}
