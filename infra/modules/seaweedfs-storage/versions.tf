terraform {
  required_version = "~> 1.12"

  required_providers {
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.14"
    }
  }
}
