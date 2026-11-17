terraform {
  # Phase 0 (terraform/backend) created this bucket. Keep the name in sync.
  backend "s3" {
    bucket       = "devops-bootcamp-terraform-hisyam"
    key          = "final-project/terraform.tfstate"
    region       = "ap-southeast-1"
    encrypt      = true
    use_lockfile = true
  }
}
