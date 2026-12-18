variable "region" {
  type    = string
  default = "us-east-1"
}

variable "environment" {
  type = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "Use dev or prod."
  }
}

variable "vpc_cidr" {
  type = string
  validation {
    condition     = can(cidrsubnet(var.vpc_cidr, 4, 5))
    error_message = "Provide an IPv4 CIDR with room for at least six subnets."
  }
}

variable "availability_zones" {
  type = list(string)
  validation {
    condition     = length(distinct(var.availability_zones)) == 2
    error_message = "Provide two distinct Availability Zones."
  }
}

variable "client_cidrs" {
  description = "Approved client CIDRs with routed private connectivity to the ALB."
  type        = set(string)
  validation {
    condition     = length(var.client_cidrs) > 0 && alltrue([for cidr in var.client_cidrs : can(cidrnetmask(cidr)) && try(tonumber(split("/", cidr)[1]) >= 8, false)])
    error_message = "Supply approved IPv4 CIDRs with prefixes of /8 or more specific."
  }
}

variable "certificate_arn" {
  description = "Existing ACM certificate for the private application hostname."
  type        = string
}

variable "image_uris" {
  description = "Same-account private ECR image URIs pinned by digest, keyed by frontend and backend."
  type        = object({ frontend = string, backend = string })
  validation {
    condition = alltrue([
      for uri in values(var.image_uris) :
      can(regex("^[0-9]{12}\\.dkr\\.ecr\\.[a-z0-9-]+\\.amazonaws\\.com/[a-z0-9/_-]+@sha256:[0-9a-f]{64}$", uri))
    ])
    error_message = "Both images must be private ECR URIs pinned by sha256 digest."
  }
}

variable "services_enabled" {
  description = "Set true only after database, application secret and images are ready."
  type        = bool
  default     = false
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "alert_topic_arn" {
  description = "Optional existing SNS topic with confirmed operations subscribers."
  type        = string
  default     = null
}
