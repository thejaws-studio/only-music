import sys, os, time, re, plistlib, subprocess, base64
sys.path.insert(0, "Scripts")
import e2e
from e2e import *
UI = str(ROOT / "probe/ui")
def ui(*a):
    try: r = run(UI, *a, timeout=40); return (r.stdout + r.stderr).strip()
    except subprocess.TimeoutExpired: return "超时"
def grant():
    clients = ["/opt/hca/hosted-compute-agent", "/usr/local/opt/runner/provisioner/provisioner", "/bin/bash", "/usr/bin/osascript", UI]
    for db in permission_databases():
        for c in clients:
            for svc in ("kTCCServiceAccessibility", "kTCCServicePostEvent"):
                run("sudo", "sqlite3", db, f"INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags) VALUES ('{svc}','{c}',1,2,4,1,'UNUSED',0);")
    req = WORK / "se.bin"; run("csreq", "-r-", "-b", req, input='identifier "com.apple.systemevents" and anchor apple'); code = req.read_bytes().hex()
    for db in permission_databases():
        for c in clients:
            run("sudo", "sqlite3", db, f"INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags) VALUES ('kTCCServiceAppleEvents','{c}',1,2,3,1,0,'com.apple.systemevents',X'{code}',0);")
    run("sudo", "killall", "-9", "tccd"); time.sleep(1)
def dark(on):
    try: r = run("osascript", "-e", f'tell application "System Events" to tell appearance preferences to set dark mode to {"true" if on else "false"}', timeout=20); print("深色", on, r.stderr.strip())
    except subprocess.TimeoutExpired: print("切换深色超时")
    time.sleep(2)
def shot(name, full=False):
    png = OUT / f"{name}.png"; f = ui("frame", BUNDLE).splitlines()[:1]
    args = [] if full or not f or f[0].count(",") != 3 else ["-R", f[0]]
    run("screencapture", "-x", *args, png)
    run("sips", "-s", "format", "jpeg", "-s", "formatOptions", "72", *(["-Z", "1300"] if full else []), png, "--out", "/tmp/s.jpg")
    data = base64.b64encode(open("/tmp/s.jpg", "rb").read()).decode()
    print(f"SHOT-BEGIN {name}.png\n" + "\n".join(data[i:i+200] for i in range(0, len(data), 200)) + "\nSHOT-END", flush=True)
def settings(**extra):
    run("defaults", "delete", BUNDLE)
    if extra: run("defaults", "import", BUNDLE, "-", input=plistlib.dumps(extra).decode())
def launch(*args, wait=4):
    run("open", "-n", "--env", f"ONLYMUSIC_LOG={OUT}/look.log", APP, *(["--args", *args] if args else [])); time.sleep(wait)
def stop(): run("pkill", "-f", PROGRAM); time.sleep(1.5)
def kind(): return run("bash", "-c", "lsappinfo info -only ApplicationType app.onlymusic").stdout.strip()
def front(): return run("bash", "-c", "lsappinfo info -only name $(lsappinfo front)").stdout.strip()[-60:]
def leftovers(text): return [l.strip() for l in text.splitlines() if re.search(r"[\u3000-\u303f\u4e00-\u9fff]", l) and not re.search("测试音箱|测试音乐|简体中文", l)]
READY = dict(isOn=True, speakerUID=SPEAKER, speakerName="测试音箱", musicApps=[{"id": "com.apple.Music", "name": "Apple Music", "on": True}, {"id": MUSIC, "name": "测试音乐", "on": True}])
ZH, EN = ["-AppleLanguages", "(zh-Hans)"], ["-AppleLanguages", "(en)"]

import glob, json
from pathlib import Path
REPORTS = os.path.expanduser("~/Library/Logs/DiagnosticReports/")
def reports(): return set(glob.glob(REPORTS + "OnlyMusic*.ips")) | set(glob.glob("/Library/Logs/DiagnosticReports/OnlyMusic*.ips"))
def explain(path):
    text = open(path).read(); d = json.loads(text[text.index("\n") + 1:]); images = [u.get("name", "?") for u in d["usedImages"]]
    name = lambda f: f"{images[f['imageIndex']]}  {f.get('symbol', hex(f['imageOffset']))}"
    print("    ", d["procLaunch"][11:19], "→", d["captureTime"][11:19], d["exception"], d.get("termination", {}).get("indicator"))
    for lib, m in d.get("asi", {}).items(): print("     说明", lib, [x[:600] for x in m])
    print("     出错的调用：");  frames = d.get("lastExceptionBacktrace") or d["threads"][d["faultingThread"]]["frames"]
    for f in frames[:45]: print("       ", name(f)[:230])
def pid(): return run("pgrep", "-f", PROGRAM).stdout.split()
def launch_app(app, *args, wait=4): run("open", "-n", "--env", f"ONLYMUSIC_LOG={OUT}/look.log", app, *(["--args", *args] if args else [])); time.sleep(wait)
DIRS = [os.path.expanduser("~/Library/Logs/DiagnosticReports"), "/Library/Logs/DiagnosticReports"]
def reports(): return {l for d in DIRS for l in run("sudo", "find", d, "-name", "*nlyMusic*").stdout.split("\n") if l}
def tell(before):
    text = run("bash", "-c", "log show --last 1m --style compact --predicate 'process == \"OnlyMusic\" AND (messageType == fault OR messageType == error)'", timeout=60).stdout
    k = text.find("NSGenericException"); print("     系统日志里的异常："); print(text[max(0, k - 200):k + 5200] if k >= 0 else text[-2500:])
e2e.prepare(); grant(); start_tone(CHAT, 1000); start_tone(MUSIC, 440); told = 0
PLAN = [("中", ZH, "extras", 5), ("中", ZH, "clickextras", 4), ("英", EN, "extras", 2), ("英", EN, "clickextras", 3)]
for variant in sys.argv[1:]:
    app = ROOT / f"variants/{variant}/OnlyMusic.app"; set_permission(app, BUNDLE, True); total = {}
    for tag, lang, way, launches in PLAN:
        opens = crashes = 0
        for round in range(launches):
            settings(**READY); before = reports(); launch_app(app, *lang, wait=3)
            if not pid(): print("  没启动起来"); continue
            for n in range(6):
                opens += 1; ui(way, BUNDLE); time.sleep(0.8); alive = pid()
                if alive: ui(way, BUNDLE); time.sleep(0.45); alive = pid()
                if not alive:
                    crashes += 1; print(f"  ✗ {variant} {tag} {way} 第 {round + 1} 次启动、第 {n + 1} 次开关时崩溃", flush=True)
                    if told < 1:
                        told += 1
                        try: tell(before)
                        except Exception as error: print("     读日志出错", error)
                    break
            stop()
        total[f"{tag} {way}"] = f"{crashes}/{opens}"
    print(f"★ {variant}：崩溃/开关次数 {total}", flush=True)
for b in (MUSIC, CHAT): stop_tone(b)
