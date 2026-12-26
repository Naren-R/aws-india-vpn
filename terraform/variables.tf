variable "aws_region" {
  type        = string
  default     = "ap-south-1"
  description = "AWS region for the VPN server (Mumbai)"
}

variable "instance_type" {
  type        = string
  default     = "t3.micro"
  description = "EC2 instance type (t3.micro works well on the Free Plan)"
}

variable "tailscale_auth_key" {
  type        = string
  sensitive   = true
  description = "Reusable Tailscale auth key (tskey-auth-...)"
}