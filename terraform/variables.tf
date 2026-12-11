variable "region" {
  description = "AWS region. Brief mandates ap-southeast-1."
  type        = string
  default     = "ap-southeast-1"

  validation {
    condition     = var.region == "ap-southeast-1"
    error_message = "Brief requires ap-southeast-1."
  }
}

variable "project" {
  description = "Project name used as a name prefix on every resource."
  type        = string
  default     = "devops"
}

variable "owner" {
  description = "Your name, used for the state bucket suffix and the ECR repo."
  type        = string
  default     = "hisyam"

  validation {
    condition     = can(regex("^[a-z0-9-]{3,20}$", var.owner))
    error_message = "owner must be lowercase alphanumeric/hyphen, 3-20 chars (used in S3 bucket + ECR names)."
  }
}

# ---- Network (fixed by the brief's reference table) ----
variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/24"
}

variable "public_subnet" {
  description = "Public subnet CIDR + AZ offset (a = 0)."
  type = object({
    cidr     = string
    az_index = number
  })
  default = {
    cidr     = "10.0.0.0/25"
    az_index = 0
  }
}

variable "private_subnet" {
  description = "Private subnet CIDR + AZ offset."
  type = object({
    cidr     = string
    az_index = number
  })
  default = {
    cidr     = "10.0.0.128/25"
    az_index = 0
  }
}

# ---- Compute (fixed private IPs from the brief) ----
variable "web_private_ip" {
  type    = string
  default = "10.0.0.5"
}

variable "controller_private_ip" {
  type    = string
  default = "10.0.0.135"
}

variable "monitoring_private_ip" {
  type    = string
  default = "10.0.0.136"
}

variable "instance_type" {
  description = "Instance type. t4g.* is arm64, matching the arm64 AL2023 AMI filter in compute.tf."
  type        = string
  default     = "t4g.micro"
}

variable "ami_id" {
  description = "Optional AMI override. Empty = latest Amazon Linux 2023 in var.region."
  type        = string
  default     = ""
}

# ---- Access ----
variable "admin_cidr" {
  description = "Your public IP in CIDR form. Brief says SSH from VPC only, so this is only used by the optional SSM-free fallback (see notes in README)."
  type        = string
  default     = ""
}

variable "allow_ssh_from_vpc" {
  description = "Brief default: port 22 open from the VPC CIDR. Set false for the +3% bonus (SSM only)."
  type        = bool
  default     = true
}

# ---- Naming ----
variable "ecr_repo_name" {
  description = "ECR repository. Brief: devops-bootcamp/final-project-<nama>"
  type        = string
  default     = "devops-bootcamp/final-project-hisyam"
}
