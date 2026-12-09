#!/usr/bin/env python3
"""OCI 무료 ARM 서버(infra-monitor) 자리 잡기: 한 번 시도하고 끝난다.

systemd 타이머가 몇 분마다 부른다. 자리가 없으면(Out of capacity) 조용히 끝나고,
만들어지면 표시 파일을 남겨 타이머가 더 부르지 않게 한다.

무료 한도(Always Free)만 쓴다: VM.Standard.A1.Flex, 합쳐서 2 OCPU / 12GB 이하,
부트 볼륨은 기본 크기. 네트워크는 새로 만들지 않고 이미 있는 공용 서브넷을 쓴다.
비밀값은 여기 없다. 인증은 ~/.oci/config 와 그 안의 key_file.

끝 코드: 0 = 만들어짐·이미 있음·자리 없음(다음에 다시), 2 = 사람이 봐야 하는 문제.
"""
import datetime
import os
import sys
import time

SHAPE = "VM.Standard.A1.Flex"
FREE_OCPUS = 2
FREE_MEMORY_GB = 12

HERE = os.path.dirname(os.path.abspath(__file__))
NAME = os.environ.get("OCI_NAME", "infra-monitor")
PROFILE = os.environ.get("OCI_PROFILE", "DEFAULT")
CONFIG_FILE = os.path.expanduser(os.environ.get("OCI_CONFIG_FILE", "~/.oci/config"))
STATE_DIR = os.path.expanduser(os.environ.get("OCI_STATE_DIR", "~/.local/state/infra-oci"))
PUBKEY_FILE = os.environ.get("OCI_SSH_PUBKEY", os.path.join(HERE, "infra-monitor.pub"))
# "2:12" 또는 "2:12,1:6"(큰 것부터 차례로). 기본은 무료 한도 최대 하나만.
SIZES = os.environ.get("OCI_SIZES", "2:12")
OS_NAME = os.environ.get("OCI_OS", "Canonical Ubuntu")
OS_VERSION = os.environ.get("OCI_OS_VERSION", "24.04")
SUBNET_OCID = os.environ.get("OCI_SUBNET_OCID", "")
# 만들기 요청 사이에 쉬는 초. 연달아 보내면 OCI가 429(요청이 너무 잦다)로 거절한다(2026-12-03 노트북에서 봄).
# OCI_GAP_SEC를 주면 그 값으로 고정. 안 주면 스스로 가장 짧은 간격을 찾는다(아래 load_gap/save_gap):
#   둘째 요청이 429 없이 답을 받으면 다음 회차는 10초 줄이고, 429면 그 간격은 "안 되는 값"으로 적고 20초 늘린다.
#   안 되는 값 바로 위(+10초)에서 멈춘다. 기록은 STATE_DIR/gap.json
GAP_FIXED = os.environ.get("OCI_GAP_SEC", "")
GAP_START, GAP_DOWN, GAP_UP, GAP_FLOOR, GAP_CEIL = 60, 10, 20, 5, 200

# 회차마다 결과를 감시용 textfile 지표로 남긴다(WSL에서 Windows 폴더에 씀). 폴더가 없으면 조용히 건너뛴다. 로그 동작은 그대로.
METRICS_DIR = os.environ.get("OCI_METRICS_DIR", "/mnt/c/ProgramData/infra-metrics")
RESULTS = ("no_capacity", "rate_limited", "problem", "created", "exists", "retry_later")
RESULT = {"name": "problem"}  # 이번 회차 결과. 처음에는 문제로 두고, 아래 각 갈래가 바꾼다

LOG_FILE = os.path.join(STATE_DIR, "retry.log")
DONE_FILE = os.path.join(STATE_DIR, "created")


def log(text):
    line = "%s %s" % (datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"), text)
    print(line, flush=True)
    os.makedirs(STATE_DIR, exist_ok=True)
    with open(LOG_FILE, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def set_result(name):
    RESULT["name"] = name


def write_metrics():
    """oci-retry.prom 을 임시 파일 → rename 으로 쓴다. 어떤 실패도 삼킨다(재시도 본래 일에 영향 없게)."""
    try:
        if not os.path.isdir(METRICS_DIR):
            return
        import json
        counts_file = os.path.join(STATE_DIR, "counts.json")
        try:
            with open(counts_file, encoding="utf-8") as f:
                counts = json.load(f)
        except Exception:
            counts = {}
        counts = {r: int(counts.get(r, 0)) for r in RESULTS}
        counts[RESULT["name"]] += 1
        try:
            os.makedirs(STATE_DIR, exist_ok=True)
            with open(counts_file, "w", encoding="utf-8") as f:
                json.dump(counts, f)
        except Exception:
            pass
        lines = [
            "# HELP laptop_oci_retry_last_result 1 for the result of the last OCI ARM retry run, 0 for the others "
            "(no_capacity / rate_limited / problem / created / exists / retry_later).",
            "# TYPE laptop_oci_retry_last_result gauge",
        ]
        lines += ['laptop_oci_retry_last_result{result="%s"} %d' % (r, int(r == RESULT["name"])) for r in RESULTS]
        lines += [
            "# HELP laptop_oci_retry_last_run_timestamp_seconds When the last OCI ARM retry run finished (unix seconds).",
            "# TYPE laptop_oci_retry_last_run_timestamp_seconds gauge",
            "laptop_oci_retry_last_run_timestamp_seconds %d" % int(time.time()),
            "# HELP laptop_oci_retry_runs_total OCI ARM retry runs by result (counted since the state folder was made).",
            "# TYPE laptop_oci_retry_runs_total counter",
        ]
        lines += ['laptop_oci_retry_runs_total{result="%s"} %d' % (r, counts[r]) for r in RESULTS]
        final = os.path.join(METRICS_DIR, "oci-retry.prom")
        tmp = final + ".tmp"
        with open(tmp, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(lines) + "\n")
        os.replace(tmp, final)
    except Exception:
        pass


def parse_sizes(text):
    sizes = []
    for part in text.split(","):
        ocpus, memory = part.strip().split(":")
        ocpus, memory = float(ocpus), float(memory)
        if ocpus <= 0 or memory <= 0 or ocpus > FREE_OCPUS or memory > FREE_MEMORY_GB:
            raise ValueError(
                "크기 %s 는 무료 한도(%d OCPU / %dGB)를 넘는다" % (part, FREE_OCPUS, FREE_MEMORY_GB)
            )
        sizes.append((ocpus, memory))
    if not sizes:
        raise ValueError("크기가 비어 있다")
    return sizes


def is_capacity_error(err):
    text = ("%s %s" % (getattr(err, "code", ""), getattr(err, "message", ""))).lower()
    return "capacity" in text


def find_existing(compute, compartment):
    alive = []
    for inst in compute.list_instances(compartment, display_name=NAME).data:
        if inst.lifecycle_state not in ("TERMINATED", "TERMINATING"):
            alive.append(inst)
    return alive


def a1_ocpus_in_use(compute, compartment):
    total = 0.0
    for inst in compute.list_instances(compartment).data:
        if inst.shape == SHAPE and inst.lifecycle_state not in ("TERMINATED", "TERMINATING"):
            total += float(inst.shape_config.ocpus or 0)
    return total


def find_public_subnet(network, compartment):
    if SUBNET_OCID:
        return network.get_subnet(SUBNET_OCID).data
    found = []
    for vcn in network.list_vcns(compartment).data:
        for subnet in network.list_subnets(compartment, vcn_id=vcn.id).data:
            if subnet.lifecycle_state == "AVAILABLE" and not subnet.prohibit_public_ip_on_vnic:
                found.append(subnet)
    if len(found) == 1:
        return found[0]
    if not found:
        raise RuntimeError("공용 서브넷이 없다. 콘솔에서 VCN·공용 서브넷을 확인하거나 OCI_SUBNET_OCID 를 준다")
    names = ", ".join(s.display_name for s in found)
    raise RuntimeError("공용 서브넷이 여러 개다(%s). OCI_SUBNET_OCID 로 하나를 정한다" % names)


def find_image(compute, compartment):
    images = compute.list_images(
        compartment,
        operating_system=OS_NAME,
        operating_system_version=OS_VERSION,
        shape=SHAPE,
        sort_by="TIMECREATED",
        sort_order="DESC",
    ).data
    for image in images:
        if "minimal" not in image.display_name.lower():
            return image
    raise RuntimeError("%s %s (%s) 이미지를 못 찾았다" % (OS_NAME, OS_VERSION, SHAPE))


def public_ip_of(compute, network, compartment, instance_id, wait_seconds=180):
    deadline = time.time() + wait_seconds
    while time.time() < deadline:
        for att in compute.list_vnic_attachments(compartment, instance_id=instance_id).data:
            if att.vnic_id:
                vnic = network.get_vnic(att.vnic_id).data
                if vnic.public_ip:
                    return vnic.public_ip, vnic.private_ip
        time.sleep(10)
    return None, None


GAP_FILE = os.path.join(STATE_DIR, "gap.json")


def load_gap():
    """(지금 쓸 간격, 429가 났던 가장 긴 간격)"""
    if GAP_FIXED:
        return int(GAP_FIXED), -1
    try:
        import json
        with open(GAP_FILE, encoding="utf-8") as f:
            d = json.load(f)
        gap, bad = int(d.get("gap", GAP_START)), int(d.get("bad_max", -1))
    except Exception:
        gap, bad = GAP_START, -1
    return min(max(gap, GAP_FLOOR), GAP_CEIL), bad


def save_gap(gap, bad, limited):
    """이번 회차 결과로 다음 간격을 정해 적는다. limited=True면 이 간격에서 429가 났다. 다음 간격을 돌려준다."""
    if GAP_FIXED:
        return gap
    if limited:
        bad = max(bad, gap)
        nxt = min(gap + GAP_UP, GAP_CEIL)
    else:
        nxt = max(gap - GAP_DOWN, bad + GAP_DOWN if bad >= 0 else GAP_FLOOR, GAP_FLOOR)
    try:
        import json
        os.makedirs(STATE_DIR, exist_ok=True)
        with open(GAP_FILE, "w", encoding="utf-8") as f:
            json.dump({"gap": nxt, "bad_max": bad}, f)
    except Exception:
        pass
    return nxt


def mark_done(text):
    os.makedirs(STATE_DIR, exist_ok=True)
    with open(DONE_FILE, "w", encoding="utf-8") as f:
        f.write(text + "\n")


def run():
    try:
        import oci
    except ImportError:
        log("문제: 파이썬 oci 가 없다. install.sh 를 먼저 돌린다")
        return 2

    if os.path.exists(DONE_FILE):
        print("이미 만들어짐 표시가 있다(%s). 다시 하려면 이 파일을 지운다" % DONE_FILE)
        return 0

    try:
        sizes = parse_sizes(SIZES)
        with open(PUBKEY_FILE, encoding="utf-8") as f:
            pubkey = f.read().strip()
        if not pubkey.startswith("ssh-"):
            raise ValueError("SSH 공개 키 파일이 이상하다: %s" % PUBKEY_FILE)
        config = oci.config.from_file(CONFIG_FILE, PROFILE)
        oci.config.validate_config(config)
    except Exception as err:  # 설정 문제는 사람이 봐야 한다
        log("문제: 설정을 못 읽었다: %s" % err)
        return 2

    compartment = os.environ.get("OCI_COMPARTMENT_OCID") or config["tenancy"]
    no_retry = oci.retry.NoneRetryStrategy()
    compute = oci.core.ComputeClient(config, retry_strategy=no_retry)
    network = oci.core.VirtualNetworkClient(config, retry_strategy=no_retry)
    identity = oci.identity.IdentityClient(config, retry_strategy=no_retry)

    try:
        existing = find_existing(compute, compartment)
        if existing:
            inst = existing[0]
            set_result("exists")
            log("이미 있음: %s 상태 %s (%s)" % (NAME, inst.lifecycle_state, inst.id))
            mark_done(inst.id)
            return 0
        in_use = a1_ocpus_in_use(compute, compartment)
        sizes = [s for s in sizes if in_use + s[0] <= FREE_OCPUS]
        if not sizes:
            log("문제: 이미 A1 %.0f OCPU 를 쓰고 있어 무료 한도 안에서 더 만들 수 없다" % in_use)
            return 2
        subnet = find_public_subnet(network, compartment)
        image = find_image(compute, compartment)
        domains = [ad.name for ad in identity.list_availability_domains(config["tenancy"]).data]
    except oci.exceptions.ServiceError as err:
        if err.status == 429:
            set_result("rate_limited")
            log("잠시 쉼: 요청이 너무 잦다(429)")
            return 0
        log("문제: 준비 중 OCI 오류 %s %s: %s" % (err.status, err.code, err.message))
        return 2
    except Exception as err:
        log("문제: %s" % err)
        return 2

    attempts = 0
    gap, gap_bad = load_gap()
    for ocpus, memory in sizes:
        for domain in domains:
            if attempts and gap > 0:
                time.sleep(gap)
            attempts += 1
            details = oci.core.models.LaunchInstanceDetails(
                availability_domain=domain,
                compartment_id=compartment,
                display_name=NAME,
                shape=SHAPE,
                shape_config=oci.core.models.LaunchInstanceShapeConfigDetails(
                    ocpus=ocpus, memory_in_gbs=memory
                ),
                source_details=oci.core.models.InstanceSourceViaImageDetails(image_id=image.id),
                create_vnic_details=oci.core.models.CreateVnicDetails(
                    subnet_id=subnet.id, assign_public_ip=True
                ),
                metadata={"ssh_authorized_keys": pubkey},
            )
            try:
                inst = compute.launch_instance(details).data
            except oci.exceptions.ServiceError as err:
                if is_capacity_error(err):
                    set_result("no_capacity")
                    note = ""
                    if attempts > 1:  # 앞 요청 뒤 gap초 쉬고 보낸 요청이 429 없이 답을 받음
                        nxt = save_gap(gap, gap_bad, limited=False)
                        note = ", 간격 %d초" % gap + ("" if nxt == gap else " → 다음 %d초" % nxt)
                    log("자리 없음: %g OCPU / %gGB (%s%s)" % (ocpus, memory, domain.split(":")[-1], note))
                    continue
                if err.status == 429:
                    set_result("rate_limited")
                    if attempts > 1:
                        nxt = save_gap(gap, gap_bad, limited=True)
                        log("잠시 쉼: 요청이 너무 잦다(429). 간격 %d초로는 모자람 → 다음 %d초" % (gap, nxt))
                    else:
                        log("잠시 쉼: 요청이 너무 잦다(429)")
                    return 0
                log("문제: 만들기 오류 %s %s: %s" % (err.status, err.code, err.message))
                return 2
            except Exception as err:  # 네트워크 끊김 등: 다음에 다시
                set_result("retry_later")
                log("다음에 다시: %s" % err)
                return 0

            set_result("created")
            log("만들어짐: %s %g OCPU / %gGB (%s)" % (NAME, ocpus, memory, inst.id))
            mark_done(inst.id)
            try:
                public_ip, private_ip = public_ip_of(compute, network, compartment, inst.id)
                log("주소: 공인 %s, 사설 %s, 서브넷 %s" % (public_ip, private_ip, subnet.display_name))
            except Exception as err:
                log("주소는 못 읽었다(콘솔에서 확인): %s" % err)
            return 0
    return 0


def main():
    code = run()
    if not os.path.exists(DONE_FILE) or RESULT["name"] in ("created", "exists"):
        write_metrics()
    return code


if __name__ == "__main__":
    sys.exit(main())
