# The sandeeppokharel.com.np zone: the records that point at the servers, the mail
# records for Cloudflare Email Routing, and the routing rules. Written to match what
# exists (inventoried 2026-10-26, vault note 01 section E); the first plan should only
# import. SandeepCloud is reached by IP or through a tunnel (sandeepcloud_origin,
# tunnel.tf).

locals {
  zone = var.zone_name

  # --- SandeepCloud (proxied; nginx serves the Cloudflare origin certificate) ---
  # The hostnames nginx serves. www is a CNAME to the apex, so it follows the apex
  # either way, but the tunnel still needs a route for it.
  # Since the 2026-12 domain cutover the apex is the portfolio and Nextcloud is drive.
  # portfolio. was retired with no redirect (Sandeep's decision, 2026-12-21).
  sandeepcloud_hosts = {
    apex   = local.zone
    drive  = "drive.${local.zone}"
    wiki   = "wiki.${local.zone}"
    sentry = "sentry.${local.zone}"
  }

  sandeepcloud_target = var.sandeepcloud_origin == "tunnel" ? {
    type    = "CNAME"
    content = "${cloudflare_zero_trust_tunnel_cloudflared.sandeepcloud[0].id}.cfargotunnel.com"
    } : {
    type    = "A"
    content = var.sandeepcloud_ip
  }

  # Records that point at a server: no prevent_destroy (see the module)
  origin_records = merge(
    { for k, host in local.sandeepcloud_hosts : k => merge(local.sandeepcloud_target, { name = host, proxied = true }) },

    # --- Ad-Blocker (DNS-only: DoH clients reach nginx and its Let's Encrypt cert directly) ---
    var.enable_adblocker ? {
      dns = { name = "dns.${local.zone}", type = "A", content = var.adblocker_ip, ttl = var.adblocker_ttl }
    } : {},
  )

  records = {
    www = { name = "www.${local.zone}", type = "CNAME", content = local.zone, proxied = true }

    # --- Cloudflare Email Routing ---
    mx_route1 = { name = local.zone, type = "MX", content = "route1.mx.cloudflare.net", priority = 28 }
    mx_route2 = { name = local.zone, type = "MX", content = "route2.mx.cloudflare.net", priority = 92 }
    mx_route3 = { name = local.zone, type = "MX", content = "route3.mx.cloudflare.net", priority = 16 }
    spf       = { name = local.zone, type = "TXT", content = "\"v=spf1 include:_spf.mx.cloudflare.net -all\"" }
    dkim_cf2024 = {
      name    = "cf2024-1._domainkey.${local.zone}"
      type    = "TXT"
      content = "\"v=DKIM1; h=sha256; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAiweykoi+o48IOGuP7GR3X0MOExCUDY/BCRHoWBnh3rChl7WhdyCxW3jgq1daEjPPqoi7sJvdg5hEQVsgVRQP4DcnQDVjGMbASQtrY4WmB1VebF+RPJB2ECPsEDTpeiI5ZyUAwJaVX7r6bznU67g7LvFq35yIo4sdlmtZGV+i0H4cpYH9+3JJ78k\" \"m4KXwaf9xUJCWF6nxeD+qG6Fyruw1Qlbds2r85U9dkNDVAS3gioCvELryh1TxKGiVTkg4wqHTyHfWsp7KD3WQHYJn0RyfJJu6YEmL77zonn7p2SRMvTMP3ZEXibnC9gz3nnhR6wcYL8Q7zXypKTMD58bTixDSJwIDAQAB\""
    }
    # An empty key for every other selector: nobody can sign mail as this domain with a key we didn't publish
    dkim_null_wildcard = { name = "*._domainkey.${local.zone}", type = "TXT", content = "\"v=DKIM1; p=\"" }
    dmarc = {
      name    = "_dmarc.${local.zone}"
      type    = "TXT"
      content = "\"v=DMARC1; p=reject; sp=reject; adkim=s; aspf=s; rua=mailto:${var.dmarc_rua}\""
    }

    # --- Resend sending domain support.<zone> (added 2026-12-20; ShiftSentry auth mail + Nextcloud) ---
    # Send-only: no MX on support. itself. DKIM signs as support.<zone>, which DMARC's strict
    # alignment needs (From must be @support.<zone>). The send. records are the bounce
    # (Return-Path) domain; rsend. is Resend's Forge CNAME. All DNS-only.
    resend_support_dkim = {
      name    = "resend._domainkey.support.${local.zone}"
      type    = "TXT"
      content = "\"p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDAaRTmGmbRmoRjr6j6anfe6EMr9/BSDR14yde7SuTnIEdzmvO3Dd8pze8FVjz7Quu0LcTQke+vACo+UYd3ILR34KN9LnfGtWlsU1xcevLilUVXhgxGWYj6XS+8iW2eos6CkoTRPlgP3SCnOj2guiKiTk8P6WftfPEo3bdi4BYwkwIDAQAB\""
    }
    resend_support_bounce_mx  = { name = "send.support.${local.zone}", type = "MX", content = "feedback-smtp.us-east-1.amazonses.com", priority = 10 }
    resend_support_bounce_spf = { name = "send.support.${local.zone}", type = "TXT", content = "\"v=spf1 include:amazonses.com ~all\"" }
    resend_support_forge      = { name = "rsend.support.${local.zone}", type = "CNAME", content = "send.forge.rmta.net" }

    # Resend sends as contact@ on the apex. Inbound mail stays on Cloudflare Email Routing.
    # Keep the DNS-only Forge targets and TTLs from the verified Resend configuration.
    resend_apex_dkim = {
      name    = "resend._domainkey.${local.zone}"
      type    = "TXT"
      content = "\"p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDdbZzwB4XKRtHD+uKT45K55PyWQNUSM2SxlqdgQVxpcvW2PUXydxA3r/gFzPmxr3RORf0mAB9pban4Y4PuMfjKyZutK6AF33l+55d4AD3ZOaeqTnvA82c1+DbqEcCC1TxHQIv1TTZPOhzkX4T7lL590R2ee3sWeC+fS/psZIY1zwIDAQAB\""
      ttl     = 3600
    }
    resend_apex_return_path = {
      name    = "send.${local.zone}"
      type    = "CNAME"
      content = "send.forge.rmta.net"
      ttl     = 3600
    }
    resend_apex_forge = {
      name    = "rsend.${local.zone}"
      type    = "CNAME"
      content = "rsend.forge.rmta.net"
      ttl     = 3600
    }

    # --- Google Search Console ownership ---
    google_verification = {
      name    = local.zone
      type    = "TXT"
      content = "\"google-site-verification=XzRLs-hYSV7I66SRrJPNMMzi30ZJJDn-BuWDa4HR53M\""
      ttl     = 3600
    }
  }
}

module "zone" {
  source = "../../modules/cloudflare-zone"

  zone_id        = var.zone_id
  records        = local.records
  origin_records = local.origin_records
  email_routes   = var.email_routes

  # Off, as it is today: mail to any other address on the zone bounces
  catch_all = {
    enabled = false
    action  = "drop"
  }
}
