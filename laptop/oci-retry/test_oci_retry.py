"""oci_retry.py 시험(가짜 OCI, 실제 요청 없음).

  <venv>/bin/python laptop/oci-retry/test_oci_retry.py
"""
import importlib
import os
import sys
import tempfile
import types
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import oci  # noqa: E402


def obj(**kw):
    return types.SimpleNamespace(**kw)


def resp(data):
    return obj(data=data)


def service_error(status, code, message):
    return oci.exceptions.ServiceError(status, code, {}, message)


class Fake:
    """Compute·Network·Identity 를 한 몸으로 흉내 낸다."""

    def __init__(self, instances=None, subnets=None, launch=None):
        self.instances = instances or []
        self.subnets = subnets if subnets is not None else [
            obj(id="subnet1", display_name="subnet-a", lifecycle_state="AVAILABLE",
                prohibit_public_ip_on_vnic=False)
        ]
        self.launch = launch or []
        self.launched = []

    def list_instances(self, compartment, display_name=None):
        data = [i for i in self.instances if display_name in (None, i.display_name)]
        return resp(data)

    def list_vcns(self, compartment):
        return resp([obj(id="vcn1")])

    def list_subnets(self, compartment, vcn_id=None):
        return resp(self.subnets)

    def list_images(self, compartment, **kw):
        return resp([obj(id="img-min", display_name="Canonical-Ubuntu-24.04-Minimal-aarch64"),
                     obj(id="img-ok", display_name="Canonical-Ubuntu-24.04-aarch64-2026.11.05-0")])

    def list_availability_domains(self, tenancy):
        return resp([obj(name="NHbD:AP-TOKYO-1-AD-1")])

    def launch_instance(self, details):
        self.launched.append(details)
        result = self.launch.pop(0)
        if isinstance(result, Exception):
            raise result
        return resp(result)

    def list_vnic_attachments(self, compartment, instance_id=None):
        return resp([obj(vnic_id="vnic1")])

    def get_vnic(self, vnic_id):
        return resp(obj(public_ip="203.0.113.7", private_ip="10.0.0.5"))


CAPACITY = service_error(500, "InternalError", "Out of host capacity.")


class RetryTest(unittest.TestCase):
    def run_main(self, fake, env=None):
        tmp = tempfile.mkdtemp()
        full_env = {"OCI_STATE_DIR": tmp}
        full_env.update(env or {})
        with mock.patch.dict(os.environ, full_env):
            sys.modules.pop("oci_retry", None)
            mod = importlib.import_module("oci_retry")
        config = {"tenancy": "ocid1.tenancy.x"}
        with mock.patch.object(oci.config, "from_file", return_value=config), \
                mock.patch.object(oci.config, "validate_config"), \
                mock.patch.object(oci.core, "ComputeClient", return_value=fake), \
                mock.patch.object(oci.core, "VirtualNetworkClient", return_value=fake), \
                mock.patch.object(oci.identity, "IdentityClient", return_value=fake), \
                mock.patch.object(mod.time, "sleep") as slept:
            code = mod.main()
        self.sleeps = [c.args[0] for c in slept.call_args_list]
        log = ""
        if os.path.exists(mod.LOG_FILE):
            with open(mod.LOG_FILE, encoding="utf-8") as f:
                log = f.read()
        return code, log, os.path.exists(mod.DONE_FILE), mod

    def test_capacity_is_quiet_and_retries_later(self):
        fake = Fake(launch=[CAPACITY])
        code, log, done, _ = self.run_main(fake)
        self.assertEqual(code, 0)
        self.assertIn("자리 없음: 2 OCPU / 12GB", log)
        self.assertFalse(done)

    def test_created_marks_done_with_free_shape(self):
        fake = Fake(launch=[obj(id="ocid1.instance.new")])
        code, log, done, _ = self.run_main(fake)
        self.assertEqual(code, 0)
        self.assertTrue(done)
        self.assertIn("만들어짐", log)
        self.assertIn("203.0.113.7", log)
        d = fake.launched[0]
        self.assertEqual(d.shape, "VM.Standard.A1.Flex")
        self.assertEqual((d.shape_config.ocpus, d.shape_config.memory_in_gbs), (2.0, 12.0))
        self.assertEqual(d.source_details.image_id, "img-ok")
        self.assertIsNone(d.source_details.boot_volume_size_in_gbs)
        self.assertEqual(d.create_vnic_details.subnet_id, "subnet1")
        self.assertTrue(d.create_vnic_details.assign_public_ip)
        self.assertTrue(d.metadata["ssh_authorized_keys"].startswith("ssh-"))

    def test_existing_instance_does_not_launch(self):
        inst = obj(id="ocid1.instance.old", display_name="infra-monitor", lifecycle_state="RUNNING",
                   shape="VM.Standard.A1.Flex", shape_config=obj(ocpus=2))
        fake = Fake(instances=[inst])
        code, log, done, _ = self.run_main(fake)
        self.assertEqual(code, 0)
        self.assertTrue(done)
        self.assertEqual(fake.launched, [])

    def test_smaller_size_is_tried_after_capacity(self):
        fake = Fake(launch=[CAPACITY, obj(id="ocid1.instance.small")])
        code, log, done, _ = self.run_main(fake, {"OCI_SIZES": "2:12,1:6"})
        self.assertEqual(code, 0)
        self.assertTrue(done)
        self.assertEqual(fake.launched[1].shape_config.ocpus, 1.0)
        # 두 번째 만들기 요청 전에 쉰다(연달아 보내면 429)
        self.assertIn(60, self.sleeps)

    def test_single_size_does_not_wait(self):
        fake = Fake(launch=[CAPACITY])
        self.run_main(fake)
        self.assertNotIn(60, self.sleeps)

    def run_rounds(self, results, env=None):
        """같은 기록 폴더로 여러 회차를 돌린다. results: 회차마다 둘째 요청 결과('ok' 또는 '429'). 쓴 간격 목록을 돌려준다."""
        tmp = tempfile.mkdtemp()
        used = []
        for r in results:
            second = CAPACITY if r == "ok" else service_error(429, "TooManyRequests", "slow down")
            fake = Fake(launch=[CAPACITY, second])
            full_env = {"OCI_STATE_DIR": tmp, "OCI_SIZES": "2:12,1:6"}
            full_env.update(env or {})
            with mock.patch.dict(os.environ, full_env):
                sys.modules.pop("oci_retry", None)
                mod = importlib.import_module("oci_retry")
            with mock.patch.object(oci.config, "from_file", return_value={"tenancy": "t"}),                     mock.patch.object(oci.config, "validate_config"),                     mock.patch.object(oci.core, "ComputeClient", return_value=fake),                     mock.patch.object(oci.core, "VirtualNetworkClient", return_value=fake),                     mock.patch.object(oci.identity, "IdentityClient", return_value=fake),                     mock.patch.object(mod.time, "sleep") as slept:
                self.assertEqual(mod.main(), 0)
            used.append([c.args[0] for c in slept.call_args_list][0])
        return used

    def test_gap_shrinks_until_429_then_settles_just_above(self):
        # 60, 50, 40에서는 되고 30에서 429 → 50으로 올렸다가 40(안 되는 30 바로 위)에서 멈춘다
        used = self.run_rounds(["ok", "ok", "ok", "429", "ok", "ok", "ok"])
        self.assertEqual(used, [60, 50, 40, 30, 50, 40, 40])

    def test_gap_grows_while_429(self):
        used = self.run_rounds(["429", "429", "ok", "ok", "ok"])
        self.assertEqual(used, [60, 80, 100, 90, 90])

    def test_gap_never_below_floor(self):
        used = self.run_rounds(["ok"] * 9)
        self.assertEqual(used[-3:], [5, 5, 5])

    def test_fixed_gap_is_not_tuned(self):
        used = self.run_rounds(["ok", "429", "ok"], {"OCI_GAP_SEC": "33"})
        self.assertEqual(used, [33, 33, 33])

    def test_size_over_free_limit_is_refused(self):
        fake = Fake(launch=[obj(id="x")])
        code, log, done, _ = self.run_main(fake, {"OCI_SIZES": "4:24"})
        self.assertEqual(code, 2)
        self.assertIn("무료 한도", log)
        self.assertEqual(fake.launched, [])

    def test_other_a1_usage_keeps_total_within_free_limit(self):
        other = obj(id="o", display_name="other", lifecycle_state="RUNNING",
                    shape="VM.Standard.A1.Flex", shape_config=obj(ocpus=1))
        fake = Fake(instances=[other], launch=[obj(id="x")])
        code, log, done, _ = self.run_main(fake, {"OCI_SIZES": "2:12,1:6"})
        self.assertEqual(code, 0)
        self.assertEqual(len(fake.launched), 1)
        self.assertEqual(fake.launched[0].shape_config.ocpus, 1.0)

    def test_other_error_needs_a_person(self):
        fake = Fake(launch=[service_error(401, "NotAuthenticated", "bad key")])
        code, log, done, _ = self.run_main(fake)
        self.assertEqual(code, 2)
        self.assertIn("NotAuthenticated", log)
        self.assertFalse(done)

    def test_too_many_requests_waits(self):
        fake = Fake(launch=[service_error(429, "TooManyRequests", "slow down")])
        code, log, done, _ = self.run_main(fake)
        self.assertEqual(code, 0)
        self.assertIn("429", log)

    def test_no_public_subnet_needs_a_person(self):
        fake = Fake(subnets=[], launch=[obj(id="x")])
        code, log, done, _ = self.run_main(fake)
        self.assertEqual(code, 2)
        self.assertEqual(fake.launched, [])

    # ---- 감시용 지표(oci-retry.prom) ----
    def metrics_of(self, fake, env=None):
        mdir = tempfile.mkdtemp()
        e = {"OCI_METRICS_DIR": mdir}
        e.update(env or {})
        code, log, done, mod = self.run_main(fake, e)
        path = os.path.join(mdir, "oci-retry.prom")
        text = None
        if os.path.exists(path):
            with open(path, encoding="utf-8") as f:
                text = f.read()
        return code, log, text, mdir

    def test_metric_no_capacity(self):
        code, log, prom, mdir = self.metrics_of(Fake(launch=[service_error(500, "InternalError", "Out of host capacity")]))
        self.assertEqual(code, 0)
        self.assertIn('laptop_oci_retry_last_result{result="no_capacity"} 1', prom)
        self.assertIn('laptop_oci_retry_last_result{result="created"} 0', prom)
        self.assertIn('laptop_oci_retry_runs_total{result="no_capacity"} 1', prom)
        self.assertRegex(prom, r"laptop_oci_retry_last_run_timestamp_seconds \d{10}")
        self.assertFalse(os.path.exists(os.path.join(mdir, "oci-retry.prom.tmp")))  # 임시 파일이 남지 않음
        self.assertIn("자리 없음", log)  # 기존 로그 동작 그대로

    def test_metric_rate_limited(self):
        _, _, prom, _ = self.metrics_of(Fake(launch=[service_error(429, "TooManyRequests", "slow down")]))
        self.assertIn('laptop_oci_retry_last_result{result="rate_limited"} 1', prom)

    def test_metric_created(self):
        _, _, prom, _ = self.metrics_of(Fake(launch=[obj(id="ocid1.instance.x", lifecycle_state="PROVISIONING")]))
        self.assertIn('laptop_oci_retry_last_result{result="created"} 1', prom)

    def test_metric_problem(self):
        _, _, prom, _ = self.metrics_of(Fake(launch=[service_error(401, "NotAuthenticated", "bad key")]))
        self.assertIn('laptop_oci_retry_last_result{result="problem"} 1', prom)

    def test_metric_existing(self):
        inst = obj(id="o", display_name="infra-monitor", lifecycle_state="RUNNING",
                   shape="VM.Standard.A1.Flex", shape_config=obj(ocpus=2))
        _, _, prom, _ = self.metrics_of(Fake(instances=[inst], launch=[obj(id="x")]))
        self.assertIn('laptop_oci_retry_last_result{result="exists"} 1', prom)

    def test_metric_counts_add_up_across_runs(self):
        state = tempfile.mkdtemp()
        mdir = tempfile.mkdtemp()
        env = {"OCI_STATE_DIR": state, "OCI_METRICS_DIR": mdir}
        for _ in range(2):
            self.run_main_with_state(Fake(launch=[service_error(500, "InternalError", "Out of host capacity")]), env)
        with open(os.path.join(mdir, "oci-retry.prom"), encoding="utf-8") as f:
            prom = f.read()
        self.assertIn('laptop_oci_retry_runs_total{result="no_capacity"} 2', prom)

    def run_main_with_state(self, fake, env):
        with mock.patch.dict(os.environ, env):
            sys.modules.pop("oci_retry", None)
            mod = importlib.import_module("oci_retry")
        with mock.patch.object(oci.config, "from_file", return_value={"tenancy": "t"}), \
                mock.patch.object(oci.config, "validate_config"), \
                mock.patch.object(oci.core, "ComputeClient", return_value=fake), \
                mock.patch.object(oci.core, "VirtualNetworkClient", return_value=fake), \
                mock.patch.object(oci.identity, "IdentityClient", return_value=fake), \
                mock.patch.object(mod.time, "sleep"):
            return mod.main()

    def test_no_metrics_folder_is_silent(self):
        code, log, done, mod = self.run_main(Fake(launch=[service_error(500, "InternalError", "Out of host capacity")]),
                                             {"OCI_METRICS_DIR": "/nonexistent/infra-metrics"})
        self.assertEqual(code, 0)

    def test_metrics_write_failure_does_not_change_result(self):
        # 폴더는 있는데 쓸 수 없는 경우(여기서는 os.replace 실패)에도 끝 코드·로그는 그대로
        mdir = tempfile.mkdtemp()
        with mock.patch("os.replace", side_effect=OSError("denied")):
            code, log, done, mod = self.run_main(Fake(launch=[service_error(500, "InternalError", "Out of host capacity")]),
                                                 {"OCI_METRICS_DIR": mdir})
        self.assertEqual(code, 0)
        self.assertIn("자리 없음", log)


if __name__ == "__main__":
    unittest.main()
