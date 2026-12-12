"""watchdog.cmd·host-check.cmd·inside-check.cmd·agents-memory.ps1 시험 (Windows, 실제 노트북 아님).

가짜 wsl(fake-wsl.cmd)·가짜 tasklist(fake-tasklist.cmd)·로컬 HTTP 서버로 돌린다. 실제 WSL·작업 스케줄러는 건드리지 않는다.
돌리는 법(cmd, 저장소 맨 위에서):   python laptop\\watchdog\\tests\\test_watchdog.py
하나만:                             python laptop\\watchdog\\tests\\test_watchdog.py WatchdogTest.test_pause_flag
파이썬 3.9 이상, 따로 깔 것 없음. 10분쯤 걸린다(1회차가 2~3초).
CI(.github/workflows/ci.yml의 "watchdog 시험(Windows)")에서도 돈다. 거기는 영어 Windows라 날짜 꼴·코드페이지가 다르다.
"""
import http.server
import io
import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

TESTS = Path(__file__).resolve().parent
WATCHDOG_DIR = TESTS.parent
LAPTOP = WATCHDOG_DIR.parent
REPO = LAPTOP.parent


# 써봄 /health/agent.txt 꼴: 첫 줄 숫자 다섯, 둘째 줄은 한글 칸 설명(읽지 않아야 한다)
SSEOBOM_LINE2 = "붙음(1/0) 연결기수 마지막응답뒤초 진행중작업수 로그인풀린서비스수\n"
SSEOBOM_OK = "1 1 0 0 0\n" + SSEOBOM_LINE2


class Health(http.server.BaseHTTPRequestHandler):
    """길(path)마다 정해 둔 상태코드·본문을 돌려준다. 정해 두지 않은 길은 200."""

    def do_GET(self):
        self.server.hits[self.path] = self.server.hits.get(self.path, 0) + 1
        left = self.server.resets.get(self.path, 0)
        if left:
            # 연결을 바로 끊는다(RST) → curl 56. 노트북 Windows→WSL 중계가 가끔 그러는 것을 흉내
            self.server.resets[self.path] = left - 1
            time.sleep(self.server.reset_delay)
            self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            self.connection.close()
            self.close_connection = True
            self.wfile = io.BytesIO()  # 끝난 뒤 flush가 닫힌 소켓에 쓰지 않게
            return
        status, body = self.server.answers.get(self.path, (200, "ok"))
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


class Box:
    """시험 한 번에 쓰는 임시 폴더·HTTP 서버·환경변수."""

    def __init__(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="infra-wd-"))
        self.state = self.tmp / "state"
        self.metrics = self.tmp / "metrics"
        self.fake = self.tmp / "fake"
        self.fake.mkdir()
        self.deploy_flag = self.tmp / "deploying"
        self.pause_flag = self.tmp / "watchdog.pause"
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Health)
        self.server.answers = {}
        self.server.resets = {}  # 길 → 앞으로 연결을 바로 끊을 횟수
        self.server.reset_delay = 0  # 끊기 전에 기다릴 초
        self.server.hits = {}  # 길 → 불린 횟수
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        base = f"http://127.0.0.1:{self.server.server_address[1]}"
        self.base = base
        self.env = dict(os.environ)
        self.env.update(
            STATE_DIR=str(self.state),
            METRICS_DIR=str(self.metrics),
            FAKE_DIR=str(self.fake),
            DEPLOY_FLAG=str(self.deploy_flag),
            PAUSE_FLAG=str(self.pause_flag),
            WSL_EXE=str(TESTS / "fake-wsl.cmd"),
            TASKLIST_EXE=str(TESTS / "fake-tasklist.cmd"),
            RUDA_HEALTH=base + "/ruda",
            RUDA_HEALTH_WSL="http://in/ruda",
            RUDA_DIR="/fake/ruda",
            SSEOBOM_HEALTH=base + "/sseobom-main",
            SSEOBOM_HEALTH_ALT=base + "/sseobom-alt",
            SSEOBOM_HEALTH_WSL="http://in/sseobom",
            SSEOBOM_DIR="/fake/sseobom",
            # My GPT: 기본은 "아직 설치 전"(운영 폴더 없음). 설치된 경우는 install_mygpt()로 폴더를 만든다
            MYGPT_HEALTH=base + "/mygpt",
            MYGPT_HEALTH_WSL="http://in/mygpt",
            MYGPT_DIR="/fake/mygpt",
            MYGPT_WIN_DIR=str(self.tmp / "my-gpt"),
            # 느린 PC(GitHub 러너)에서 가짜 wsl이 늦게 끝나도 "응답 없음"으로 보지 않게 넉넉히 둔다
            WSL_PING_SEC="8",
            WSL_START_SEC="8",
            WSL_SHUTDOWN_WAIT_SEC="0",
            WSL_STATE_SEC="15",
            DISK_DRIVES="C",
            DISK_MIN_GB_C="0",
            RUDA_AGENT_PIDFILE=str(self.fake / "ruda-agent.pid"),
            SSEOBOM_AGENT_PIDFILE=str(self.fake / "sseobom-agent.pid"),
            ASIDE_EXE=str(self.fake / "aside-start.cmd"),
            # 바깥 연결(12-12): Windows 쪽은 로컬 서버로(진짜 인터넷에 붙지 않게). WSL 쪽은 가짜 wsl의 wsl_out 파일
            OUTBOUND_1_URL=base + "/out/github",
            OUTBOUND_2_URL=base + "/out/openai",
            OUTBOUND_3_URL=base + "/out/cloudflare",
            OUTBOUND_CONNECT_SEC="2",
            OUTBOUND_MAX_SEC="3",
        )
        for k in ("OUTBOUND_WSL_AFTER", "OUTBOUND_WSL_HOLD", "OUTBOUND_WSL_HOLD_MAX", "OUTBOUND_WSL_HOLD_RESET",
                  "OUTBOUND_WSL_RESTART", "HEAL_CLOUDFLARED", "HEAL_RUNNER", "HEAL_MAX_SEC", "RUNNER_ROOT", "RUNNER_NAMES",
                  "WSL_COOLDOWN"):
            self.env.pop(k, None)
        # 루다 연결 상태 주소는 config.cmd에 기본값이 있다 → 시험에서는 로컬 서버로 돌린다(기본 응답: 붙어 있음)
        self.env["RUDA_AGENT_STATUS"] = base + "/ruda-status"
        self.server.answers["/ruda-status"] = (200, "1 1 3 0\n")
        # 써봄도 기본값이 있다(주소 둘) → 로컬 서버로. 기본 응답은 써봄 꼴(숫자 다섯 + 둘째 줄 한글 설명)
        self.env["SSEOBOM_AGENT_STATUS"] = base + "/sseobom-status"
        self.env["SSEOBOM_AGENT_STATUS_ALT"] = base + "/sseobom-status-alt"
        self.server.answers["/sseobom-status"] = (200, SSEOBOM_OK)
        self.server.answers["/sseobom-status-alt"] = (200, SSEOBOM_OK)
        self.env.pop("ASIDE_AUTOSTART", None)
        # 기본: WSL 켜져 있음, Aside 켜져 있음
        self.touch("running")
        self.tasks(['"Aside.exe","10","Console","1","100 K"', '"aside-daemon.exe","11","Console","1","100 K"'])

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    # ---- 조작 ----
    def touch(self, name, text=""):
        (self.fake / name).write_text(text, encoding="ascii", newline="")

    def remove(self, name):
        (self.fake / name).unlink(missing_ok=True)

    def tasks(self, lines):
        (self.fake / "tasklist.txt").write_text("\n".join(lines) + "\n", encoding="ascii")

    def answer(self, path, status, body="ok"):
        self.server.answers[path] = (status, body)

    def windows_offline(self, *names):
        """Windows에서 그 바깥 주소(github·openai·cloudflare)에 못 닿게: 연결을 바로 끊는다(curl 56, 코드 000)"""
        for n in names:
            self.server.resets[f"/out/{n}"] = 10_000

    def heal_out(self, text):
        (self.fake / "heal_out").write_text(text, encoding="utf-8", newline="\n")

    def install_mygpt(self, env=True):
        (self.tmp / "my-gpt").mkdir()
        if env:
            (self.tmp / "my-gpt" / ".env").write_text("X=1\n", encoding="ascii")

    def flag(self, minutes):
        """배포 표시 파일을 만들고 시각을 '기준 + minutes분'으로 둔다(cmd는 분까지만 본다)."""
        self.deploy_flag.write_text("app=test\n", encoding="ascii")
        stamp = 1_700_000_000 + minutes * 60
        os.utime(self.deploy_flag, (stamp, stamp))

    def run(self, script="watchdog.cmd", times=1):
        path = WATCHDOG_DIR / script if script != "inside-check.cmd" else LAPTOP / script
        for _ in range(times):
            # 작업 스케줄러처럼 매번 새 콘솔(숨김)에서 돌린다. 새 콘솔은 Windows 기본 코드페이지(한국어면 949)로 시작하므로
            # 스크립트가 스스로 65001로 바꿔야 한다. 이미 65001인 콘솔에서는 안 보이는 문제가 여기서 드러난다
            hide = subprocess.STARTUPINFO()
            hide.dwFlags |= subprocess.STARTF_USESHOWWINDOW
            hide.wShowWindow = 0
            done = subprocess.run(["cmd.exe", "/c", str(path)], env=self.env, timeout=180, stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  creationflags=subprocess.CREATE_NEW_CONSOLE, startupinfo=hide)
            out = done.stdout.decode("utf-8", "replace").strip()
            if out:  # 스크립트는 화면에 아무 말도 하지 않아야 한다(문법 오류가 여기 걸린다)
                raise AssertionError(f"{script}가 화면에 말을 함:\n{out}")

    # ---- 읽기 ----
    def log(self):
        f = self.state / "watchdog.log"
        if not f.exists():
            return ""
        return f.read_bytes().decode("utf-8")  # 깨진 글자가 있으면 여기서 실패한다

    def prom(self, name="watchdog.prom"):
        """'지표{라벨}' → 값(글자 그대로). 형식이 틀린 줄이 있으면 실패."""
        out = {}
        for line in (self.metrics / name).read_text(encoding="utf-8").splitlines():
            if line.startswith("#"):
                continue
            m = re.fullmatch(r'([a-z_]+(?:\{[^}]*\})?) (-?[0-9.]+)', line)
            if not m:
                raise AssertionError(f"{name}: 형식이 틀린 줄: {line!r}")
            if m.group(1) in out:
                raise AssertionError(f"{name}: 같은 지표가 두 번: {line!r}")
            out[m.group(1)] = m.group(2)
        return out

    def calls(self, word=None):
        f = self.fake / "calls.log"
        if not f.exists():
            return []
        lines = f.read_text(encoding="utf-8", errors="replace").splitlines()
        return [l for l in lines if word is None or word in l]

    def num(self, name):
        return int((self.state / name).read_text().strip())


class Base(unittest.TestCase):
    def setUp(self):
        self.b = Box()
        self.addCleanup(self.b.close)

    def count(self, text):
        return self.b.log().count(text)


class WatchdogTest(Base):
    # ---------- 기존 경우 ----------
    def test_all_fine(self):
        b = self.b
        b.run(times=2)
        self.assertEqual(b.log(), "")
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_wsl_ok"], "1")
        self.assertEqual(p["laptop_watchdog_wsl_state"], "1")
        self.assertEqual(p['laptop_watchdog_fail_streak{app="ruda"}'], "0")
        self.assertEqual(p["laptop_watchdog_paused"], "0")
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.calls("app-up.sh"), [])

    def test_relay_tangle_waits_for_busy_then_restarts_wsl(self):
        """루다가 Windows에서만 응답 없음(WSL 안 200) 3분 → 중계 꼬임 → 진행 중 작업 기다림 → 0개 되면 WSL 다시 켬"""
        b = self.b
        b.answer("/ruda", 503)
        b.touch("busy", "1 0")
        b.run(times=2)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.calls("busy-count.sh"), [])
        b.run()
        self.assertEqual(self.count("Windows 중계 꼬임으로 봄"), 1)
        self.assertEqual(self.count("끝나길 기다림"), 1)
        self.assertEqual(b.prom()["laptop_watchdog_waiting_busy"], "1")
        b.run()
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.calls("app-up.sh"), [])
        b.touch("busy", "0 0")
        b.run()
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertIn("WSL 다시 켬: ruda Windows 쪽 중계 꼬임 5분", b.log())
        self.assertIn("WSL 다시 켜짐", b.log())
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_wsl_restarts_total"], "1")
        self.assertEqual(p['laptop_watchdog_fail_streak{app="ruda"}'], "0")
        self.assertEqual(p['laptop_watchdog_health_fails_total{app="ruda"}'], "5")

    def test_busy_wait_gives_up_after_max(self):
        b = self.b
        b.env["BUSY_MAX_WAIT"] = "2"
        b.answer("/ruda", 503)
        b.touch("busy", "0 2")
        b.run(times=5)  # 3분에 꼬임 → 3·4회차 기다림 → 5회차에 다시 켬
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertIn("진행 중 작업 2개를 2분 기다렸지만 안 끝남", b.log())

    def test_app_down_restarts_container_then_wsl_at_12(self):
        """써봄이 두 주소 모두 실패 + WSL 안에서도 실패 → 3분에 컨테이너만, 12분에 WSL"""
        b = self.b
        b.answer("/sseobom-main", 503)
        b.answer("/sseobom-alt", 503)
        b.touch("in_sseobom", "000")
        b.run(times=3)
        self.assertEqual(self.count("컨테이너 다시 띄움"), 1)
        up = b.calls("app-up.sh")
        self.assertEqual(len(up), 1)
        self.assertIn("/fake/sseobom", up[0])
        self.assertIn("backend", up[0])
        self.assertEqual(b.calls("docker"), [])  # watchdog.cmd는 docker를 직접 부르지 않는다(빌드 없는 app-up.sh만)
        self.assertEqual(b.prom()['laptop_watchdog_container_restarts_total{app="sseobom"}'], "1")
        b.run(times=8)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(len(b.calls("app-up.sh")), 1)
        b.run()
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertIn("sseobom 12분 넘게 응답 없음", b.log())
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="ruda"}'], "0")

    def test_missing_image_is_not_built_and_does_not_restart_wsl(self):
        """써봄이 안 되는데 이미지가 없음 → 빌드하지 않고 로그 한 줄. WSL을 다시 켜도 낫지 않으므로 12분이 지나도 안 켠다"""
        b = self.b
        b.env["NOWSL_RETRY_EVERY"] = "5"
        b.answer("/sseobom-main", 503)
        b.answer("/sseobom-alt", 503)
        b.touch("in_sseobom", "000")
        b.touch("up_rc", "3")
        b.run(times=3)
        self.assertIn("sseobom 3분 응답 없음(WSL 안에서도 코드 000), 이미지 없음(fake-app:latest) → 다시 띄우지 않음. 배포가 처음 빌드함", b.log())
        self.assertEqual(self.count("컨테이너 다시 띄움"), 0)
        p = b.prom()
        self.assertEqual(p['laptop_watchdog_image_missing{app="sseobom"}'], "1")
        self.assertEqual(p['laptop_watchdog_image_missing{app="ruda"}'], "0")
        self.assertEqual(p['laptop_watchdog_container_restarts_total{app="sseobom"}'], "0")
        b.run(times=11)  # 14분째까지: 8·13분째에 다시 보지만 로그는 한 줄뿐, WSL은 그대로
        self.assertEqual(len(b.calls("app-up.sh")), 3)
        self.assertEqual(self.count("이미지 없음"), 1)
        self.assertEqual(b.calls("--shutdown"), [])
        b.remove("up_rc")  # 배포가 이미지를 만든 뒤: 다음 차례(18분째)에 띄운다
        b.run(times=4)
        self.assertEqual(self.count("컨테이너 다시 띄움"), 1)
        self.assertEqual(b.prom()['laptop_watchdog_image_missing{app="sseobom"}'], "0")
        b.answer("/sseobom-main", 200)
        b.run()
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="sseobom"}'], "0")

    def test_restart_failure_is_logged(self):
        b = self.b
        b.answer("/ruda", 503)
        b.touch("in_ruda", "000")
        b.touch("up_rc", "5")
        b.run(times=3)
        self.assertIn("ruda 3분 응답 없음(WSL 안에서도 코드 000) → 컨테이너 다시 띄우기 실패(app-up.sh 코드 5)", b.log())
        self.assertEqual(b.prom()['laptop_watchdog_image_missing{app="ruda"}'], "0")

    def test_deploy_flag_pauses_and_long_deploy_keeps_pausing(self):
        b = self.b
        b.answer("/ruda", 503)
        for minute in range(13):  # 기준(10분)보다 길어도 시각이 새로 고쳐지면 계속 쉼
            b.flag(minute)
            b.run()
            self.assertEqual(b.prom()["laptop_watchdog_deploy_paused"], "1")
        self.assertEqual(self.count("배포 중 표시 있음"), 1)
        self.assertEqual(b.calls("app-up.sh"), [])
        self.assertEqual(b.calls("/bin/true"), [])
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="ruda"}'], "0")
        b.deploy_flag.unlink()
        b.run()
        self.assertIn("배포 끝(표시 없어짐)", b.log())
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="ruda"}'], "1")

    def test_stale_deploy_flag_is_ignored_after_max(self):
        b = self.b
        b.env["DEPLOY_MAX_PAUSE"] = "3"
        b.answer("/ruda", 503)
        b.flag(0)
        b.run(times=3)  # 처음 본 회차 + 그대로 2번
        self.assertEqual(b.prom()["laptop_watchdog_deploy_paused"], "1")
        b.run()  # 그대로 3번째 → 무시
        self.assertEqual(self.count("3분 넘게 새로 고쳐지지 않음"), 1)
        self.assertEqual(b.prom()["laptop_watchdog_deploy_paused"], "0")
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="ruda"}'], "1")
        b.run()
        self.assertEqual(self.count("3분 넘게 새로 고쳐지지 않음"), 1)
        b.flag(9)  # 다시 새로 고쳐지면(새 배포) 다시 쉼
        b.run()
        self.assertEqual(b.prom()["laptop_watchdog_deploy_paused"], "1")

    def test_default_deploy_max_pause_is_10(self):
        text = (LAPTOP / "config.cmd").read_text(encoding="utf-8")
        self.assertIn('set "DEPLOY_MAX_PAUSE=10"', text)

    def test_sseobom_one_of_two_urls_is_enough(self):
        b = self.b
        b.answer("/sseobom-main", 503)
        b.run(times=4)
        self.assertEqual(self.count("둘째 주소"), 1)  # 바뀔 때만 한 줄
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="sseobom"}'], "0")
        b.answer("/sseobom-main", 200)
        b.answer("/sseobom-alt", 503)
        b.run(times=4)
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="sseobom"}'], "0")
        self.assertEqual(b.calls("--exec curl"), [])
        self.assertEqual(b.calls("app-up.sh"), [])
        self.assertEqual(b.calls("--shutdown"), [])

    def test_sseobom_both_urls_down_but_fine_inside_is_relay_tangle(self):
        b = self.b
        b.answer("/sseobom-main", 503)
        b.answer("/sseobom-alt", 503)
        b.run(times=3)
        self.assertIn("sseobom 3분 응답 없음, WSL 안에서는 응답함", b.log())
        self.assertTrue(any("in/sseobom" in c for c in b.calls("--exec curl")))
        self.assertEqual(len(b.calls("--shutdown")), 1)

    def test_wsl_hang_restarts_once_then_watches_during_cooldown(self):
        b = self.b
        b.touch("hang_once")
        b.run()
        self.assertIn("WSL 다시 켬: WSL 응답 없음(8초 안에 응답 없음)", b.log())
        self.assertIn("WSL 다시 켜짐", b.log())
        self.assertEqual(len(b.calls("--shutdown")), 1)
        b.touch("hang_once")
        b.run()
        self.assertIn("다시 켠 지 얼마 안 돼서 지켜봄", b.log())
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertEqual(b.prom()["laptop_watchdog_wsl_ok"], "0")

    # ---------- 새 경우 ----------
    def test_wsl_stopped_with_deploy_flag_is_revived(self):
        """12-02: 배포가 WSL과 함께 죽어 표시만 남음 → 표시가 있어도 살린다(끄기 없이 켜기만)"""
        b = self.b
        b.remove("running")
        b.flag(0)
        b.run()
        self.assertIn("배포 중 표시가 있지만 WSL이 꺼져 있음", b.log())
        self.assertIn("WSL이 꺼져 있었음 → 켬", b.log())
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(len(b.calls("/bin/true")), 1)
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_deploy_paused"], "0")
        self.assertEqual(p["laptop_watchdog_wsl_starts_total"], "1")
        self.assertEqual(p["laptop_watchdog_wsl_state"], "0")
        b.answer("/ruda", 503)  # 남은 표시는 계속 무시하고 감시한다
        b.run()
        self.assertEqual(b.prom()["laptop_watchdog_deploy_paused"], "0")
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="ruda"}'], "1")
        self.assertEqual(self.count("배포 중 표시가 있지만"), 1)

    def test_deploy_flag_with_unknown_wsl_state_still_pauses(self):
        """켜져 있는지 못 물어보면(모름) 예전처럼 쉰다. 살아 있는 배포를 건드리지 않는 쪽"""
        b = self.b
        b.touch("list_broken")
        b.remove("running")
        b.flag(0)
        b.run(times=2)
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_wsl_state"], "-1")
        self.assertEqual(p["laptop_watchdog_deploy_paused"], "1")
        self.assertEqual(b.calls("/bin/true"), [])

    def test_wsl_cannot_start_backs_off_and_never_shuts_down(self):
        """12-02: C가 가득 차 E_FAIL로 못 켜짐 → 같은 시도를 되풀이하지 않고 간격을 늘린다"""
        b = self.b
        b.env["WSL_RETRY_WAITS"] = "1 2 3"
        b.remove("running")
        b.touch("start_mode", "fail")
        tries = []
        for _ in range(10):
            b.run()
            tries.append(len(b.calls("/bin/true")))
        # 시도한 회차: 1, 3(1분 쉼), 6(2분 쉼), 10(3분 쉼)
        self.assertEqual(tries, [1, 1, 2, 2, 2, 3, 3, 3, 3, 4])
        self.assertEqual(b.calls("--shutdown"), [])
        log = b.log()
        self.assertEqual(log.count("꺼져 있는 WSL 켜기 실패"), 4)
        self.assertIn("끝 코드 -1: Error code: Wsl/Service/CreateInstance/E_FAIL", log)
        self.assertIn("(4번째", log)
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_wsl_up_fail_streak"], "4")
        self.assertEqual(p["laptop_watchdog_wsl_ok"], "0")
        # 쉬는 동안 누가 WSL을 켜면(디스크를 비우고 직접 켬) 바로 평소대로 본다
        b.touch("start_mode", "ok")
        b.touch("running")
        b.run()
        self.assertIn("WSL 응답함(켜기 실패 4번 뒤)", b.log())
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_wsl_up_fail_streak"], "0")
        self.assertEqual(p["laptop_watchdog_wsl_ok"], "1")

    def test_wsl_start_succeeds_after_failures(self):
        b = self.b
        b.remove("running")
        b.touch("start_mode", "fail")
        b.run()
        b.touch("start_mode", "ok")
        b.run()  # 1분 쉼
        self.assertEqual(len(b.calls("/bin/true")), 1)
        b.run()
        self.assertIn("WSL이 꺼져 있었음 → 켬", b.log())
        self.assertEqual(b.prom()["laptop_watchdog_wsl_up_fail_streak"], "0")

    def test_restart_that_does_not_come_back_backs_off(self):
        """굳어서 껐는데 다시 안 켜짐 → 5분마다 끄기를 되풀이하지 않는다"""
        b = self.b
        b.env["WSL_RETRY_WAITS"] = "8"
        b.touch("start_mode", "hang")
        b.run()
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertIn("다시 켠 WSL이 응답 없음(1번째", b.log())
        b.touch("start_mode", "fail")  # 꺼진 채로 못 켜짐
        b.run(times=7)
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertEqual(len(b.calls("/bin/true")), 2)  # 굳음 확인 + 다시 켜기, 그 뒤 7분은 시도 없음

    def test_pause_flag(self):
        b = self.b
        b.remove("running")
        b.answer("/ruda", 503)
        b.pause_flag.write_text("x", encoding="ascii")
        b.run(times=3)
        self.assertEqual(b.calls(), [])  # wsl을 한 번도 부르지 않음(켜지도 끄지도 묻지도 않음)
        self.assertEqual(self.count("멈춤 표시 있음"), 1)
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_paused"], "1")
        self.assertEqual(p["laptop_watchdog_wsl_ok"], "-1")
        self.assertEqual(p['laptop_watchdog_fail_streak{app="ruda"}'], "0")
        self.assertEqual(b.prom("host.prom")['laptop_disk_measured{volume="C:"}'], "1")  # 재는 것은 계속
        b.pause_flag.unlink()
        b.run()
        self.assertIn("멈춤 표시 없어짐(3분 멈춤)", b.log())
        self.assertIn("WSL이 꺼져 있었음 → 켬", b.log())
        self.assertEqual(b.prom()["laptop_watchdog_paused"], "0")

    def test_pause_flag_reminds_every_hour(self):
        b = self.b
        b.pause_flag.write_text("x", encoding="ascii")
        b.run()
        (b.state / "pause_min").write_text("59\n")
        b.run()
        self.assertIn("멈춤 표시가 60분째 있음", b.log())

    def test_first_failure_logs_curl_code_time_and_inside_answer(self):
        """1분짜리 깜빡임의 원인을 가릴 자료: curl 오류 코드·걸린 시간·같은 때 WSL 안 응답"""
        b = self.b
        b.env["RUDA_HEALTH"] = "http://127.0.0.1:9/ruda"  # 닫힌 포트 → 연결 거부(curl 7)
        b.run()
        line = [l for l in b.log().splitlines() if "ruda 응답 없음" in l][0]
        self.assertRegex(line, r"코드 000·curl 오류 7·[0-9.]+초 / 같은 때 WSL 안 코드 200\) - 지켜봄")
        b.env["RUDA_HEALTH"] = b.base + "/ruda"
        b.run()
        self.assertIn("ruda 응답 돌아옴(1분 만에)", b.log())
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.prom()['laptop_watchdog_health_fails_total{app="ruda"}'], "1")

    def test_log_is_valid_utf8_with_special_characters(self):
        b = self.b
        b.answer("/ruda", 503)
        b.env["RUDA_HEALTH"] = b.base + "/ruda?a=1&b=2"  # & 가 있어도 로그가 깨지지 않게
        b.answer("/ruda?a=1&b=2", 503)
        b.run(times=3)
        raw = (b.state / "watchdog.log").read_bytes()
        raw.decode("utf-8")
        self.assertNotIn(b"\xef\xbf\xbd", raw)
        self.assertIn("a=1&b=2", b.log())
        for line in b.log().splitlines():
            # 날짜 꼴은 Windows 언어마다 다르다(한국어 "2026-12-03", 영어 "Wed 12/03/2026") → 시각만 본다
            self.assertRegex(line, r"^\S.*? \d\d:\d\d:\d\d \S")


class MyGptTest(Base):
    """세 번째 앱 My GPT: 설치 전에는 조용히 건너뛰고, 안 될 때는 그 컨테이너만 다시 띄우며 WSL은 끄지 않는다"""

    def test_not_installed_is_skipped_quietly(self):
        b = self.b
        b.answer("/mygpt", 503)
        b.touch("in_mygpt", "000")
        b.run(times=4)
        b.run("inside-check.cmd")
        self.assertEqual(b.log(), "")
        self.assertEqual(b.calls("app-up.sh"), [])
        self.assertEqual(b.calls("in/mygpt"), [])
        p = b.prom()
        self.assertFalse([k for k in p if "mygpt" in k], p)
        self.assertEqual(p['laptop_watchdog_fail_streak{app="ruda"}'], "0")
        i = b.prom("inside.prom")
        self.assertEqual(i['laptop_app_installed{app="mygpt"}'], "0")
        self.assertFalse([k for k in i if "mygpt" in k and "installed" not in k], i)
        self.assertEqual(i['laptop_inside_up{app="ruda",port="8100"}'], "1")

    def test_folder_without_env_is_not_installed_yet(self):
        """12-03 실제: 운영 폴더만 받은 직후(.env·이미지 없음)에 watchdog이 '응답 없음'으로 보고 다시 띄우다 빌드까지 했다"""
        b = self.b
        b.install_mygpt(env=False)
        b.answer("/mygpt", 503)
        b.touch("in_mygpt", "000")
        b.run(times=4)
        b.run("inside-check.cmd")
        self.assertEqual(b.log(), "")
        self.assertEqual(b.calls("app-up.sh"), [])
        self.assertEqual(b.calls("in/mygpt"), [])
        self.assertFalse([k for k in b.prom() if "mygpt" in k])
        self.assertEqual(b.prom("inside.prom")['laptop_app_installed{app="mygpt"}'], "0")

    def test_env_but_no_image_is_logged_once_and_never_built(self):
        b = self.b
        b.install_mygpt()
        b.env["NOWSL_RETRY_EVERY"] = "5"
        b.answer("/mygpt", 503)
        b.touch("in_mygpt", "000")
        b.touch("up_rc", "3")
        b.run(times=9)
        self.assertEqual(len(b.calls("app-up.sh")), 2)  # 3분째, 8분째
        self.assertEqual(self.count("mygpt 3분 응답 없음(WSL 안에서도 코드 000), 이미지 없음(fake-app:latest)"), 1)
        self.assertEqual(self.count("이미지 없음"), 1)
        self.assertEqual(b.calls("--shutdown"), [])
        p = b.prom()
        self.assertEqual(p['laptop_watchdog_image_missing{app="mygpt"}'], "1")
        self.assertEqual(p['laptop_watchdog_container_restarts_total{app="mygpt"}'], "0")

    def test_installed_and_fine(self):
        b = self.b
        b.install_mygpt()
        b.run(times=2)
        b.run("inside-check.cmd")
        self.assertEqual(b.log(), "")
        p = b.prom()
        self.assertEqual(p['laptop_watchdog_fail_streak{app="mygpt"}'], "0")
        self.assertEqual(p['laptop_watchdog_container_restarts_total{app="mygpt"}'], "0")
        i = b.prom("inside.prom")
        self.assertEqual(i['laptop_app_installed{app="mygpt"}'], "1")
        self.assertEqual(i['laptop_inside_up{app="mygpt",port="8200"}'], "1")
        port = b.server.server_address[1]
        self.assertEqual(i[f'laptop_inside_path_up{{app="mygpt",path="main",target="127.0.0.1:{port}"}}'], "1")

    def test_down_restarts_only_its_container_and_never_wsl(self):
        b = self.b
        b.install_mygpt()
        b.env["NOWSL_RETRY_EVERY"] = "5"
        b.answer("/mygpt", 503)
        b.touch("in_mygpt", "000")
        b.touch("busy", "0 0")
        b.run(times=3)
        up = b.calls("app-up.sh")
        self.assertEqual(len(up), 1)
        self.assertIn("/fake/mygpt", up[0])
        self.assertIn("my-gpt", up[0].split("/fake/mygpt")[1])
        self.assertIn("mygpt 3분 응답 없음(WSL 안에서도 코드 000) → 컨테이너 다시 띄움", b.log())
        b.run(times=11)  # 14분째까지: 12분을 넘겨도 WSL은 그대로, 8·13분째에 컨테이너만 한 번씩 더
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.calls("busy-count.sh"), [])
        self.assertEqual(len(b.calls("app-up.sh")), 3)
        self.assertTrue(all("/fake/mygpt" in c for c in b.calls("app-up.sh")))
        p = b.prom()
        self.assertEqual(p['laptop_watchdog_container_restarts_total{app="mygpt"}'], "3")
        self.assertEqual(p['laptop_watchdog_fail_streak{app="mygpt"}'], "14")
        self.assertEqual(p["laptop_watchdog_wsl_restarts_total"], "0")
        self.assertEqual(p['laptop_watchdog_fail_streak{app="ruda"}'], "0")
        b.answer("/mygpt", 200)
        b.run()
        self.assertIn("mygpt 응답 돌아옴(14분 만에)", b.log())

    def test_relay_tangle_on_mygpt_alone_does_not_restart_wsl(self):
        """My GPT만 Windows에서 안 보이고 WSL 안에서는 응답 → 루다·써봄은 멀쩡하므로 WSL을 끄지 않는다"""
        b = self.b
        b.install_mygpt()
        b.answer("/mygpt", 503)
        b.run(times=13)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.calls("app-up.sh"), [])
        self.assertEqual(self.count("이 앱 때문에 WSL을 끄지는 않음"), 1)
        self.assertEqual(b.prom()["laptop_watchdog_waiting_busy"], "0")

    def test_ruda_relay_tangle_still_restarts_wsl_with_mygpt_installed(self):
        b = self.b
        b.install_mygpt()
        b.answer("/ruda", 503)
        b.answer("/mygpt", 503)
        b.run(times=3)
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertIn("WSL 다시 켬: ruda Windows 쪽 중계 꼬임 3분", b.log())
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="mygpt"}'], "0")  # 다시 켠 뒤 처음부터 셈

    def test_deploy_flag_and_pause_also_cover_mygpt(self):
        b = self.b
        b.install_mygpt()
        b.answer("/mygpt", 503)
        b.touch("in_mygpt", "000")
        for minute in range(4):
            b.flag(minute)
            b.run()
        b.deploy_flag.unlink()
        b.pause_flag.write_text("x", encoding="ascii")
        b.run(times=3)
        self.assertEqual(b.calls("app-up.sh"), [])
        self.assertEqual(b.prom()['laptop_watchdog_fail_streak{app="mygpt"}'], "0")


class HostCheckTest(Base):
    def host(self):
        return self.b.prom("host.prom")

    def test_disk_measured_by_dir(self):
        b = self.b
        b.run()
        h = self.host()
        self.assertEqual(h['laptop_disk_measured{volume="C:"}'], "1")
        self.assertEqual(h['laptop_disk_method{volume="C:"}'], "1")
        self.assertEqual(h['laptop_disk_low{volume="C:"}'], "0")
        free = int(h['laptop_disk_free_bytes{volume="C:"}'])
        real = shutil.disk_usage("C:\\").free
        self.assertLess(abs(free - real), 2 * 1024 ** 3)  # 이 PC의 실제 C 여유와 2GB 안쪽으로 같음
        self.assertEqual(b.calls("--exec df"), [])
        self.assertEqual(b.log(), "")

    def test_disk_low_logs_once_an_hour(self):
        b = self.b
        b.env["DISK_MIN_GB_C"] = "100000"
        b.run(times=3)
        self.assertEqual(self.count("디스크 여유 부족: C:"), 1)
        self.assertRegex(b.log(), r"남은 공간 \d+\.\dGB\(기준 100000GB 아래\)")
        h = self.host()
        self.assertEqual(h['laptop_disk_low{volume="C:"}'], "1")
        self.assertEqual(h['laptop_disk_min_free_gib{volume="C:"}'], "100000")
        self.assertEqual(b.num("disk_warn_C"), 58)  # 60회(1시간)에서 줄어드는 중
        (b.state / "disk_warn_C").write_text("1\n")
        b.run()
        self.assertEqual(self.count("디스크 여유 부족: C:"), 2)
        b.env["DISK_MIN_GB_C"] = "0"
        b.run()
        self.assertEqual(self.count("디스크 여유 돌아옴: C:"), 1)
        self.assertEqual(self.host()['laptop_disk_low{volume="C:"}'], "0")

    def missing_drive(self):
        for letter in "QRTUVWXYZ":
            if not os.path.exists(letter + ":\\"):
                return letter
        self.skipTest("빈 드라이브 글자가 없음")

    def test_disk_falls_back_to_df_inside_wsl(self):
        b = self.b
        d = self.missing_drive()
        b.env["DISK_DRIVES"] = "C " + d
        b.env["DISK_MIN_GB_" + d] = "30"
        b.touch("df_free", "20000000000")  # 20GB쯤 → 기준 30GB 아래
        b.run()
        h = self.host()
        self.assertEqual(h[f'laptop_disk_method{{volume="{d}:"}}'], "2")
        self.assertEqual(h[f'laptop_disk_free_bytes{{volume="{d}:"}}'], "20000000000")
        self.assertEqual(h[f'laptop_disk_low{{volume="{d}:"}}'], "1")
        self.assertTrue(any(f"/mnt/{d.lower()}" in c for c in b.calls("--exec df")))
        self.assertIn(f"디스크 여유 부족: {d}: 남은 공간 18.6GB(기준 30GB 아래)", b.log())
        self.assertEqual(h['laptop_disk_method{volume="C:"}'], "1")

    def test_disk_not_measured_is_visible(self):
        b = self.b
        d = self.missing_drive()
        b.env["DISK_DRIVES"] = d
        b.run(times=2)  # df_free 파일 없음 → 가짜 df 실패
        h = self.host()
        self.assertEqual(h[f'laptop_disk_measured{{volume="{d}:"}}'], "0")
        self.assertEqual(h[f'laptop_disk_low{{volume="{d}:"}}'], "-1")
        self.assertNotIn(f'laptop_disk_free_bytes{{volume="{d}:"}}', h)
        self.assertEqual(self.count("디스크 남은 공간을 못 잼"), 1)

    def test_disk_does_not_start_wsl_to_measure(self):
        b = self.b
        d = self.missing_drive()
        b.env["DISK_DRIVES"] = d
        b.touch("df_free", "1")
        b.pause_flag.write_text("x", encoding="ascii")
        b.run()
        self.assertEqual(b.calls(), [])

    def test_agent_pid_alive_dead_and_missing(self):
        b = self.b
        b.tasks(['"python.exe","111","Console","1","10 K"', '"cmd.exe","333","Console","1","10 K"',
                 '"Aside.exe","10","Console","1","10 K"'])
        b.touch("ruda-agent.pid", "111")
        b.run()
        h = self.host()
        self.assertEqual(h['laptop_agent_pidfile_present{app="ruda"}'], "1")
        self.assertEqual(h['laptop_agent_pid_alive{app="ruda"}'], "1")
        self.assertEqual(h['laptop_agent_pidfile_present{app="sseobom"}'], "0")
        self.assertEqual(h['laptop_agent_pid_alive{app="sseobom"}'], "0")
        self.assertEqual(h['laptop_agent_connected{app="ruda"}'], "1")
        self.assertEqual(h['laptop_agent_connected{app="sseobom"}'], "1")
        b.touch("sseobom-agent.pid", "222")  # 그 번호의 프로세스가 없음
        b.touch("ruda-agent.pid", "333")  # 번호는 살아 있지만 python이 아님(번호가 다른 프로그램에 다시 쓰임)
        b.run(times=2)
        self.assertEqual(b.log(), "")  # 배포가 바꿔 켜는 잠깐은 적지 않음
        b.run(times=2)
        h = self.host()
        self.assertEqual(h['laptop_agent_pid_alive{app="ruda"}'], "0")
        self.assertEqual(h['laptop_agent_pid_alive{app="sseobom"}'], "0")
        self.assertEqual(self.count("sseobom 연결기 PID 222이 살아 있지 않음"), 1)
        self.assertEqual(self.count("ruda 연결기 PID 333이 살아 있지 않음"), 1)
        b.tasks(['"python.exe","222","Console","1","10 K"'])
        b.run()
        self.assertIn("sseobom 연결기 PID 다시 살아 있음(PID 222, 4분 만에)", b.log())
        self.assertEqual(self.host()['laptop_agent_pid_alive{app="sseobom"}'], "1")
        self.assertEqual(b.calls("--shutdown"), [])  # 숫자만 낸다

    def test_agent_status_url(self):
        b = self.b
        b.answer("/agent-ok", 200, "1 1 12 0\n")
        b.answer("/agent-bad", 500, "oops")
        b.env["RUDA_AGENT_STATUS"] = b.base + "/agent-ok"
        b.env["SSEOBOM_AGENT_STATUS"] = b.base + "/agent-bad"
        b.env["SSEOBOM_AGENT_STATUS_ALT"] = b.base + "/agent-bad"
        b.run()
        h = self.host()
        self.assertEqual(h['laptop_agent_connected{app="ruda"}'], "1")
        self.assertEqual(h['laptop_agent_last_seen_seconds{app="ruda"}'], "12")
        self.assertEqual(h['laptop_agent_busy_jobs{app="ruda"}'], "0")
        self.assertNotIn('laptop_agent_logged_out_services{app="ruda"}', h)  # 숫자가 넷이면 다섯째는 없음
        self.assertEqual(h['laptop_agent_connected{app="sseobom"}'], "-1")
        self.assertNotIn('laptop_agent_last_seen_seconds{app="sseobom"}', h)
        self.assertEqual(b.log(), "")

    def test_agent_status_formats(self):
        """루다(숫자 넷, 못 들었으면 999999)와 써봄 제안(숫자 다섯, 기록 없으면 -1)을 둘 다 읽는다"""
        b = self.b
        b.answer("/ruda-status", 200, "0 0 999999 0\n")  # 백엔드를 다시 켠 직후
        b.answer("/sseobom-status", 200, "1 1 -1 2 1\n")  # 기록 없음, 작업 2개, 로그인 풀린 서비스 1개
        b.run()
        h = self.host()
        self.assertEqual(h['laptop_agent_connected{app="ruda"}'], "0")
        self.assertNotIn('laptop_agent_last_seen_seconds{app="ruda"}', h)  # 999999는 "모름"
        self.assertEqual(h['laptop_agent_busy_jobs{app="ruda"}'], "0")
        self.assertEqual(h['laptop_agent_connected{app="sseobom"}'], "1")
        self.assertNotIn('laptop_agent_last_seen_seconds{app="sseobom"}', h)  # -1도 "모름"
        self.assertEqual(h['laptop_agent_busy_jobs{app="sseobom"}'], "2")
        self.assertEqual(h['laptop_agent_logged_out_services{app="sseobom"}'], "1")
        b.answer("/ruda-status", 200, "1 1 840 1\n")  # 작업 중에는 셋째가 커져도 붙음 1 → 정상
        b.answer("/sseobom-status", 200, "<html>login</html>\n")  # 숫자가 아니면 못 읽은 것
        b.run()
        h = self.host()
        self.assertEqual(h['laptop_agent_connected{app="ruda"}'], "1")
        self.assertEqual(h['laptop_agent_last_seen_seconds{app="ruda"}'], "840")
        self.assertEqual(h['laptop_agent_busy_jobs{app="ruda"}'], "1")
        self.assertEqual(h['laptop_agent_connected{app="sseobom"}'], "-1")
        self.assertEqual(b.log(), "")

    def test_sseobom_status_real_values_and_korean_second_line(self):
        """써봄 실제 값(12-03): 둘째 줄이 한글이어도 첫 줄만 읽고, 화면에 아무 말도 하지 않는다(run이 확인)"""
        b = self.b
        for body, conn, seen, out in (("0 0 -1 0 0\n", "0", None, "0"),   # 연결 기록 없음
                                      ("1 1 0 0 0\n", "1", "0", "0"),     # heartbeat 직후
                                      ("1 1 0 0 1\n", "1", "0", "1")):    # 무신사 로그인 풀림
            b.answer("/sseobom-status", 200, body + SSEOBOM_LINE2)
            b.run()
            h = self.host()
            self.assertEqual(h['laptop_agent_connected{app="sseobom"}'], conn, body)
            self.assertEqual(h.get('laptop_agent_last_seen_seconds{app="sseobom"}'), seen, body)
            self.assertEqual(h['laptop_agent_busy_jobs{app="sseobom"}'], "0", body)
            self.assertEqual(h['laptop_agent_logged_out_services{app="sseobom"}'], out, body)
        self.assertEqual(b.log(), "")
        raw = (b.metrics / "host.prom").read_bytes()
        self.assertTrue(raw.isascii())  # 둘째 줄 한글이 지표 파일에 섞이지 않음

    def test_sseobom_status_falls_back_to_second_url(self):
        """첫째 주소(Tailscale)가 안 되면 둘째(127.0.0.1)를 본다. 둘 다 안 되면 못 물어봄(-1), '안 붙음'으로 세지 않는다"""
        b = self.b
        b.env["SSEOBOM_AGENT_STATUS"] = "http://127.0.0.1:9/health/agent.txt"  # 닫힌 포트
        b.answer("/sseobom-status-alt", 200, "1 1 7 2 0\n" + SSEOBOM_LINE2)
        b.run()
        h = self.host()
        self.assertEqual(h['laptop_agent_connected{app="sseobom"}'], "1")
        self.assertEqual(h['laptop_agent_last_seen_seconds{app="sseobom"}'], "7")
        self.assertEqual(h['laptop_agent_busy_jobs{app="sseobom"}'], "2")
        # DB를 못 읽으면 503과 "-1 -1 -1 -1 -1" → 200이 아니므로 둘째를 보고, 둘째도 503이면 못 물어봄
        b.env["SSEOBOM_AGENT_STATUS"] = b.base + "/sseobom-status"
        b.answer("/sseobom-status", 503, "-1 -1 -1 -1 -1\n" + SSEOBOM_LINE2)
        b.answer("/sseobom-status-alt", 503, "-1 -1 -1 -1 -1\n" + SSEOBOM_LINE2)
        b.run(times=4)
        h = self.host()
        self.assertEqual(h['laptop_agent_connected{app="sseobom"}'], "-1")
        self.assertNotIn('laptop_agent_busy_jobs{app="sseobom"}', h)
        self.assertNotIn('laptop_agent_logged_out_services{app="sseobom"}', h)
        self.assertEqual(b.log(), "")  # 4분 이어져도 "붙어 있지 않음"으로 적지 않음
        # 첫째가 503이어도 둘째가 200이면 그 값을 쓴다
        b.answer("/sseobom-status-alt", 200, "0 1 50 0 0\n" + SSEOBOM_LINE2)
        b.run(times=3)
        self.assertEqual(self.host()['laptop_agent_connected{app="sseobom"}'], "0")
        self.assertEqual(self.count("sseobom 연결기가 서버에 붙어 있지 않음(3분째. 서버는 응답함, 마지막 소식 50초 전)"), 1)

    def test_agent_not_attached_logs_after_3_minutes_but_not_during_deploy(self):
        b = self.b
        b.answer("/ruda-status", 200, "0 1 75 0\n")
        b.flag(0)
        b.run(times=4)  # 배포 표시가 있는 동안은 세지 않음(배포 직후 잠깐은 0이 정상)
        self.assertNotIn("붙어 있지 않음", b.log())
        b.deploy_flag.unlink()
        b.run(times=2)
        self.assertNotIn("붙어 있지 않음", b.log())
        b.run(times=2)
        self.assertEqual(self.count("ruda 연결기가 서버에 붙어 있지 않음(3분째. 서버는 응답함, 마지막 소식 75초 전)"), 1)
        b.answer("/ruda-status", 500, "x")  # 주소가 응답 안 함(서버 내려감)은 붙음 0으로 세지 않고, 돌아온 것으로도 치지 않음
        b.run()
        self.assertEqual(self.host()['laptop_agent_connected{app="ruda"}'], "-1")
        self.assertNotIn("다시 붙음", b.log())
        b.answer("/ruda-status", 200, "1 1 2 0\n")
        b.run()
        self.assertIn("ruda 연결기가 서버에 다시 붙음(4분 만에)", b.log())
        self.assertEqual(b.calls("--shutdown"), [])  # 숫자와 로그만

    def test_aside_counts_and_no_autostart_by_default(self):
        b = self.b
        b.tasks(['"Aside.exe","10","Console","1","1 K"', '"Aside.exe","12","Console","1","1 K"',
                 '"Aside.exe","13","Console","1","1 K"', '"aside.exe","14","Console","1","1 K"',
                 '"aside-daemon.exe","11","Console","1","1 K"'])
        b.run()
        h = self.host()
        self.assertEqual(h['laptop_aside_processes{image="Aside.exe"}'], "3")  # 명령줄 도구 aside.exe는 안 셈
        self.assertEqual(h['laptop_aside_processes{image="aside-daemon.exe"}'], "1")
        self.assertEqual(h["laptop_aside_autostart_enabled"], "0")
        b.tasks(['"aside.exe","14","Console","1","1 K"'])
        b.env["ASIDE_START_AFTER"] = "2"
        b.touch("aside-start.cmd", '@echo x> "%FAKE_DIR%\\aside_started"\r\n')
        b.run(times=4)
        h = self.host()
        self.assertEqual(h['laptop_aside_processes{image="Aside.exe"}'], "0")
        self.assertEqual(h['laptop_aside_processes{image="aside-daemon.exe"}'], "0")
        self.assertEqual(h["laptop_aside_starts_total"], "0")
        self.assertEqual(self.count("Aside가 꺼져 있음(Aside.exe 0개, 2분째)"), 1)
        self.assertNotIn("→ 켬", b.log())
        self.assertFalse((b.fake / "aside_started").exists())
        self.assertEqual(b.calls("busy-count.sh"), [])
        b.tasks(['"Aside.exe","20","Console","1","1 K"'])
        b.run()
        self.assertIn("Aside 다시 켜져 있음(Aside.exe 1개, 4분 만에)", b.log())

    def wait_started(self):
        for _ in range(50):
            if (self.b.fake / "aside_started").exists():
                return True
            time.sleep(0.1)
        return False

    def test_aside_autostart_when_enabled(self):
        b = self.b
        b.env.update(ASIDE_AUTOSTART="1", ASIDE_START_AFTER="2", ASIDE_RETRY_WAIT="3", ASIDE_MAX_TRIES="2")
        b.touch("aside-start.cmd", '@echo x> "%FAKE_DIR%\\aside_started"\r\n@exit\r\n')
        b.tasks(['"python.exe","1","Console","1","1 K"'])
        b.touch("busy", "1 0")
        b.run(times=3)  # 2분 넘게 꺼져 있지만 진행 중 작업이 있어 안 켬
        self.assertFalse(self.wait_started())
        self.assertEqual(self.host()["laptop_aside_starts_total"], "0")
        b.touch("busy", "0 0")
        b.flag(0)
        b.run()  # 배포 표시가 있으면 안 켬
        b.deploy_flag.unlink()
        b.pause_flag.write_text("x", encoding="ascii")
        b.run()  # 멈춤 표시가 있으면 안 켬
        b.pause_flag.unlink()
        self.assertFalse((b.fake / "aside_started").exists())
        b.run()
        self.assertTrue(self.wait_started())
        self.assertEqual(self.count("→ 켬(1번째"), 1)
        self.assertEqual(self.host()["laptop_aside_starts_total"], "1")
        self.assertEqual(self.host()["laptop_aside_autostart_enabled"], "1")
        b.run(times=2)  # 켠 뒤 3분은 다시 안 켬
        self.assertEqual(self.host()["laptop_aside_starts_total"], "1")
        b.run(times=2)
        self.assertEqual(self.host()["laptop_aside_starts_total"], "2")
        self.assertIn("Aside를 2번 켰음", b.log())
        b.run(times=5)  # 정한 횟수를 넘으면 더 켜지 않음
        self.assertEqual(self.host()["laptop_aside_starts_total"], "2")

    def test_aside_autostart_skipped_when_exe_missing(self):
        b = self.b
        b.env.update(ASIDE_AUTOSTART="1", ASIDE_START_AFTER="1")
        b.tasks(['"python.exe","1","Console","1","1 K"'])
        b.run(times=2)  # aside-start.cmd를 만들지 않음
        self.assertEqual(self.count("실행 파일이 없음"), 1)
        self.assertEqual(self.host()["laptop_aside_starts_total"], "0")

    def test_aside_unknown_when_tasklist_fails(self):
        b = self.b
        b.env.update(ASIDE_AUTOSTART="1", ASIDE_START_AFTER="1")
        b.touch("aside-start.cmd", '@echo x> "%FAKE_DIR%\\aside_started"\r\n@exit\r\n')
        b.touch("tasklist_broken")
        b.run(times=3)
        self.assertEqual(self.host()['laptop_aside_processes{image="Aside.exe"}'], "-1")
        self.assertFalse((b.fake / "aside_started").exists())  # 못 읽은 것을 꺼진 것으로 치지 않음
        self.assertEqual(b.log(), "")

    def test_host_check_alone_only_measures(self):
        b = self.b
        b.env.update(ASIDE_AUTOSTART="1", ASIDE_START_AFTER="1")
        b.tasks(['"python.exe","1","Console","1","1 K"'])
        b.run("host-check.cmd", times=2)
        self.assertEqual(b.calls(), [])
        self.assertEqual(self.host()['laptop_disk_measured{volume="C:"}'], "1")
        self.assertEqual(self.host()["laptop_aside_starts_total"], "0")


class InsideCheckTest(Base):
    def test_paths_have_curl_exit_and_duration(self):
        b = self.b
        b.answer("/sseobom-alt", 503)
        b.env["RUDA_HEALTH"] = "http://127.0.0.1:9/ruda"
        b.run("inside-check.cmd")
        p = b.prom("inside.prom")
        self.assertEqual(p['laptop_inside_up{app="ruda",port="8100"}'], "0")
        self.assertEqual(p['laptop_inside_up{app="sseobom",port="8000"}'], "1")
        self.assertEqual(p['laptop_inside_path_curl_exit{app="ruda",path="main",target="127.0.0.1:9"}'], "7")
        port = b.server.server_address[1]
        self.assertEqual(p[f'laptop_inside_path_curl_exit{{app="sseobom",path="alt",target="127.0.0.1:{port}"}}'], "0")
        self.assertEqual(p[f'laptop_inside_path_http_status{{app="sseobom",path="alt",target="127.0.0.1:{port}"}}'], "503")
        self.assertIn(f'laptop_inside_path_duration_seconds{{app="sseobom",path="main",target="127.0.0.1:{port}"}}', p)
        # 거절(7)·200 아닌 응답(503)은 다시 부르지 않는다
        self.assertEqual(p['laptop_inside_path_retried{app="ruda",path="main",target="127.0.0.1:9"}'], "0")
        self.assertEqual(p[f'laptop_inside_path_retried{{app="sseobom",path="alt",target="127.0.0.1:{port}"}}'], "0")
        self.assertEqual(b.server.hits.get("/sseobom-alt"), 1)

    def t(self, path):
        return f'{{app="sseobom",path="{path}",target="127.0.0.1:{self.b.server.server_address[1]}"}}'

    def test_fast_reset_is_asked_once_more(self):
        """12-09: 두 길 모두 56(약 0.002초), 다음 분엔 정상 → 1초 뒤 한 번 더 부르면 가짜 빨간불이 없어진다"""
        b = self.b
        b.server.resets["/sseobom-main"] = 1
        b.server.resets["/sseobom-alt"] = 1
        b.run("inside-check.cmd")
        p = b.prom("inside.prom")
        self.assertEqual(p['laptop_inside_up{app="sseobom",port="8000"}'], "1")
        for path in ("main", "alt"):
            self.assertEqual(p["laptop_inside_path_retried" + self.t(path)], "1")
            self.assertEqual(p["laptop_inside_path_curl_exit" + self.t(path)], "0")  # 마지막 시도 값
            self.assertEqual(p["laptop_inside_path_up" + self.t(path)], "1")
        self.assertEqual(b.server.hits["/sseobom-main"], 2)
        self.assertEqual(b.server.hits["/sseobom-alt"], 2)
        self.assertEqual(b.server.hits.get("/ruda"), 1)  # 멀쩡한 주소는 한 번만

    def test_reset_again_is_not_asked_a_third_time(self):
        b = self.b
        b.server.resets["/sseobom-main"] = 5
        b.server.resets["/sseobom-alt"] = 5
        b.run("inside-check.cmd")
        p = b.prom("inside.prom")
        self.assertEqual(p['laptop_inside_up{app="sseobom",port="8000"}'], "0")
        self.assertEqual(p["laptop_inside_path_curl_exit" + self.t("main")], "56")
        self.assertEqual(p["laptop_inside_path_retried" + self.t("main")], "1")
        self.assertEqual(b.server.hits["/sseobom-main"], 2)
        self.assertEqual(b.server.hits["/sseobom-alt"], 2)
        self.assertEqual(p['laptop_inside_up{app="ruda",port="8100"}'], "1")

    def test_slow_reset_is_not_asked_again(self):
        """1초 넘게 걸린 56은 중계 깜빡임 모양이 아니고, 다시 부르면 1분을 넘길 수 있어 그대로 둔다"""
        b = self.b
        b.server.resets["/sseobom-main"] = 1
        b.server.reset_delay = 1.5
        b.run("inside-check.cmd")
        p = b.prom("inside.prom")
        self.assertEqual(p["laptop_inside_path_curl_exit" + self.t("main")], "56")
        self.assertEqual(p["laptop_inside_path_retried" + self.t("main")], "0")
        self.assertEqual(b.server.hits["/sseobom-main"], 1)
        self.assertEqual(p['laptop_inside_up{app="sseobom",port="8000"}'], "1")  # 둘째 길은 200


class AgentsMemoryTest(Base):
    def test_counts_overlapping_connectors_and_respects_pause(self):
        """명령줄에 scripts\\agent.py serve가 있는 python 둘을 띄워 '겹침'을 만든다(연결기를 실제로 돌리지는 않음)."""
        b = self.b
        b.state.mkdir()
        code = "import time; time.sleep(120)"
        procs = [subprocess.Popen([sys.executable, "-c", code, r"scripts\agent.py", "serve"]) for _ in range(2)]
        self.addCleanup(lambda: [p.kill() for p in procs])
        b.pause_flag.write_text("x", encoding="ascii")
        cmd = ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
               str(WATCHDOG_DIR / "agents-memory.ps1"), "-StateDir", str(b.state), "-MetricsDir", str(b.metrics),
               "-DeployFlag", str(b.deploy_flag), "-PauseFlag", str(b.pause_flag), "-NoStart"]
        for _ in range(2):
            done = subprocess.run(cmd, timeout=180, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            self.assertEqual(done.returncode, 0, done.stdout.decode("utf-8", "replace"))
        p = b.prom("agents.prom")
        self.assertGreaterEqual(int(p['laptop_agent_processes{app="ruda"}']), 2)
        self.assertIn('laptop_agent_processes{app="sseobom"}', p)
        self.assertEqual(b.log().count("ruda 연결기 겹침: python"), 1)  # 1시간에 한 번
        self.assertRegex(b.log(), r"ruda 연결기 겹침: python \d+개\(PID [0-9, ]+\) - 지금은 기록만 함")

class OutboundTest(Base):
    """12-12: Windows는 바깥에 닿는데 WSL 바깥 통로(virtioproxy)만 꼬임 → WSL 다시 켜기. cloudflared·러너만 꼬임 → heal.sh"""

    def test_all_fine_metrics_and_heal_called(self):
        b = self.b
        b.answer("/out/openai", 421)  # 코드가 나오면 닿은 것
        b.run()
        self.assertEqual(b.log(), "")
        p = b.prom()
        for side in ("windows", "wsl"):
            for t in ("github", "openai", "cloudflare"):
                self.assertEqual(p[f'laptop_outbound_ok{{side="{side}",target="{t}"}}'], "1")
        self.assertEqual(p["laptop_watchdog_outbound_fail_streak"], "0")
        self.assertEqual(p["laptop_watchdog_outbound_wsl_restarts_total"], "0")
        out = b.calls("outbound-check.sh")
        self.assertEqual(len(out), 1)
        self.assertIn("/out/github", out[0])
        self.assertIn("/out/cloudflare", out[0])
        heal = b.calls("heal.sh")
        self.assertEqual(len(heal), 1)
        # gh=1 cf=1 배포표시=0 cf켜기=1 러너켜기=1, 러너 폴더·이름, 앱 폴더(My GPT는 설치 전 → "-"), root로
        self.assertIn('heal.sh 1 1 0 1 1 "/home/young/actions-runner" "infra,ruda,sseobom,mygpt" "/fake/ruda" "/fake/sseobom" "-"', heal[0])
        self.assertIn("-u root", heal[0])
        self.assertIn("timeout 35", heal[0])  # 한 회차가 1분을 넘지 않게(12-12 검토)

    def test_wsl_tangle_5_minutes_restarts_wsl_then_holds(self):
        """Windows는 셋 다 닿는데 WSL은 둘 못 닿음: 4분까지는 안 함, 5분에 WSL 다시 켬, 그 뒤 같은 까닭으로는 1시간 안 켬"""
        b = self.b
        b.touch("wsl_out", "000 000 200")
        b.run(times=4)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(self.count("WSL 바깥 연결 안 됨(Windows는 3곳 다 닿고 WSL은 2곳 못 닿음: github Windows 200·WSL 000"), 1)
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_outbound_fail_streak"], "4")
        self.assertEqual(p['laptop_outbound_ok{side="wsl",target="github"}'], "0")
        self.assertEqual(p['laptop_outbound_ok{side="windows",target="github"}'], "1")
        self.assertEqual(p['laptop_outbound_ok{side="wsl",target="cloudflare"}'], "1")
        heal = b.calls("heal.sh")
        self.assertEqual(len(heal), 4)
        self.assertIn("heal.sh 0 0 0 1 1", heal[0])  # WSL→GitHub·바깥이 막힘 → heal.sh는 재기만
        b.run()
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertEqual(len(b.calls("heal.sh")), 4)  # WSL을 다시 켤 회차에는 heal.sh를 부르지 않는다
        self.assertIn("WSL 바깥 통로 꼬임으로 봄(virtioproxy, 12-12와 같음)", b.log())
        self.assertIn("WSL 다시 켬: WSL 바깥 통로 꼬임 5분, Windows는 닿고 WSL은 2곳 못 닿음", b.log())
        self.assertIn("WSL 다시 켜짐", b.log())
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_outbound_wsl_restarts_total"], "1")
        self.assertEqual(p["laptop_watchdog_wsl_restarts_total"], "1")
        self.assertEqual(p["laptop_watchdog_outbound_fail_streak"], "0")
        # 다시 켜도 안 풀림: 다시 켠 뒤 5분은 세지 않고, 그 뒤 5분을 세어도 1시간 안에는 또 켜지 않는다(로그 한 줄)
        b.run(times=12)
        self.assertEqual(len(b.calls("--shutdown")), 1)
        self.assertEqual(self.count("동안은 또 켜지 않음"), 1)
        self.assertEqual(self.count("WSL 바깥 연결 안 됨("), 2)
        self.assertEqual(self.count("60분 동안은 같은 까닭으로 또 켜지 않음(다음은 120분"), 1)
        self.assertEqual(b.prom()["laptop_watchdog_outbound_hold_minutes"], str(60 - 12))

    def test_tangle_hold_doubles_then_resets_after_normal_hour(self):
        """12-12 메인 결정: 바깥 꼬임으로 다시 켠 뒤 쉬는 시간은 60→120→240분, 그 뒤 240분.
        바깥 연결이 1시간 이어서 정상이면 60분으로 되돌림. 시험에서는 3→6→6분, 4분 정상으로 줄여 본다"""
        b = self.b
        b.env.update(OUTBOUND_WSL_AFTER="2", OUTBOUND_WSL_HOLD="3", OUTBOUND_WSL_HOLD_MAX="6",
                     OUTBOUND_WSL_HOLD_RESET="4", WSL_COOLDOWN="1")
        b.touch("wsl_out", "000 000 200")

        def until_restart(limit):
            before = len(b.calls("--shutdown"))
            for _ in range(limit):
                b.run()
                if len(b.calls("--shutdown")) > before:
                    return int(b.prom()["laptop_watchdog_outbound_hold_minutes"])
            self.fail(f"{limit}분 안에 WSL을 다시 켜지 않음")

        self.assertEqual(until_restart(3), 3)
        self.assertEqual(until_restart(5), 6)
        self.assertEqual(until_restart(8), 6)  # 최대값에서 멈춤
        self.assertEqual(self.count("바깥 꼬임으로 WSL을 다시 켜므로 6분 동안은 같은 까닭으로 또 켜지 않음(다음은 6분"), 2)
        # 정상 3분 → 꼬임 1분(이어짐이 끊김) → 정상 3분: 아직 되돌리지 않음
        b.touch("wsl_out", "200 200 200")
        b.run(times=3)
        b.touch("wsl_out", "000 000 200")
        b.run()
        b.touch("wsl_out", "200 000 200")  # 1곳만 못 닿음은 정상으로 센다
        b.run(times=3)
        self.assertEqual(self.count("처음 값(3분)으로 되돌림"), 0)
        b.run()
        self.assertEqual(self.count("WSL 바깥 연결이 4분 이어서 정상 → 바깥 꼬임으로 다시 켠 뒤 쉬는 시간을 처음 값(3분)으로 되돌림"), 1)
        b.run(times=2)
        self.assertEqual(self.count("처음 값(3분)으로 되돌림"), 1)  # 한 번만
        self.assertEqual(b.prom()["laptop_watchdog_outbound_hold_minutes"], "0")
        b.touch("wsl_out", "000 000 200")
        self.assertEqual(until_restart(3), 3)
        self.assertEqual(len(b.calls("--shutdown")), 4)

    def test_recovers_at_4_minutes_and_counts_again(self):
        b = self.b
        b.touch("wsl_out", "000 000 000")
        b.run(times=4)
        b.touch("wsl_out", "200 200 200")
        b.run()
        self.assertIn("WSL 바깥 연결 돌아옴(4분 만에", b.log())
        self.assertEqual(b.prom()["laptop_watchdog_outbound_fail_streak"], "0")
        b.touch("wsl_out", "200 000 000")
        b.run(times=4)
        self.assertEqual(b.calls("--shutdown"), [])

    def test_windows_also_offline_does_nothing(self):
        """Windows도 못 닿으면 노트북 인터넷 문제: WSL을 다시 켜지 않고 로그만(바뀔 때 한 줄)"""
        b = self.b
        b.windows_offline("github", "openai", "cloudflare")
        b.touch("wsl_out", "000 000 000")
        b.run(times=7)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(self.count("노트북 인터넷 문제로 보고 아무것도 하지 않음"), 1)
        p = b.prom()
        self.assertEqual(p["laptop_watchdog_outbound_fail_streak"], "0")
        self.assertEqual(p['laptop_outbound_ok{side="windows",target="openai"}'], "0")
        b.server.resets.clear()
        b.touch("wsl_out", "200 200 200")
        b.run()
        self.assertEqual(self.count("노트북 바깥 연결 돌아옴"), 1)

    def test_windows_one_target_down_is_not_a_tangle(self):
        b = self.b
        b.windows_offline("openai")
        b.touch("wsl_out", "000 000 200")
        b.run(times=6)
        self.assertEqual(b.calls("--shutdown"), [])

    def test_tangle_waits_for_busy_jobs(self):
        b = self.b
        b.touch("wsl_out", "000 000 200")
        b.touch("busy", "0 1")
        b.run(times=6)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertIn("WSL을 다시 켜야 함(WSL 바깥 통로 꼬임 5분", b.log())
        self.assertEqual(b.prom()["laptop_watchdog_waiting_busy"], "1")
        b.touch("busy", "0 0")
        b.run()
        self.assertEqual(len(b.calls("--shutdown")), 1)

    def test_deploy_and_pause_flags_stop_everything(self):
        b = self.b
        b.touch("wsl_out", "000 000 200")
        for minute in range(7):
            b.flag(minute)
            b.run()
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.calls("outbound-check.sh"), [])
        self.assertEqual(b.calls("heal.sh"), [])
        self.assertEqual(b.prom()["laptop_watchdog_outbound_fail_streak"], "0")
        b.deploy_flag.unlink()
        b.pause_flag.write_text("x", encoding="ascii")
        b.run(times=6)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.calls("heal.sh"), [])
        b.pause_flag.unlink()
        b.run(times=4)  # 표시가 없어진 뒤 처음부터 센다
        self.assertEqual(b.calls("--shutdown"), [])
        b.run()
        self.assertEqual(len(b.calls("--shutdown")), 1)

    def test_restart_switch_off_only_logs(self):
        b = self.b
        b.env["OUTBOUND_WSL_RESTART"] = "0"
        b.touch("wsl_out", "000 000 200")
        b.run(times=7)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(self.count("설정으로 꺼 둠(OUTBOUND_WSL_RESTART)"), 1)

    def test_wsl_answer_unreadable_is_not_counted(self):
        b = self.b
        b.touch("wsl_out", "")
        b.run(times=6)
        self.assertEqual(b.calls("--shutdown"), [])
        self.assertEqual(b.calls("heal.sh"), [])
        self.assertEqual(b.prom()['laptop_outbound_ok{side="wsl",target="github"}'], "-1")

    def test_heal_args_follow_wsl_targets_and_settings(self):
        b = self.b
        b.env.update(HEAL_RUNNER="0", HEAL_CLOUDFLARED="0", RUNNER_ROOT="/r", RUNNER_NAMES="infra")
        b.install_mygpt()
        b.touch("wsl_out", "000 200 200")
        b.run()
        b.touch("wsl_out", "200 200 000")
        b.run()
        heal = b.calls("heal.sh")
        self.assertIn('heal.sh 0 1 0 0 0 "/r" "infra" "/fake/ruda" "/fake/sseobom" "/fake/mygpt"', heal[0])
        self.assertIn("heal.sh 1 0 0 0 0", heal[1])
        # 오래돼 무시된 배포 표시도 heal.sh에는 알린다(러너·cloudflared를 건드리지 않게)
        b.touch("wsl_out", "200 200 200")
        b.env["DEPLOY_MAX_PAUSE"] = "1"
        b.flag(0)
        b.run(times=2)
        self.assertIn("heal.sh 1 1 1 0 0", b.calls("heal.sh")[-1])

    def test_heal_not_called_while_wsl_restart_is_pending(self):
        b = self.b
        b.answer("/ruda", 503)
        b.touch("busy", "1 0")
        b.run(times=4)  # 3분째 중계 꼬임 → WSL 다시 켜기를 기다리는 중
        self.assertEqual(len(b.calls("heal.sh")), 2)

    def test_heal_output_goes_to_log_and_prom(self):
        b = self.b
        b.heal_out(
            "LOG ruda cloudflared가 Cloudflare에 3분 넘게 못 붙음(연결 0개, 메트릭, WSL 바깥 연결은 정상) → cloudflared만 다시 켬\n"
            "# HELP laptop_cloudflared_ok 1 cloudflared connected to Cloudflare, 0 not, -1 unknown.\n"
            "# TYPE laptop_cloudflared_ok gauge\n"
            'laptop_cloudflared_ok{app="ruda"} 0\n'
            "# HELP laptop_watchdog_cloudflared_restarts_total Times the watchdog restarted only the app cloudflared.\n"
            "# TYPE laptop_watchdog_cloudflared_restarts_total counter\n"
            'laptop_watchdog_cloudflared_restarts_total{app="ruda"} 1\n'
            'laptop_watchdog_runner_restarts_total{runner="infra"} 2\n'
            "END\n")
        b.run()
        self.assertIn("ruda cloudflared가 Cloudflare에 3분 넘게 못 붙음(연결 0개, 메트릭, WSL 바깥 연결은 정상) → cloudflared만 다시 켬", b.log())
        p = b.prom()
        self.assertEqual(p['laptop_cloudflared_ok{app="ruda"}'], "0")
        self.assertEqual(p['laptop_watchdog_cloudflared_restarts_total{app="ruda"}'], "1")
        self.assertNotIn("END", (b.metrics / "watchdog.prom").read_text(encoding="utf-8"))
        # 멈춤 표시 동안은 heal.sh를 안 부르지만 누적 횟수는 지난 값으로 남긴다(그래프가 끊기지 않게). 지금 상태(ok)는 뺀다
        b.pause_flag.write_text("x", encoding="ascii")
        b.run()
        p = b.prom()
        self.assertEqual(p['laptop_watchdog_cloudflared_restarts_total{app="ruda"}'], "1")
        self.assertEqual(p['laptop_watchdog_runner_restarts_total{runner="infra"}'], "2")
        self.assertNotIn('laptop_cloudflared_ok{app="ruda"}', p)
        b.pause_flag.unlink()
        # 중간에 끊긴 출력(END 없음): 지표는 버리고 로그 한 줄(두 번째부터는 안 적음)
        b.heal_out('LOG 반쯤\nlaptop_cloudflared_ok{app="ru')
        b.run(times=2)
        self.assertEqual(self.count("heal.sh 결과를 못 읽음"), 2 - 1)
        self.assertNotIn("반쯤", b.log())
        p = b.prom()
        self.assertNotIn('laptop_cloudflared_ok{app="ruda"}', p)
        self.assertEqual(p['laptop_watchdog_cloudflared_restarts_total{app="ruda"}'], "1")


class StaticTest(unittest.TestCase):
    def test_line_endings(self):
        for path in LAPTOP.rglob("*"):
            if not path.is_file() or "__pycache__" in path.parts:
                continue
            data = path.read_bytes()
            if path.suffix in (".cmd", ".ps1"):
                self.assertNotRegex(data, rb"(?<!\r)\n", f"{path}: CRLF여야 함")
                self.assertNotRegex(data, rb"\r(?!\n)", f"{path}: 홀로 있는 CR")
            elif path.suffix in (".sh", ".py", ".md", ".yml", ".json"):
                self.assertNotIn(b"\r", data, f"{path}: LF여야 함")

    def test_entry_scripts_restart_themselves_in_utf8(self):
        """949에서 시작한 cmd는 중간에 chcp 65001을 해도 한글 줄을 잘못 끊어 읽는다 →
        진입 스크립트는 65001로 바꾼 뒤 자기 자신을 새 cmd로 다시 부르고, 그 위에는 한글을 두지 않는다"""
        for path in LAPTOP.rglob("*.cmd"):
            if "tests" in path.parts:
                continue
            lines = path.read_text(encoding="utf-8").splitlines()
            marks = [i for i, l in enumerate(lines) if 'cmd.exe /d /c ""%~f0" --utf8"' in l]
            if not marks:  # config.cmd·wsl-bg.cmd: 다시 불린 스크립트가 부르는 파일(혼자 돌리지 않는다)
                self.assertIn(path.name, ("config.cmd", "wsl-bg.cmd"), f"{path}: 자기 자신을 다시 부르는 줄이 없음")
                continue
            head = lines[:marks[0] + 1]
            self.assertTrue(any(l.strip() == "chcp 65001 >nul" for l in head), f"{path}: 다시 부르기 전에 chcp 65001이 없음")
            for line in lines[:marks[0] + 4]:
                if line.startswith("rem "):
                    break
                self.assertTrue(line.isascii(), f"{path}: 다시 부르는 줄 위에 한글이 있음: {line}")

    def test_watchdog_never_builds(self):
        """빌드는 배포만 한다(디스크 확인·노트북 잠금을 거침). watchdog 쪽 스크립트의 compose up에는 모두 --no-build가 붙어야 한다"""
        seen = 0
        for path in list((LAPTOP / "watchdog").glob("*.cmd")) + list((LAPTOP / "watchdog").glob("*.sh")) \
                + list((LAPTOP / "watchdog").glob("*.ps1")) + [LAPTOP / "inside-check.cmd"]:
            for line in path.read_text(encoding="utf-8-sig").splitlines():
                code = line.strip()
                if code.startswith(("#", "rem ")):
                    continue
                self.assertNotRegex(code, r"compose\s+build|docker\s+build|--build\b", f"{path}: 빌드 명령: {code}")
                if re.search(r"compose\s+up\b", code):
                    seen += 1
                    self.assertIn("--no-build", code, f"{path}: --no-build 없는 up: {code}")
        self.assertEqual(seen, 1)  # app-up.sh 한 곳

    def test_shell_script_tests(self):
        """sh로 도는 시험(가짜 docker)도 여기서 같이 돌린다. sh가 없으면 건너뛴다"""
        sh = shutil.which("sh")
        if not sh:
            self.skipTest("sh 없음")
        # heal_test.sh는 여기서 돌리지 않는다: heal.sh는 WSL(Linux)에서만 돌고, Windows Git Bash에서는 프로세스를 많이 띄워
        # 2분을 넘겼다(12-12 CI). CI ubuntu 작업("heal.sh 시험")과 WSL에서 sh laptop/watchdog/tests/heal_test.sh로 돈다
        for name in ("watchdog/tests/app_up_test.sh", "watchdog/tests/busy_count_test.sh",
                     "wsl-metrics/tests/wsl_metrics_test.sh"):
            done = subprocess.run([sh, f"laptop/{name}"], cwd=REPO, capture_output=True, timeout=120)
            out = done.stdout.decode("utf-8", "replace")
            self.assertEqual(done.returncode, 0, f"{name}:\n{out}")

    def test_dashboard_json_and_metric_names(self):
        dash = json.loads((REPO / "monitor/grafana/dashboards/laptop.json").read_text(encoding="utf-8"))
        # 접힌 row는 자식 칸을 row의 "panels" 안에 넣는다. 그 칸도 같이 본다
        all_panels = [q for p in dash["panels"] for q in [p] + p.get("panels", [])]
        ids = [p["id"] for p in all_panels]
        self.assertEqual(len(ids), len(set(ids)))
        exprs = " ".join(t.get("expr", "") for p in all_panels for t in p.get("targets", []))
        scripts = "".join((LAPTOP / f).read_text(encoding="utf-8-sig") for f in (
            "inside-check.cmd", "watchdog/watchdog.cmd", "watchdog/host-check.cmd", "watchdog/agents-memory.ps1",
            "watchdog/heal.sh", "wsl-metrics/wsl-metrics.sh", "oci-retry/oci_retry.py"))
        for name in set(re.findall(r"laptop_[a-z_]+", exprs)):
            self.assertIn(name, scripts, f"대시보드가 쓰는 {name}을 내는 스크립트가 없음")
        # 12-10: 모든 칸에 설명(description)이 있어야 하는 것은 새로 더한 칸(id 40 이상), 남은 메모리 칸은 0.5GB 빨강·1GB 노랑
        for panel in all_panels:
            if panel["id"] >= 40 and panel["type"] != "row":
                self.assertTrue(panel.get("description"), f"칸 {panel['id']}에 설명이 없음")
        mem = next(x for x in dash["panels"] if x["id"] == 14)
        self.assertEqual([(t["color"], t["value"]) for t in mem["fieldConfig"]["defaults"]["thresholds"]["steps"]],
                         [("red", None), ("yellow", 500000000.0), ("green", 1000000000.0)])
        self.assertEqual(dash["uid"], "laptop-overview")
        # laptop_app_installed는 inside.prom에만 있다(12-08 사용자 요청으로 대시보드 칸을 지움)
        for name in ("laptop_disk_free_bytes", "laptop_disk_low", "laptop_agent_pid_alive",
                     "laptop_agent_processes", "laptop_aside_processes", "laptop_watchdog_paused",
                     "laptop_wsl_mem_available_bytes", "laptop_wsl_swap_used_bytes", "laptop_wsl_vmmem_bytes",
                     "laptop_wsl_dns_ok", "laptop_container_mem_bytes", "laptop_container_mem_limit_bytes",
                     "laptop_oci_retry_last_result", "laptop_oci_retry_runs_total",
                     "laptop_outbound_ok", "laptop_watchdog_outbound_fail_streak", "laptop_watchdog_outbound_wsl_restarts_total",
                     "laptop_cloudflared_ok", "laptop_watchdog_cloudflared_restarts_total",
                     "laptop_runner_ok", "laptop_watchdog_runner_restarts_total"):
            self.assertIn(name, exprs, f"대시보드에 {name} 패널이 없음")


if __name__ == "__main__":
    # 시험 이름·설명이 한글이다. 영어 Windows(cp1252)에서는 그대로 찍다가 UnicodeEncodeError로 죽으므로 UTF-8로 찍는다
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="backslashreplace")
        except (AttributeError, ValueError):
            pass
    unittest.main(verbosity=2)
