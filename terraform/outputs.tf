output "vpn_public_ip" {
  description = "Indian Public IP of your EC2 VPN server"
  value       = aws_instance.vpn_server.public_ip
}

output "vpn_instance_id" {
  description = "EC2 Instance ID"
  value       = aws_instance.vpn_server.id
}