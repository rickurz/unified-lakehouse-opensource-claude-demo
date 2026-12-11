terraform {
  required_version = "~> 1.12"

  required_providers {
    keycloak = {
      source  = "keycloak/keycloak"
      version = "~> 5.11"
    }
  }
}
