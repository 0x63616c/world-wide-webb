import unittest

from infra_apply import safe_plan


def plan(*addresses, actions=("delete",)):
    return {"resource_changes": [{"address": address, "change": {"actions": list(actions)}} for address in addresses]}


RETIRED_SERVICES = [
    'cloudflare_dns_record.home["beszel"]',
    'cloudflare_zero_trust_access_application.home["beszel"]',
    'cloudflare_dns_record.home["penpot"]',
    'cloudflare_zero_trust_access_application.home["penpot"]',
]


class InfraApplyTests(unittest.TestCase):
    def test_only_explicitly_retired_resources_may_be_deleted(self):
        for address in [
            'cloudflare_dns_record.home["app"]',
            'cloudflare_dns_record.home["api"]',
            'cloudflare_zero_trust_access_application.home["app"]',
            'cloudflare_zero_trust_access_application.home["api"]',
            "cloudflare_zero_trust_access_policy.devices[0]",
            *RETIRED_SERVICES,
        ]:
            safe_plan(plan(address))
        for address in ['cloudflare_dns_record.home["ha"]', "cloudflare_zero_trust_tunnel_cloudflared.home"]:
            with self.assertRaises(RuntimeError):
                safe_plan(plan(address, actions=("delete", "create")))

    def test_retired_services_do_not_cover_any_other_deletion(self):
        safe_plan(plan(*RETIRED_SERVICES))
        for address in [
            'cloudflare_dns_record.home["ha"]',
            'cloudflare_zero_trust_access_application.home["ha"]',
            "cloudflare_zero_trust_access_policy.email",
            "cloudflare_zero_trust_tunnel_cloudflared.home",
            "cloudflare_zero_trust_tunnel_cloudflared_config.home",
            "cloudflare_dns_record.tendr",
        ]:
            with self.subTest(address), self.assertRaises(RuntimeError):
                safe_plan(plan(*RETIRED_SERVICES, address))
