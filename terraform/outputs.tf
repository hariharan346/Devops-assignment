output "api_gateway_public_ip" {
  value       = aws_eip.gateway.public_ip
  description = "Public IP address of the API Gateway VM. Use this in your curl requests."
}

output "caller_worker_private_ip" {
  value       = aws_instance.caller_worker.private_ip
  description = "Private IP of the TypeScript caller worker VM."
}

output "inference_worker_private_ip" {
  value       = aws_instance.inference_worker.private_ip
  description = "Private IP of the Python inference worker VM."
}
