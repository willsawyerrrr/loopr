terraform {
  required_version = "~> 1.17"

  cloud {
    organization = "willsawyerrrr-dev"

    workspaces {
      name = "loopr-grafana"
    }
  }

  required_providers {
    grafana = {
      source  = "grafana/grafana"
      version = "~> 5.3"
    }
  }
}

# `auth` comes from `GRAFANA_AUTH`.
provider "grafana" {
  url = "https://willsawyerrrrdev.grafana.net"
}

# Every `service.name` Loopr sends telemetry as, in namespace `loopr`.
locals {
  services = {
    "api" = "server"
    "ios" = "native"
  }
}

module "service" {
  source   = "git::https://github.com/willsawyerrrr/platform.git//terraform/modules/grafana-service?ref=main"
  for_each = local.services

  service_namespace = "loopr"
  service_name      = each.key
  kind              = each.value
  folder_uid        = "services"
}

module "app" {
  source = "git::https://github.com/willsawyerrrr/platform.git//terraform/modules/grafana-app?ref=main"

  service_namespace = "loopr"
  title             = "Loopr"
  services          = local.services
  folder_uid        = "services"
}
