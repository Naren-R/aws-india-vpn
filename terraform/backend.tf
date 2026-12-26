terraform {
  backend "s3" {
    bucket       = "my-india-vpn-tfstate-2026-kian"
    key          = "india-vpn/terraform.tfstate"
    region       = "ap-south-1"
    use_lockfile = true
    encrypt      = true
  }
}